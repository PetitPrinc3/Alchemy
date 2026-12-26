import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../api/definitions.dart';
import '../../api/episode_alerts.dart';
import '../../api/music_library.dart';
import '../../api/podcasts.dart';
import '../../api/user_library.dart';
import '../../api/youtube_podcasts.dart';
import '../../fonts/line_icons.dart';
import '../../service/alerts.dart';
import '../../startup.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../menu.dart';

String _everyText(int hours) => switch (hours) {
  1 => 'Every hour'.i18n,
  24 => 'Once a day'.i18n,
  _ => 'Every %s hours'.i18n.replaceFirst('%s', '$hours'),
};

/// The podcasts that tell about their new episodes.
class EpisodeAlertsScreen extends StatefulWidget {
  const EpisodeAlertsScreen({super.key});

  @override
  State<EpisodeAlertsScreen> createState() => _EpisodeAlertsScreenState();
}

class _EpisodeAlertsScreenState extends State<EpisodeAlertsScreen>
    with WidgetsBindingObserver {
  bool _isAllowed = true;
  bool _isShowingExample = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAccess();
    // Those of another service get their feed first
    inBackground('podcasts', podcastNews.refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the settings of Android
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAccess();
  }

  Future<void> _checkAccess() async {
    final bool isAllowed = await alerts.isAllowed();
    if (mounted) setState(() => _isAllowed = isAllowed);
  }

  Future<void> _change(EpisodeAlerts value) async {
    final bool isAllowed = await alerts.change(value);
    if (mounted) setState(() => _isAllowed = isAllowed);
  }

  Future<void> _chooseHours() async {
    final int? hours = await chooseOne<int>(
      context,
      title: 'Look for new episodes'.i18n,
      selected: alerts.choice.hours,
      choices: [
        for (final int hours in EpisodeAlerts.everyHours)
          Choice(hours, _everyText(hours)),
      ],
    );
    if (hours != null) await _change(alerts.choice.copyWith(hours: hours));
  }

  Future<void> _showExample() async {
    setState(() => _isShowingExample = true);
    bool isShown = false;
    try {
      isShown = await alerts.showExample();
    } catch (e) {
      Logger.root.info('No example: $e');
    }
    if (!isShown) toast('This podcast does not answer.'.i18n);
    if (mounted) setState(() => _isShowingExample = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([alerts, userLibrary]),
    builder: (context, _) {
      final EpisodeAlerts choice = alerts.choice;
      final List<Show> shows = [
        for (final Show show in userLibrary.shows)
          if (Podcasts.owns(show.id) || YouTubePodcasts.owns(show.id)) show,
      ];
      final bool isUsed = alerts.shows.isNotEmpty;
      return AlchemyPage(
        title: 'New episodes'.i18nOr('Podcasts'),
        children: [
          if (!_isAllowed && (isUsed || choice.all))
            Group(
              children: [
                GroupRow(
                  icon: LineIcons.warning,
                  iconColor: Theme.of(context).colorScheme.error,
                  title: 'Notifications are blocked'.i18n,
                  subtitle: 'Allow them in the settings of Android'.i18n,
                  onTap: openAppSettings,
                ),
              ],
            ),
          Group(
            note:
                'Each podcast sees your IP address when Alchemy looks at it, even with the app closed.'
                    .i18n,
            children: [
              SwitchRow(
                icon: LineIcons.bell,
                title: 'All my podcasts'.i18n,
                subtitle: 'And those that you follow later'.i18n,
                value: choice.all,
                onChanged: (value) => _change(choice.setAll(value)),
              ),
              for (final Show show in shows)
                GroupRow(
                  key: ValueKey(show.id),
                  leading: Cover(show.image, size: 38),
                  title: show.name ?? '',
                  trailing: LiquidSwitch(value: choice.isOn(show.id)),
                  onTap: () => _change(
                    alerts.choice.set(show.id!, !alerts.choice.isOn(show.id)),
                  ),
                ),
            ],
          ),
          if (isUsed || choice.all)
            Group(
              note: 'Android may wait longer to spare the battery.'.i18n,
              children: [
                GroupRow(
                  icon: LineIcons.clock,
                  title: 'How often'.i18n,
                  value: _everyText(choice.hours),
                  onTap: _chooseHours,
                ),
                SwitchRow(
                  icon: LineIcons.wifi,
                  title: 'Only on Wi-Fi'.i18n,
                  value: choice.onWifi,
                  onChanged: (value) =>
                      _change(alerts.choice.copyWith(onWifi: value)),
                ),
                if (isUsed)
                  GroupRow(
                    icon: LineIcons.eye,
                    title: 'Show an example'.i18n,
                    isEnabled: !_isShowingExample && _isAllowed,
                    trailing: const SizedBox.shrink(),
                    onTap: _showExample,
                  ),
              ],
            ),
          if (shows.isEmpty)
            StatusView(
              icon: LineIcons.podcast,
              title: 'No podcast yet'.i18n,
              message: 'Follow one with its heart, from the search.'.i18n,
            ),
        ],
      );
    },
  );
}

/// On the page of a podcast that is in the library: its new episodes come with
/// a notification.
class EpisodeBell extends StatelessWidget {
  final Show show;
  const EpisodeBell(this.show, {super.key});

  Future<void> _toggle() async {
    final bool isOn = !alerts.choice.isOn(show.id);
    final bool isAllowed = await alerts.change(
      alerts.choice.set(show.id!, isOn),
    );
    toast(
      !isOn
          ? 'No more notifications for this podcast'.i18n
          : isAllowed
          ? 'You will be told about new episodes'.i18n
          : 'Notifications are blocked'.i18n,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([alerts, userLibrary]),
    builder: (context, _) {
      if (!userLibrary.isLoved(LibraryKind.shows, show.id)) {
        return const SizedBox.shrink();
      }
      final bool isOn = alerts.choice.isOn(show.id);
      return IconButton(
        icon: Icon(
          isOn ? LineIcons.bell_fill : LineIcons.bell,
          semanticLabel: 'New episodes'.i18nOr('Podcasts'),
        ),
        onPressed: _toggle,
      );
    },
  );
}
