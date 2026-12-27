import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../api/definitions.dart';
import '../api/google_account.dart';
import '../api/music_links.dart';
import '../api/other_versions.dart';
import '../api/version_finder.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/navigator_keys.dart';
import 'components.dart';
import 'liquid.dart';
import 'log_screen.dart';
import 'menu.dart';
import 'settings/refused_screen.dart';
import 'theme.dart';
import 'tiles.dart';
import 'versions_screen.dart';

/// Of a replaced track, wherever it is shown
const IconData otherVersionIcon = LineIcons.arrows_top_down;

/// Why YouTube refuses a track, in a few words.
String refusalName(String? reason) => switch (reason) {
      'age' => 'Refused by YouTube: age limit'.i18n,
      'country' => 'Not available in your country'.i18n,
      'paid' => 'Only for those who pay for it'.i18n,
      'gone' => 'No longer available'.i18n,
      'signedOut' => 'Your Google session is over'.i18n,
      'unverified' => 'Your age is not known to YouTube'.i18n,
      'account' => 'Refused by YouTube, even with your account'.i18n,
      'unread' => 'Sound not read, although your account is fine'.i18n,
      _ => 'Refused by YouTube'.i18n,
    };

/// Where the sound of a replaced track comes from: "Clip by Ida, 3:42".
String versionName(Refused about) {
  final Track other = about.other!;
  final String album = other.album?.title ?? '';
  return [
    if (about.isVideo)
      'Video by %s'.i18n.replaceFirst('%s', other.artistString ?? '')
    else if (album.isNotEmpty)
      'From “%s”'.i18n.replaceFirst('%s', album)
    else
      other.artistString ?? '',
    if (other.duration > Duration.zero) other.durationString ?? '',
  ].where((s) => s.isNotEmpty).join(', ');
}

/// Opens a track where YouTube can ask the user for something.
Future<void> openInYouTube(Track track) async {
  await GetIt.I<AudioPlayerHandler>().pause();
  await launchUrlString(
    linkTo(track),
    mode: LaunchMode.externalApplication,
  );
}

/// Tells what became of a track that YouTube refuses, and lets the user decide.
///
/// [isInSettings] when the screen under it is already the one of the settings.
Future<void> showRefused(
  BuildContext context,
  Refused about, {
  VoidCallback? onNavigate,
  bool isInSettings = false,
}) {
  final Track original = about.original;
  final Refused? replaced = replacementOf(original.id);
  final bool isForAdults =
      about.reason == 'age' || GoogleAccount.failures.contains(about.reason);

  void go(Widget page) {
    onNavigate?.call();
    customNavigatorKey.currentState
        ?.push(MaterialPageRoute<void>(builder: (_) => page));
  }

  GroupRow option(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) =>
      GroupRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        trailing: const SizedBox.shrink(),
        onTap: () {
          Navigator.of(context).pop();
          onTap();
        },
      );

  return showAlchemySheet<void>(
    context,
    header: SheetHeader(
      image: original.image,
      title: original.title ?? '',
      subtitle: [original.artistString, original.durationString]
          .where((s) => s?.isNotEmpty ?? false)
          .join(', '),
    ),
    children: (context) => [
      _Reason(about),
      if (replaced != null) _Instead(replaced),
      if (isForAdults && replaced != null && usesGoogleAccount)
        option(
          context,
          icon: LineIcons.human_circle,
          title: 'Play the original'.i18n,
          subtitle: 'With your Google account'.i18n,
          onTap: () => useOriginal(about),
        ),
      if (isForAdults &&
          !isInSettings &&
          !(usesGoogleAccount && googleAccount.isReady))
        option(
          context,
          icon: LineIcons.human_circle,
          title: 'Use my Google account'.i18n,
          subtitle: 'YouTube checks your age itself'.i18n,
          onTap: () => go(const RefusedScreen()),
        ),
      if (about.reason == 'paid')
        option(
          context,
          icon: LineIcons.open_new,
          title: 'Open in YouTube Music'.i18n,
          onTap: () => openInYouTube(original),
        ),
      option(
        context,
        icon: otherVersionIcon,
        title: 'Choose another version'.i18n,
        onTap: () => go(VersionsScreen(
          original,
          onChosen: (other) => useVersion(original, other),
        )),
      ),
      if (replaced != null)
        option(
          context,
          icon: LineIcons.cross,
          title: 'Do not replace this track'.i18n,
          subtitle: 'It is skipped, as long as YouTube refuses it'.i18n,
          onTap: () async {
            await keepOriginal(original);
            toast('This track is no longer replaced'.i18n);
          },
        )
      else if (about.isDeclined || about.isChosen)
        option(
          context,
          icon: LineIcons.refresh,
          title: 'Let Alchemy choose'.i18n,
          onTap: () => replaceAgain(original),
        ),
      option(
        context,
        icon: LineIcons.information,
        title: 'Download Log'.i18n,
        onTap: () => go(const DownloadLogViewer()),
      ),
    ],
  );
}

class _Reason extends StatelessWidget {
  final Refused about;
  const _Reason(this.about);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
        child: Text(
          switch (about.reason) {
            'age' when isWithAccount(about) =>
              'YouTube only gives this track to adults. Alchemy plays it with your Google account.'
                  .i18n,
            'signedOut' =>
              'YouTube no longer knows your Google session. Sign in again, in the settings.'
                  .i18n,
            'unverified' =>
              'YouTube only gives this track to adults, and does not know your age yet.'
                  .i18n,
            'unread' =>
              'YouTube accepted your account, but Alchemy could not read the sound. The application log says why.'
                  .i18n,
            'account' =>
              'YouTube did not give this track, even with your account.'
                  .i18n,
            'age' =>
              'YouTube only gives this track to accounts whose age is known.'
                  .i18n,
            'country' => 'YouTube does not give this track in your country.'.i18n,
            'paid' => 'YouTube keeps this track for those who pay for it.'.i18n,
            'gone' => 'YouTube does not have this track any more.'.i18n,
            _ => 'YouTube refuses this track.'.i18n,
          },
          style: TextStyle(
            height: 1.4,
            color: AlchemyPalette.of(context).secondaryText,
          ),
        ),
      );
}

/// What is heard, put forward: it may be wrong, and only the user can tell.
class _Instead extends StatelessWidget {
  final Refused about;
  const _Instead(this.about);

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        padding: const EdgeInsets.only(top: 12),
        decoration: BoxDecoration(
          color: AlchemyPalette.of(context).raised,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                about.isChosen
                    ? 'You chose to hear this instead'.i18n
                    : 'Alchemy plays this instead'.i18n,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            MediaRow(
              image: about.other!.image,
              title: about.other!.title ?? '',
              subtitle: versionName(about),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            ),
          ],
        ),
      );
}

/// Beside the artist, in the player: this is not the track that was asked for.
class OtherVersionPill extends StatelessWidget {
  final String id;
  final VoidCallback onNavigate;
  const OtherVersionPill(this.id, {required this.onNavigate, super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: otherVersions,
        builder: (context, _) {
          final Refused? about = replacementOf(id);
          if (about == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsetsDirectional.only(start: 10),
            child: Material(
              color: PlayerColors.of(context).button,
              borderRadius: BorderRadius.circular(11),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () =>
                    showRefused(context, about, onNavigate: onNavigate),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: SizedBox(
                    height: 22,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(otherVersionIcon, size: 13),
                        const SizedBox(width: 5),
                        Text(
                          'Other version'.i18n,
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
