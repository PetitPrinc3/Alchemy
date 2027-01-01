import 'package:flutter/material.dart';

import '../../api/cache.dart';
import '../../api/catalog.dart';
import '../../api/listening.dart';
import '../../api/version_finder.dart';
import '../../fonts/line_icons.dart';
import '../../service/alerts.dart';
import '../../service/sync.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../../utils/service_keys.dart';
import '../components.dart';
import '../menu.dart';
import '../theme.dart';

/// Nothing is remembered until the app is closed, or this is called again.
void setPrivateListening(bool value) {
  isListeningPrivately.value = value;
  // What comes next has nothing to do with what came before
  catalog.music.forgetVisitor();
}

/// Erases everything that was listened to, once the user is sure.
Future<bool> clearHistory(BuildContext context) async {
  final bool isSure = await confirm(
    context,
    title: 'Clear the history'.i18n,
    message:
        'The last tracks, the yearly recaps and what the mixes know of your tastes are erased, those of other services included. Your library stays.'
            .i18n,
    action: 'Clear'.i18n,
  );
  if (!isSure) return false;
  cache.history = [];
  await cache.save();
  await listening.clear();
  await librarySync.eraseHistory();
  return true;
}

class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  Future<void> _change(VoidCallback change) async {
    setState(change);
    await settings.save();
  }

  Future<void> _clearSearches() async {
    setState(() => cache.searchHistory = []);
    await cache.save();
    toast('Recent searches erased'.i18n);
  }

  Future<void> _clearHistory() async {
    if (await clearHistory(context)) toast('History erased'.i18n);
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: 'Privacy'.i18n,
    children: [
      Group(
        note:
            'Until you close the app: nothing is remembered here, nothing goes to Last.fm, and YouTube sees a new visitor.'
                .i18n,
        children: [
          ValueListenableBuilder(
            valueListenable: isListeningPrivately,
            builder: (context, isPrivate, _) => SwitchRow(
              icon: LineIcons.eye_hidden,
              title: 'Private listening'.i18n,
              value: isPrivate,
              onChanged: setPrivateListening,
            ),
          ),
        ],
      ),
      Group(
        title: 'What stays on this phone'.i18n,
        note: librarySync.isOn
            ? 'Your library and your history are here, on your server and on your other devices. They are left out of the backups of your Google account.'
                .i18n
            : 'Your library and your history are only here. They are left out of the backups of your Google account.'
                .i18n,
        children: [
          SwitchRow(
            icon: LineIcons.arrow_time,
            title: 'Listening history'.i18n,
            subtitle: 'For the mixes, the moods and the yearly recap'.i18n,
            value: settings.keepHistory,
            onChanged: (v) => _change(() => settings.keepHistory = v),
          ),
          SwitchRow(
            icon: LineIcons.search,
            title: 'Recent searches'.i18n,
            value: settings.keepSearches,
            onChanged: (v) => _change(() => settings.keepSearches = v),
          ),
          if (cache.searchHistory?.isNotEmpty ?? false)
            GroupRow(
              icon: LineIcons.trash,
              title: 'Erase the recent searches'.i18n,
              isDestructive: true,
              onTap: _clearSearches,
            ),
          GroupRow(
            icon: LineIcons.trash,
            title: 'Clear the history'.i18n,
            isDestructive: true,
            onTap: _clearHistory,
          ),
        ],
      ),
      Group(
        title: 'What leaves it'.i18n,
        children: [
          SwitchRow(
            icon: LineIcons.pen,
            title: 'Search while I type'.i18n,
            subtitle:
                'Otherwise, a search only leaves your phone once you confirm it'
                    .i18n,
            value: settings.searchSuggestions,
            onChanged: (v) => _change(() => settings.searchSuggestions = v),
          ),
          SwitchRow(
            icon: LineIcons.microphone_show,
            title: 'Lyrics'.i18n,
            subtitle: 'LRCLIB gets the title and the artist'.i18n,
            value: settings.showLyrics,
            onChanged: (v) => _change(() => settings.showLyrics = v),
          ),
        ],
      ),
      Group(
        title: 'Who is contacted'.i18n,
        note:
            'All of them see your IP address, like any site you visit. A VPN hides it.'
                .i18n,
        children: [
          for (final (String name, String what) in [
            (
              'YouTube Music',
              'What you search, open and play. No account, and a new visitor every three hours.',
            ),
            if (usesGoogleAccount)
              (
                'Google',
                'Your account, for the tracks with an age limit: YouTube knows which ones you play. They are listed in the settings, with the refused tracks.',
              ),
            if (settings.showLyrics) ('LRCLIB', 'The lyrics of what plays.'),
            (
              'Apple Podcasts',
              'The podcasts that you search and that YouTube does not have. Their episodes come from who makes them.',
            ),
            ('Deezer, Spotify', 'Only when you give the link of a playlist.'),
            if (alerts.shows.isNotEmpty)
              (
                'Podcasts',
                'Whether there are new episodes, for those you chose. Even with the app closed.',
              ),
            if (librarySync.isOn)
              (
                librarySync.host,
                'Your library and what you listen to, for your other devices.',
              ),
            if (settings.checkUpdates)
              ('GitHub', 'Whether there is a new version of Alchemy, once a day.'),
            if (settings.lastFMUsername != null)
              ('Last.fm', 'What you listen to, on your account.'),
            if (ServiceKey.canRecognizeSongs)
              ('ACRCloud', 'The sound around you, when you ask for a title.'),
            if (settings.font != Settings.defaultFont)
              ('Google Fonts', 'The font you chose.'),
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      what.i18n,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.35,
                        color: AlchemyPalette.of(context).secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ],
  );
}
