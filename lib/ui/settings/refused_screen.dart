import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../api/download.dart';
import '../../api/google_account.dart';
import '../../api/other_versions.dart';
import '../../api/version_finder.dart';
import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../elements.dart';
import '../google_sign_in.dart';
import '../menu.dart';
import '../refused.dart';
import '../theme.dart';
import '../tiles.dart';

String refusedChoiceName(RefusedTracks choice) => switch (choice) {
      RefusedTracks.replace => 'Another version'.i18n,
      RefusedTracks.account => 'Google account'.i18n,
      RefusedTracks.skip => 'Skipped'.i18n,
    };

/// What to do with what YouTube refuses, and what was done.
class RefusedScreen extends StatefulWidget {
  const RefusedScreen({super.key});

  @override
  State<RefusedScreen> createState() => _RefusedScreenState();
}

class _RefusedScreenState extends State<RefusedScreen> {
  @override
  void initState() {
    super.initState();
    googleAccount.refresh();
  }

  Future<void> _choose(RefusedTracks choice) async {
    if (choice == RefusedTracks.account && !googleAccount.isSignedIn) {
      return _signIn();
    }
    await applyRefusedChoice(choice);
  }

  Future<void> _signIn() async {
    if (!await signInToGoogle(context)) return;
    // Before anything plays: the user is there to verify their age if they have to
    await checkGoogleAge();
    await applyRefusedChoice(RefusedTracks.account);
  }

  Future<void> _signOut() async {
    await googleAccount.signOut();
    // Without it, there is nothing left to do with them
    if (settings.refusedTracks == RefusedTracks.account) {
      await applyRefusedChoice(RefusedTracks.skip);
    }
    toast('Signed out: the session is erased from this phone'.i18n);
  }

  Future<void> _checkAgain() async {
    await checkGoogleAge();
    if (usesGoogleAccount && googleAccount.isReady) {
      await downloadManager.retryAgeLimited();
    }
  }

  /// The account, and what is left to do for it to help.
  Widget _account(List<Refused> replaced) => Group(
        title: 'Google account'.i18n,
        note:
            'Only used for tracks with an age limit, all listed below. The session stays on this phone, encrypted.'
                .i18n,
        children: [
          GroupRow(
            icon: LineIcons.human_circle,
            title: googleAccount.name ?? 'Signed in'.i18n,
            subtitle: googleAccount.isChecking
                ? 'Asking YouTube...'.i18n
                : switch (googleAccount.problem) {
                    'signedOut' => 'This session is over'.i18n,
                    'unverified' =>
                      'YouTube does not know the age of this account'.i18n,
                    _ => 'Ready'.i18n,
                  },
            trailing: const SizedBox.shrink(),
          ),
          if (googleAccount.problem == 'signedOut')
            GroupRow(
              icon: LineIcons.refresh,
              title: 'Sign in again'.i18n,
              onTap: _signIn,
            ),
          if (googleAccount.problem == 'unverified') ...[
            GroupRow(
              icon: LineIcons.open_new,
              title: 'Verify my age on YouTube'.i18n,
              subtitle:
                  'Once only, with the same account. In Europe, Google may ask for an ID or a credit card.'
                      .i18n,
              onTap: () => launchUrlString(
                'https://www.youtube.com/watch?v=$ageLimitedVideo',
                mode: LaunchMode.externalApplication,
              ),
            ),
            GroupRow(
              icon: LineIcons.refresh,
              title: 'Check again'.i18n,
              onTap: _checkAgain,
            ),
          ],
          if (usesGoogleAccount && googleAccount.isReady && replaced.isNotEmpty)
            GroupRow(
              icon: otherVersionIcon,
              title: 'Get the originals back (%s)'
                  .i18n
                  .replaceFirst('%s', '${replaced.length}'),
              subtitle: 'Instead of the versions already downloaded'.i18n,
              onTap: () async {
                for (final Refused about in replaced) {
                  await useOriginal(about);
                }
              },
            ),
          GroupRow(
            icon: LineIcons.cross,
            title: 'Sign out'.i18n,
            isDestructive: true,
            onTap: _signOut,
          ),
        ],
      );

  Widget _choice(RefusedTracks choice, String title, String subtitle) {
    final bool isSelected = settings.refusedTracks == choice;
    return GroupRow(
      icon: switch (choice) {
        RefusedTracks.replace => otherVersionIcon,
        RefusedTracks.account => LineIcons.human_circle,
        RefusedTracks.skip => LineIcons.skip_next_fill,
      },
      title: title,
      subtitle: subtitle,
      trailing: Icon(
        isSelected ? LineIcons.check_circle_fill : LineIcons.check,
        size: 22,
        color:
            isSelected ? Theme.of(context).primaryColor : Colors.transparent,
        semanticLabel: isSelected ? 'Selected'.i18n : null,
      ),
      onTap: () => _choose(choice),
    );
  }

  List<Widget> _section(String title, List<Refused> list) => [
        if (list.isNotEmpty) SectionTitle('$title (${list.length})'),
        for (final Refused about in list)
          MediaRow(
            key: ValueKey(about.original.id),
            image: about.original.image,
            title: about.original.title ?? '',
            subtitle: replacementOf(about.original.id) != null
                ? versionName(about)
                : isWithAccount(about)
                    ? about.original.artistString ?? ''
                    : refusalName(about.reason),
            badges: [
              if (replacementOf(about.original.id) != null)
                const OtherVersionIcon(),
            ],
            onTap: () => showRefused(context, about, isInSettings: true),
            trailing: Icon(
              LineIcons.chevron_end,
              size: 18,
              color: AlchemyPalette.of(context).secondaryText,
            ),
          ),
      ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([otherVersions, googleAccount]),
        builder: (context, _) {
          final List<Refused> all = otherVersions.all;
          bool isReplaced(Refused about) =>
              replacementOf(about.original.id) != null;
          return AlchemyPage(
            title: 'Refused tracks'.i18n,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 0),
                child: Text(
                  'YouTube keeps some tracks for accounts whose age is known, and some countries do not get everything.'
                      .i18n,
                  style: TextStyle(
                    height: 1.4,
                    color: AlchemyPalette.of(context).secondaryText,
                  ),
                ),
              ),
              Group(
                children: [
                  _choice(
                    RefusedTracks.replace,
                    'Play another version'.i18n,
                    'Same title, same artist, same length. Always marked.'.i18n,
                  ),
                  _choice(
                    RefusedTracks.account,
                    'Use my Google account'.i18n,
                    'YouTube checks your age itself. For tracks with an age limit only.'
                        .i18n,
                  ),
                  _choice(
                    RefusedTracks.skip,
                    'Skip them'.i18n,
                    'The next track plays'.i18n,
                  ),
                ],
              ),
              if (googleAccount.isSignedIn)
                _account([
                  for (final Refused about in all)
                    if (about.reason == 'age' &&
                        !about.isChosen &&
                        isReplaced(about))
                      about,
                ]),
              ..._section('Played with your account'.i18n,
                  all.where(isWithAccount).toList()),
              ..._section('Replaced'.i18n, all.where(isReplaced).toList()),
              ..._section(
                  'Not replaced'.i18n,
                  all
                      .where((about) =>
                          !isReplaced(about) && !isWithAccount(about))
                      .toList()),
            ],
          );
        },
      );
}
