import 'dart:io';

import 'package:country_currency_pickers/country.dart';
import 'package:country_currency_pickers/country_picker_dialog.dart';
import 'package:country_currency_pickers/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:get_it/get_it.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:logging/logging.dart';
import 'package:share_plus/share_plus.dart';

import '../api/definitions.dart';
import '../api/library_export.dart';
import '../api/offline_library.dart';
import '../fonts/line_icons.dart';
import '../main.dart';
import '../service/audio_service.dart';
import '../service/surfaces.dart';
import '../settings.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'downloaded_screen.dart';
import 'importer_screen.dart';
import 'log_screen.dart';
import 'login_screen.dart';
import 'menu.dart';
import 'settings/about_screen.dart';
import 'settings/appearance_settings.dart';
import 'settings/content_language.dart';
import 'settings/downloads_settings.dart';
import 'settings/lastfm_login.dart';
import 'settings/lyrics_settings.dart';
import 'settings/quality_settings.dart';
import 'theme.dart';
import 'updater.dart';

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
  }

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

  // ---- Deezer ----

  Future<void> _chooseContentLanguage() async {
    final String? code = await chooseOne<String>(
      context,
      title: 'Content language'.i18n,
      selected: settings.deezerLanguage,
      choices: [
        for (final MapEntry(key: code, value: name) in contentLanguages.entries)
          Choice(code, name),
      ],
    );
    if (code != null) await _change(() => settings.deezerLanguage = code);
  }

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
              _change(() => settings.deezerCountry = country.isoCode ?? 'US'),
        ),
      );

  Future<void> _chooseBlindTest() async {
    final BlindTestType? type = await chooseOne<BlindTestType>(
      context,
      title: 'Blind tests'.i18n,
      selected: settings.blindTestType,
      choices: [
        Choice(
          BlindTestType.DEEZER,
          'Deezer',
          subtitle: 'The official ones. Requires Deezer Premium.'.i18n,
          leading: Image.asset('assets/deezer.png', width: 30, height: 30),
        ),
        Choice(
          BlindTestType.ALCHEMY,
          'Alchemy',
          subtitle: 'On this device, with more options.'.i18n,
          leading: Image.asset('assets/icon.png', width: 30, height: 30),
        ),
      ],
    );
    if (type != null) await _change(() => settings.blindTestType = type);
  }

  Future<void> _lastFm() async {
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
    await GetIt.I<AudioPlayerHandler>().disableLastFM();
  }

  /// How far the export is, while it runs
  String? _exported;

  Future<void> _exportLibrary() async {
    setState(() => _exported = 'Reading…'.i18n);
    final LibraryExport export = LibraryExport(
      onProgress: (done, total) {
        if (mounted) {
          setState(() => _exported = '%a of %b playlists'
              .i18n
              .replaceFirst('%a', '$done')
              .replaceFirst('%b', '$total'));
        }
      },
    );
    try {
      final File? file = await export.write();
      if (file == null) {
        toast('Nothing here yet'.i18n);
        if (mounted) setState(() => _exported = null);
        return;
      }
      if (export.missing.isNotEmpty) {
        toast('%s could not be read'
            .i18n
            .replaceFirst('%s', export.missing.join(', ')));
      }
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'text/csv')],
      ));
    } catch (e, st) {
      Logger.root.warning('Library not exported', e, st);
      toast('Deezer does not answer. Try again later.'.i18n);
    }
    if (mounted) setState(() => _exported = null);
  }

  Future<void> _logOut() async {
    final bool isSure = await confirm(
      context,
      title: 'Log out'.i18n,
      message: 'Are you sure you want to log out?'.i18n,
      action: 'Log out'.i18n,
    );
    if (isSure) await logOut();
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
                icon: LineIcons.settings,
                title: 'Download settings'.i18n,
                subtitle: 'Files, tags, export'.i18n,
                onTap: () => _open(const DownloadsSettings()),
              ),
            ],
          ),
          Group(
            title: 'Playback'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.equalizer,
                title: 'Audio quality'.i18n,
                onTap: () => _open(const QualitySettings()),
              ),
              GroupRow(
                icon: LineIcons.microphone,
                title: 'Lyrics'.i18n,
                subtitle: 'Where they come from, and in which order'.i18n,
                onTap: () => _open(const LyricsSettings()),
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
              GroupRow(
                icon: LineIcons.wave,
                title: 'Last.fm',
                subtitle: settings.lastFMUsername == null
                    ? 'Send what you listen to'.i18n
                    : 'What you listen to offline is sent later'.i18n,
                value: settings.lastFMUsername,
                onTap: _lastFm,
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
                value: settings.font == 'Deezer' ? 'Alchemy' : settings.font,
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
            title: 'Deezer',
            children: [
              GroupRow(
                icon: LineIcons.compass,
                title: 'Content language'.i18n,
                value: contentLanguages[settings.deezerLanguage] ??
                    settings.deezerLanguage,
                onTap: _chooseContentLanguage,
              ),
              GroupRow(
                icon: LineIcons.pin,
                title: 'Content country'.i18n,
                value: settings.deezerCountry,
                onTap: _chooseCountry,
              ),
              GroupRow(
                icon: LineIcons.music_quiz,
                title: 'Blind tests'.i18n,
                value: settings.blindTestType == BlindTestType.DEEZER
                    ? 'Deezer'
                    : 'Alchemy',
                onTap: _chooseBlindTest,
              ),
              SwitchRow(
                icon: LineIcons.arrow_time,
                title: 'Send what you listen to'.i18n,
                subtitle:
                    'Improves Flow and suggestions. What you play offline is sent later.'
                        .i18n,
                value: settings.logListen,
                onChanged: (v) => _change(() => settings.logListen = v),
              ),
              GroupRow(
                icon: LineIcons.arrows_start_end,
                title: 'Import playlists'.i18n,
                subtitle: 'From Spotify and other services'.i18n,
                onTap: () => openImporter(context),
              ),
              GroupRow(
                icon: LineIcons.share,
                title: 'Export my library'.i18n,
                subtitle: _exported ??
                    'Everything you keep, in one file: for Alchemy 3, or to have a copy'
                        .i18n,
                // What is on Deezer has to be read there
                isEnabled: _exported == null &&
                    (settings.arl == null || !network.isOffline),
                onTap: _exportLibrary,
              ),
              GroupRow(
                icon: LineIcons.lock,
                title: 'Copy the session token'.i18n,
                subtitle: 'It gives access to your account: keep it private.'
                    .i18n,
                onTap: () => copyToClipboard(settings.arl ?? ''),
              ),
            ],
          ),
          Group(
            title: 'Application'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.rocket,
                title: 'Updates'.i18n,
                onTap: () => _open(const UpdaterScreen()),
              ),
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
              GroupRow(
                icon: LineIcons.logo,
                title: 'About Alchemy'.i18n,
                onTap: () => _open(const CreditsScreen()),
              ),
            ],
          ),
          Group(
            children: [
              if (settings.arl == null)
                GroupRow(
                  icon: LineIcons.human_circle,
                  title: 'Log in'.i18n,
                  onTap: () => openLogin(context),
                )
              else
                GroupRow(
                  icon: LineIcons.logout,
                  title: 'Log out'.i18n,
                  isDestructive: true,
                  onTap: _logOut,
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
