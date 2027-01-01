import 'package:country_currency_pickers/country.dart';
import 'package:country_currency_pickers/country_picker_dialog.dart';
import 'package:country_currency_pickers/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:get_it/get_it.dart';
import 'package:i18n_extension/i18n_extension.dart';

import '../api/backup.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../main.dart';
import '../service/alerts.dart';
import '../service/audio_service.dart';
import '../service/surfaces.dart';
import '../service/updates.dart';
import '../settings.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/service_keys.dart';
import 'components.dart';
import 'copies.dart';
import 'downloaded_screen.dart';
import 'downloads_screen.dart';
import 'library.dart';
import 'log_screen.dart';
import 'menu.dart';
import 'migration_screen.dart';
import 'phone_screen.dart';
import 'refused.dart';
import 'settings/about_screen.dart';
import 'settings/appearance_settings.dart';
import 'settings/downloads_settings.dart';
import 'settings/episode_alerts_screen.dart';
import 'settings/equalizer_screen.dart';
import 'settings/keys_screen.dart';
import 'settings/lastfm_login.dart';
import 'settings/privacy_screen.dart';
import 'settings/quality_settings.dart';
import 'settings/refused_screen.dart';
import 'settings/updates_screen.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  OfflineStats? _stats;

  @override
  void initState() {
    super.initState();
    _loadStats();
    autoCopy.addListener(_onCopy);
  }

  @override
  void dispose() {
    autoCopy.removeListener(_onCopy);
    super.dispose();
  }

  void _onCopy() => setState(() {});

  Future<void> _loadStats() async {
    final OfflineStats stats = await offlineLibrary.stats();
    if (mounted) setState(() => _stats = stats);
  }

  /// Applies a change, shows it, then saves it.
  Future<void> _change(VoidCallback change) async {
    setState(change);
    await settings.save();
  }

  Future<void> _open(Widget page) async {
    await push(context, page);
    // The page may have changed a value shown here
    if (mounted) setState(() {});
  }

  // ---- Appearance ----

  Future<void> _chooseLanguage() async {
    final String? language = await chooseOne<String>(
      context,
      title: 'App language'.i18n,
      selected: settings.language ?? '',
      choices: [
        Choice('', 'Same as the device'.i18n),
        for (final Language language in languages)
          Choice('${language.locale}_${language.country}',
              language.name == 'Baguette' ? 'Français' : language.name),
      ],
    );
    if (language == null || !mounted) return;
    settings.language = language.isEmpty ? null : language;
    I18n.of(context).locale = settings.locale;
    await settings.save();
    updateTheme();
  }

  Future<void> _chooseDisplayMode() async {
    final List<DisplayMode> modes = await FlutterDisplayMode.supported;
    if (!mounted) return;
    final int? mode = await chooseOne<int>(
      context,
      title: 'Display mode'.i18n,
      selected: settings.displayMode,
      choices: [
        for (int i = 0; i < modes.length; i++)
          Choice(
            i,
            i == 0
                ? 'Automatic'.i18n
                : '${modes[i].width} × ${modes[i].height}, ${modes[i].refreshRate.round()} Hz',
          ),
      ],
    );
    if (mode == null) return;
    await _change(() => settings.displayMode = mode);
    await FlutterDisplayMode.setPreferredMode(modes[mode]);
  }

  // ---- Playback ----

  AudioPlayerHandler get _player => GetIt.I<AudioPlayerHandler>();

  static String _fadeName(int seconds) =>
      seconds == 0 ? 'Off'.i18n : '$seconds s';

  Future<void> _chooseCrossfade() async {
    final int? seconds = await chooseOne<int>(
      context,
      title: 'Fade between tracks'.i18n,
      selected: settings.crossfade,
      choices: [
        for (final int s in [0, 2, 4, 6, 8, 12]) Choice(s, _fadeName(s)),
      ],
    );
    if (seconds != null) await _change(() => settings.crossfade = seconds);
  }

  static String _orderName(bool isLatestFirst) =>
      isLatestFirst ? 'Latest first'.i18n : 'Oldest first'.i18n;

  Future<void> _chooseOrder() async {
    final bool? isLatestFirst = await chooseOne<bool>(
      context,
      title: 'Order of the favorites'.i18n,
      selected: settings.latestFavoritesFirst,
      choices: [
        for (final bool value in [false, true]) Choice(value, _orderName(value)),
      ],
    );
    if (isLatestFirst == null) return;
    await _change(() => settings.latestFavoritesFirst = isLatestFirst);
    userLibrary.reorder();
  }

  // ---- Widgets and lock screen ----

  Future<void> _addWidget(String name) async {
    if (!await surfaces.addWidget(name)) {
      toast('Add it from the widgets of your home screen.'.i18n);
    }
  }

  Future<void> _openWallpaper() async {
    if (!await surfaces.openWallpaper()) {
      toast('Animated wallpapers are not available on this device.'.i18n);
    }
  }

  Future<void> _setReactive(bool value) async {
    if (!await surfaces.setReactive(value)) {
      toast('Without this permission, the wave follows the song only.'.i18n);
    }
    if (mounted) setState(() {});
  }

  Future<void> _setLyricsNotice(bool value) async {
    if (!await surfaces.setLyricsNotice(value)) {
      toast('Allow the notifications of Alchemy in the settings of the phone.'
          .i18n);
    }
    if (mounted) setState(() {});
  }

  // ---- Content and services ----

  Future<void> _chooseCountry() => showDialog<void>(
        context: context,
        builder: (context) => CountryPickerDialog(
          title: Text('Select country'.i18n),
          titlePadding: const EdgeInsets.all(8),
          isSearchable: true,
          itemBuilder: (country) => Row(
            children: [
              CountryPickerUtils.getDefaultFlagImage(country),
              const SizedBox(width: 12),
              Expanded(child: Text('${country.name} (${country.isoCode})')),
            ],
          ),
          onValuePicked: (Country country) =>
              _change(() => settings.country = country.isoCode),
        ),
      );

  Future<void> _lastFm() async {
    if (!ServiceKey.canScrobble) {
      await _open(const LastFmKeysScreen());
      if (!ServiceKey.canScrobble || !mounted) return;
    }
    if (settings.lastFMUsername == null) {
      await showAlchemySheet<void>(
        context,
        title: 'Login to LastFM'.i18n,
        children: (context) => const [LastFMLogin()],
      );
      if (mounted) setState(() {});
      return;
    }
    final bool isSure = await confirm(
      context,
      title: 'Last.fm',
      message: 'Stop sending what you listen to?'.i18n,
      action: 'Log out'.i18n,
    );
    if (!isSure) return;
    await _change(() {
      settings.lastFMUsername = null;
      settings.lastFMPassword = null;
    });
    await _player.disableLastFM();
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Settings'.i18n,
        children: [
          Group(
            title: 'Offline'.i18n,
            children: [
              ListenableBuilder(
                listenable: network,
                builder: (context, _) => SwitchRow(
                  icon: LineIcons.offline,
                  title: 'Offline mode'.i18n,
                  subtitle: 'Only plays what is on this device'.i18n,
                  value: network.isForced,
                  onChanged: setOfflineMode,
                ),
              ),
              GroupRow(
                icon: LineIcons.download,
                title: 'Downloads'.i18n,
                value: _stats == null ? null : formatSize(_stats!.bytes),
                onTap: () => _open(const DownloadedScreen()),
              ),
              GroupRow(
                icon: LineIcons.arrows_top_down,
                title: 'Downloads in progress'.i18n,
                onTap: () => _open(const DownloadsScreen()),
              ),
              GroupRow(
                icon: LineIcons.settings,
                title: 'Download settings'.i18n,
                subtitle: 'Files, tags, export'.i18n,
                onTap: () => _open(const DownloadsSettings()),
              ),
            ],
          ),
          Group(
            title: 'Library'.i18n,
            note: autoCopy.isOn
                ? null
                : 'Your library is only on this phone: let Alchemy keep a copy of it.'
                    .i18n,
            children: [
              ListenableBuilder(
                listenable: phoneLibrary,
                builder: (context, _) => GroupRow(
                  icon: LineIcons.phone,
                  title: 'On this phone'.i18n,
                  value: phoneLibrary.isEmpty
                      ? null
                      : '${phoneLibrary.trackCount}',
                  onTap: () => _open(const PhoneScreen()),
                ),
              ),
              GroupRow(
                icon: LineIcons.heart,
                title: 'Order of the favorites'.i18n,
                subtitle: _orderName(settings.latestFavoritesFirst),
                onTap: _chooseOrder,
              ),
              GroupRow(
                icon: LineIcons.arrow_time,
                title: 'History'.i18n,
                onTap: () => _open(const HistoryScreen()),
              ),
              ListenableBuilder(
                listenable: Listenable.merge([alerts, userLibrary]),
                builder: (context, _) => GroupRow(
                  icon: LineIcons.bell,
                  title: 'New episodes'.i18nOr('Podcasts'),
                  subtitle: 'A notification for the podcasts you choose'.i18n,
                  value: alerts.choice.all
                      ? 'All'.i18n
                      : alerts.shows.isEmpty
                      ? null
                      : '${alerts.shows.length}',
                  onTap: () => _open(const EpisodeAlertsScreen()),
                ),
              ),
              GroupRow(
                icon: LineIcons.arrows_start_end,
                title: 'Bring your music'.i18n,
                subtitle: 'From Deezer, Spotify, Apple Music, another phone…'.i18n,
                onTap: () => openImporter(context),
              ),
              GroupRow(
                icon: LineIcons.phone,
                title: 'Copy and transfer'.i18n,
                subtitle: (autoCopy.isOn
                        ? AutoCopyGroup.stateOf(context, autoCopy)
                        : null) ??
                    'To change phone, to save, to sync, or for another app'
                        .i18n,
                onTap: () => _open(const TransferScreen()),
              ),
              GroupRow(
                icon: LineIcons.eye_hidden,
                title: 'Privacy'.i18n,
                subtitle: 'What leaves this phone, and what stays'.i18n,
                onTap: () => _open(const PrivacyScreen()),
              ),
            ],
          ),
          Group(
            title: 'Playback'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.audio_setting,
                title: 'Audio quality'.i18n,
                onTap: () => _open(const QualitySettings()),
              ),
              GroupRow(
                icon: LineIcons.phone,
                title: 'Data saving'.i18n,
                subtitle: 'On mobile data'.i18n,
                value: dataSavingName(settings.dataSaving),
                onTap: () async {
                  if (await chooseDataSaving(context) && mounted) {
                    setState(() {});
                  }
                },
              ),
              GroupRow(
                icon: LineIcons.equalizer,
                title: 'Equalizer'.i18n,
                value: settings.equalizer.isOn
                    ? curveName(settings.equalizer.curve)
                    : 'Off'.i18n,
                onTap: () => _open(const EqualizerScreen()),
              ),
              SwitchRow(
                icon: LineIcons.volume,
                title: 'Same volume for every track'.i18n,
                subtitle: 'The loudest ones are turned down'.i18n,
                value: settings.sameVolume,
                onChanged: (v) async {
                  await _change(() => settings.sameVolume = v);
                  await _player.applySound();
                },
              ),
              GroupRow(
                icon: LineIcons.crossfade,
                title: 'Fade between tracks'.i18n,
                subtitle: 'Except within an album'.i18n,
                value: _fadeName(settings.crossfade),
                onTap: _chooseCrossfade,
              ),
              GroupRow(
                icon: otherVersionIcon,
                title: 'Refused tracks'.i18n,
                subtitle: 'When YouTube has an age limit'.i18n,
                value: refusedChoiceName(settings.refusedTracks),
                onTap: () => _open(const RefusedScreen()),
              ),
              SwitchRow(
                icon: LineIcons.bell,
                title: 'Ignore interruptions'.i18n,
                subtitle:
                    'Keeps playing over notifications and other apps. Applied at the next start.'
                        .i18n,
                value: settings.ignoreInterruptions,
                onChanged: (v) =>
                    _change(() => settings.ignoreInterruptions = v),
              ),
            ],
          ),
          Group(
            title: 'Appearance'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.moon,
                title: 'Theme'.i18n,
                value: themeName(settings.theme),
                onTap: () async {
                  await chooseTheme(context);
                  if (mounted) setState(() {});
                },
              ),
              SwitchRow(
                icon: LineIcons.phone,
                title: 'Use system theme'.i18n,
                subtitle: 'Light or dark, like the rest of the device'.i18n,
                value: settings.useSystemTheme,
                onChanged: (v) async {
                  await _change(() => settings.useSystemTheme = v);
                  updateTheme();
                },
              ),
              GroupRow(
                icon: LineIcons.drop,
                title: 'Primary color'.i18n,
                trailing: CircleAvatar(
                  radius: 12,
                  backgroundColor: settings.primaryColor,
                ),
                onTap: () async {
                  await chooseColor(context);
                  if (mounted) setState(() {});
                },
              ),
              SwitchRow(
                icon: LineIcons.wand,
                title: 'Player in the color of the cover'.i18n,
                value: settings.colorGradientBackground,
                onChanged: (v) =>
                    _change(() => settings.colorGradientBackground = v),
              ),
              SwitchRow(
                icon: LineIcons.album,
                title: 'Blurred cover behind the player'.i18n,
                subtitle: 'May be slower on old devices'.i18n,
                value: settings.blurPlayerBackground,
                onChanged: (v) =>
                    _change(() => settings.blurPlayerBackground = v),
              ),
              GroupRow(
                icon: LineIcons.pen,
                title: 'Font'.i18n,
                value: settings.font == Settings.defaultFont
                    ? 'Alchemy'
                    : settings.font,
                onTap: () => _open(const FontScreen()),
              ),
              GroupRow(
                icon: LineIcons.bubble_comment,
                title: 'App language'.i18n,
                onTap: _chooseLanguage,
              ),
              GroupRow(
                icon: LineIcons.tv,
                title: 'Display mode'.i18n,
                subtitle: 'Smoother with a high refresh rate'.i18n,
                onTap: _chooseDisplayMode,
              ),
            ],
          ),
          Group(
            title: 'Widgets and lock screen'.i18n,
            note:
                'The wave is an animated wallpaper: it rises with the song, in the color of its cover, on the lock screen and the home screen. When it reacts to the music, the microphone permission only lets it read what the app itself plays.'
                    .i18n,
            children: [
              GroupRow(
                icon: LineIcons.wave,
                iconColor: Theme.of(context).primaryColor,
                title: 'Wave on the lock screen'.i18n,
                onTap: _openWallpaper,
              ),
              SwitchRow(
                icon: LineIcons.microphone,
                title: 'Lyrics in the notifications'.i18n,
                subtitle:
                    'The line that is sung, on the lock screen too, when the lyrics are timed'
                        .i18n,
                value: settings.lyricsNotice,
                onChanged: _setLyricsNotice,
              ),
              SwitchRow(
                icon: LineIcons.equalizer,
                title: 'The wave reacts to the music'.i18n,
                value: settings.reactiveWave,
                onChanged: _setReactive,
              ),
              GroupRow(
                icon: LineIcons.square_play,
                title: 'Add the player widget'.i18n,
                onTap: () => _addWidget('player'),
              ),
              GroupRow(
                icon: LineIcons.dashboard,
                title: 'Add the shortcuts widget'.i18n,
                onTap: () => _addWidget('shortcuts'),
              ),
            ],
          ),
          Group(
            title: 'Content'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.pin,
                title: 'Content country'.i18n,
                subtitle: 'For the new releases and the podcasts'.i18n,
                value: settings.country ?? 'Automatic'.i18n,
                onTap: _chooseCountry,
              ),
            ],
          ),
          Group(
            title: 'Services'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.song_catcher,
                title: 'Song recognition'.i18n,
                subtitle: ServiceKey.canRecognizeSongs
                    ? null
                    : 'Needs a key from ACRCloud'.i18n,
                onTap: () => _open(const AcrCloudKeysScreen()),
              ),
              GroupRow(
                icon: LineIcons.wave,
                title: 'Last.fm',
                subtitle: !ServiceKey.canScrobble
                    ? 'Needs a free key from Last.fm'.i18n
                    : settings.lastFMUsername == null
                        ? 'Send what you listen to'.i18n
                        : 'What you listen to offline is sent later'.i18n,
                value: settings.lastFMUsername,
                onTap: _lastFm,
              ),
            ],
          ),
          Group(
            title: 'Application'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.note_list,
                title: 'Application Log'.i18n,
                onTap: () => _open(const ApplicationLogViewer()),
              ),
              GroupRow(
                icon: LineIcons.note_list,
                title: 'Download Log'.i18n,
                onTap: () => _open(const DownloadLogViewer()),
              ),
              FutureBuilder<String?>(
                future: updater.known(),
                builder: (context, newer) => GroupRow(
                  icon: LineIcons.rocket,
                  title: 'Updates'.i18n,
                  value: newer.data,
                  onTap: () => _open(const UpdatesScreen()),
                ),
              ),
              GroupRow(
                icon: LineIcons.logo,
                title: 'About Alchemy'.i18n,
                onTap: () => _open(const CreditsScreen()),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 20, pageMargin, 8),
            child: Text(
              'App by @DjDoubleD, mod by @PetitPrince',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AlchemyPalette.of(context).secondaryText,
              ),
            ),
          ),
        ],
      );
}
