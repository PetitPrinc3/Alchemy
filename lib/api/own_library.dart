import '../utils/library_csv.dart';
import 'definitions.dart';
import 'offline_library.dart';
import 'phone_library.dart';

/// Adds what only this phone knows: the favorites and playlists that Alchemy
/// keeps itself, what was downloaded, and what was played last. Names only: a
/// download cannot leave with them.
///
/// [tracks] and [playlists] are the ids that the file already has.
Future<void> addOwnLibrary(
  LibraryRows rows, {
  required PhoneLibrary phone,
  required OfflineLibrary offline,
  required List<Track> history,
  required String downloadsTitle,
  required String historyTitle,
  Set<String> tracks = const {},
  Set<String> playlists = const {},
}) async {
  await phone.ready;
  await offline.ready;
  final Set<String?> known = {...tracks};

  void addPlaylist(String? title, Iterable<Track> tracks) {
    if (tracks.isEmpty) return;
    final String name = rows.titleFor(title);
    rows.add([for (final Track t in tracks) _rowOf(t, playlist: name)]);
    known.addAll(tracks.map((t) => t.id));
  }

  rows.add([
    for (final Track t in phone.favorites.tracks ?? const []) _rowOf(t),
  ]);
  for (final Playlist list in phone.playlists) {
    addPlaylist(list.title, list.tracks ?? const []);
  }

  // Playlists and albums can be downloaded without being in the library
  for (final Playlist list in await offline.playlists()) {
    if (playlists.contains(list.id) || PhoneLibrary.owns(list.id)) continue;
    addPlaylist(
      list.title,
      (await offline.playlist(list.id!))?.tracks ?? const [],
    );
  }
  for (final Album album in await offline.albums()) {
    rows.addOnce(albumRow(album.title ?? '', album.artists?.firstOrNull?.name));
    known.addAll((album.tracks ?? const []).map((t) => t.id));
  }
  for (final Show show in await offline.shows()) {
    rows.addOnce(podcastRow(show.name ?? '', show.authors));
  }
  addPlaylist(downloadsTitle, [
    for (final Track t in await offline.tracks())
      if (!known.contains(t.id)) t,
  ]);

  // Latest first, and each track once
  final Set<String?> played = {};
  addPlaylist(historyTitle, [
    for (final Track t in history.reversed)
      if (played.add(t.id)) t,
  ]);
}

List<Object?> _rowOf(Track track, {String? playlist}) => namedRow(
      title: track.title ?? '',
      artists: [
        for (final Artist a in track.artists ?? const [])
          if ((a.name ?? '').isNotEmpty) a.name!,
      ],
      album: track.album?.title,
      playlist: playlist,
      duration: track.duration,
    );
