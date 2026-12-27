import 'dart:async';

import 'package:alchemy_surfaces/alchemy_surfaces.dart';

import '../settings.dart';
import 'catalog.dart';
import 'definitions.dart';
import 'download.dart';
import 'google_account.dart';
import 'offline_library.dart';
import 'other_versions.dart';
import 'user_library.dart';

/// Finds another video of what YouTube refuses.
final OtherVersions otherVersions = OtherVersions(
  search: (wanted) => catalog.othersOf(wanted),
  refusal: AlchemySurfaces().refusal,
  isAllowed: () => settings.refusedTracks == RefusedTracks.replace,
);

/// What is known about a track, to look for it under another address.
Future<Track> describeRefused(String id, Track? track) async {
  final Track? known = track ?? userLibrary.track(id);
  return known != null &&
          (known.title ?? '').isNotEmpty &&
          (known.artists?.isNotEmpty ?? false)
      ? known
      : await catalog.track(id);
}

/// What is heard in the place of a track, or null if it is the track itself.
Refused? replacementOf(String? id) {
  final Refused? about = otherVersions.about(id);
  if (about?.other == null) return null;
  // Its download stays what it is, whatever the settings became
  return otherVersions[id] != null || offlineLibrary.hasTrack(id)
      ? about
      : null;
}

/// Whether the user gave their Google account for the tracks with an age limit.
bool get usesGoogleAccount =>
    settings.refusedTracks == RefusedTracks.account && googleAccount.isSignedIn;

/// Whether a track is read with the Google account of the user.
bool isWithAccount(Refused about) =>
    about.reason == 'age' &&
    usesGoogleAccount &&
    googleAccount.isReady &&
    replacementOf(about.original.id) == null;

/// The user chooses [other] in the place of a track that is refused.
Future<void> useVersion(Track original, Track other) async {
  otherVersions.choose(original, other);
  final bool wasHere = await _forget(original.id!);
  if (wasHere) unawaited(downloadManager.addOfflineTrack(original));
}

/// The user wants the track itself, or nothing.
Future<void> keepOriginal(Track original) async {
  otherVersions.decline(original);
  await _forget(original.id!);
}

/// Leaves the choice to the app again.
Future<void> replaceAgain(Track original) async {
  otherVersions.reset(original.id!);
  await _forget(original.id!);
}

/// The track itself instead of another version, now that there is an account for
/// it. Downloaded again if the other one was.
Future<void> useOriginal(Refused about) async {
  final Track original = about.original;
  otherVersions
    ..reset(original.id!)
    ..note(original, about.reason);
  final bool wasHere = await _forget(original.id!);
  if (wasHere) unawaited(downloadManager.addOfflineTrack(original));
}

/// What the user chose to do with the tracks that are refused changes: those
/// that the app replaced by itself are looked for again.
Future<void> applyRefusedChoice(RefusedTracks choice) async {
  settings.refusedTracks = choice;
  await settings.save();
  otherVersions.settingsChanged();
  await googleAccount.use(choice == RefusedTracks.account);
  for (final Refused about in otherVersions.all) {
    if (about.other != null && !about.isChosen) {
      await AlchemySurfaces().forgetOther(about.original.id!);
    }
  }
  if (usesGoogleAccount && googleAccount.isReady) {
    await downloadManager.retryAgeLimited();
  }
}

/// Neither the player nor the downloads keep what was read from the former
/// version. True if it was downloaded.
Future<bool> _forget(String id) async {
  await AlchemySurfaces().forgetOther(id);
  if (!offlineLibrary.hasTrack(id)) return false;
  await offlineLibrary.removeTracks([id], force: true);
  return true;
}
