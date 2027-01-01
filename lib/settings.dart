import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:external_path/external_path.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api/download.dart';
import 'api/episode_alerts.dart';
import 'api/other_versions.dart';
import 'main.dart';
import 'service/audio_service.dart';
import 'service/sound.dart';
import 'ui/cached_image.dart';
import 'ui/theme.dart';
import 'utils/data_use.dart';
import 'utils/json_file.dart';
import 'utils/service_keys.dart';

part 'settings.g.dart';

late Settings settings;

/// Nothing is remembered while it is on. Until the app is closed, never longer:
/// forgotten there, it would empty the mixes without a word.
final ValueNotifier<bool> isListeningPrivately = ValueNotifier(false);

@JsonSerializable()
class Settings {
  //Language
  @JsonKey(defaultValue: null)
  String? language;

  //Main
  @JsonKey(defaultValue: false)
  late bool ignoreInterruptions;

  /// Offline mode chosen by the user. For the actual state, see `network`.
  @JsonKey(defaultValue: false)
  bool forceOffline = false;

  /// The first screen was seen
  @JsonKey(defaultValue: false)
  bool isWelcomed = false;

  /// The wave of the wallpaper follows the sound
  @JsonKey(defaultValue: false)
  bool reactiveWave = false;

  /// The words of the song in the notifications, line by line
  @JsonKey(defaultValue: false)
  bool lyricsNotice = false;

  /// New episodes of the podcasts
  @JsonKey(defaultValue: EpisodeAlerts.new)
  EpisodeAlerts episodeAlerts = const EpisodeAlerts();

  /// Looks for a new version of the app, once a day
  @JsonKey(defaultValue: true)
  bool checkUpdates = true;

  /// The favorites from the latest to the oldest, not the other way round
  @JsonKey(defaultValue: false)
  bool latestFavoritesFirst = false;

  //Privacy
  /// What is typed in the search is sent before it is over
  @JsonKey(defaultValue: true)
  bool searchSuggestions = true;

  /// Lyrics are asked to LRCLIB, with the title and the artist
  @JsonKey(defaultValue: true)
  bool showLyrics = true;

  /// For the mixes, the recap and the last tracks played
  @JsonKey(defaultValue: true)
  bool keepHistory = true;

  /// The history of the search
  @JsonKey(defaultValue: true)
  bool keepSearches = true;

  //Quality
  @JsonKey(defaultValue: AudioQuality.HIGH)
  late AudioQuality wifiQuality;
  @JsonKey(defaultValue: AudioQuality.HIGH)
  late AudioQuality mobileQuality;
  @JsonKey(defaultValue: AudioQuality.HIGH)
  late AudioQuality offlineQuality;

  /// On mobile data
  @JsonKey(defaultValue: DataSaving.balanced)
  DataSaving dataSaving = DataSaving.balanced;

  /// The one that is really used there
  @JsonKey(includeFromJson: false, includeToJson: false)
  AudioQuality get qualityOnMobile =>
      dataSaving == DataSaving.most ? AudioQuality.LOW : mobileQuality;

  //Sound
  /// Every track as loud as the others
  @JsonKey(defaultValue: true)
  bool sameVolume = true;

  /// Seconds that a track takes to fade into the next one, 0 not to
  @JsonKey(defaultValue: 0)
  int crossfade = 0;

  @JsonKey(defaultValue: 1)
  double podcastSpeed = 1;

  @JsonKey(defaultValue: EqualizerChoice.new)
  EqualizerChoice equalizer = const EqualizerChoice();

  /// An age limit, a country...
  @JsonKey(defaultValue: RefusedTracks.replace)
  RefusedTracks refusedTracks = RefusedTracks.replace;

  //Download options
  String? downloadPath;

  @JsonKey(defaultValue: '%artist% - %title%')
  late String downloadFilename;
  @JsonKey(defaultValue: true)
  late bool albumFolder;
  @JsonKey(defaultValue: true)
  late bool artistFolder;
  @JsonKey(defaultValue: false)
  late bool overwriteDownload;
  @JsonKey(defaultValue: 2)
  late int downloadThreads;
  @JsonKey(defaultValue: false)
  late bool playlistFolder;
  @JsonKey(defaultValue: true)
  late bool downloadLyrics;
  @JsonKey(defaultValue: false)
  late bool downloadArtistImages;
  @JsonKey(defaultValue: false)
  late bool trackCover;
  @JsonKey(defaultValue: true)
  late bool albumCover;
  @JsonKey(defaultValue: false)
  late bool nomediaFiles;
  @JsonKey(defaultValue: ', ')
  late String artistSeparator;
  @JsonKey(defaultValue: 1000)
  late int albumArtResolution;
  @JsonKey(
    defaultValue: [
      'title',
      'album',
      'artist',
      'track',
      'disc',
      'albumArtist',
      'date',
      'trackTotal',
      'lyrics',
      'art',
    ],
  )
  late List<String> tags;

  //Appearance
  @JsonKey(defaultValue: Themes.Alchemy)
  late Themes theme;
  @JsonKey(defaultValue: false)
  late bool useSystemTheme;
  @JsonKey(defaultValue: true)
  late bool colorGradientBackground;
  @JsonKey(defaultValue: false)
  late bool blurPlayerBackground;
  @JsonKey(defaultValue: defaultFont)
  late String font;
  @JsonKey(defaultValue: false)
  late bool lyricsVisualizer;
  @JsonKey(defaultValue: null)
  int? displayMode;

  //Colors
  @JsonKey(toJson: _colorToJson, fromJson: _colorFromJson)
  Color primaryColor = AlchemyColors.liquid;
  static Color get secondaryText =>
      _palettes[settings._effectiveTheme]!.secondaryText;

  static int _colorToJson(Color c) => c.toARGB32();
  static Color _colorFromJson(int? v) =>
      v == null ? AlchemyColors.liquid : Color(v);

  @JsonKey(defaultValue: false)
  bool useArtColor = false;
  StreamSubscription? _useArtColorSub;

  /// Of the charts and the new releases. Null for the country of the phone.
  @JsonKey(defaultValue: null)
  String? country;

  /// Keys typed in the app, by name. See [ServiceKey].
  @JsonKey(defaultValue: {})
  Map<String, String> keys = {};

  //LastFM
  @JsonKey(defaultValue: null)
  String? lastFMUsername;
  @JsonKey(defaultValue: null)
  String? lastFMPassword;

  //Spotify
  @JsonKey(defaultValue: null)
  String? spotifyClientId;
  @JsonKey(defaultValue: null)
  String? spotifyClientSecret;
  @JsonKey(defaultValue: null)
  SpotifyCredentialsSave? spotifyCredentials;

  Settings({this.downloadPath});

  /// Null to follow the system
  Locale? get locale {
    final List<String> parts = language?.split('_') ?? const [];
    return parts.length < 2 ? null : Locale(parts[0], parts[1]);
  }

  ThemeData get themeData => themeDataFor(_effectiveTheme);

  /// The chosen theme, or the one that matches the system if asked to follow it
  Themes get _effectiveTheme {
    if (!useSystemTheme) return theme;
    if (PlatformDispatcher.instance.platformBrightness == Brightness.light) {
      return Themes.Light;
    }
    return theme == Themes.Light ? Themes.Alchemy : theme;
  }

  /// The one that comes with the app
  static const String defaultFont = 'Figtree';

  //Get all available fonts
  List<String> get fonts => [
        defaultFont,
        ...GoogleFonts.asMap().keys.where((name) => name != defaultFont),
      ];

  /// What the download service needs, and nothing else.
  Map<String, String> getServiceSettings() => {
        'json': jsonEncode({
          'downloadThreads': downloadThreads,
          'overwriteDownload': overwriteDownload,
          'downloadLyrics': downloadLyrics,
          'trackCover': trackCover,
          'albumCover': albumCover,
          'nomediaFiles': nomediaFiles,
          'offlineQuality': offlineQuality.name,
          'tags': tags,
        }),
      };

  void updateUseArtColor(bool v) {
    useArtColor = v;
    if (v) {
      //On media item change set color
      _useArtColorSub = GetIt.I<AudioPlayerHandler>().mediaItem.listen((
        event,
      ) async {
        if (event == null || event.artUri == null) return;
        primaryColor = await imagesDatabase.getPrimaryColor(
          event.artUri.toString(),
        );
        updateTheme();
      });
    } else {
      //Cancel stream subscription
      _useArtColorSub?.cancel();
      _useArtColorSub = null;
    }
  }

  //Load settings/init
  Future<Settings> loadSettings() async {
    final Object? saved = await (await _file()).read();
    if (saved is Map<String, dynamic>) {
      try {
        return Settings.fromJson(saved).._useKeys();
      } catch (e, st) {
        Logger.root.severe('Settings lost', e, st);
        // Set by the user, and nowhere else
        return Settings.fromJson({
          'keys': saved['keys'],
          'downloadPath': saved['downloadPath'],
        }).._useKeys();
      }
    }
    Settings s = Settings.fromJson({});
    //Set default path, because async
    s.downloadPath = (await ExternalPath.getExternalStoragePublicDirectory(
      ExternalPath.DIRECTORY_MUSIC,
    ));
    s.save();
    return s;
  }

  void _useKeys() => ServiceKey.typed = keys;

  Future save() async {
    _useKeys();
    await (await _file()).write(toJson());
    try {
      await downloadManager.updateServiceSettings();
    } catch (e) {
      // The download service only exists while the app is open
      Logger.root.info('Settings not sent to the download service: $e');
    }
  }

  static JsonFile? _jsonFile;
  Future<JsonFile> _file() async => _jsonFile ??= JsonFile(await getPath());

  Future updateAudioServiceQuality() async {
    await GetIt.I<AudioPlayerHandler>().updateQueueQuality();
    //Send wifi & mobile quality to audio service isolate
    //await GetIt.I<AudioPlayerHandler>().customAction(
    //    'updateQuality', {'mobileQuality': getQualityInt(mobileQuality), 'wifiQuality': getQualityInt(wifiQuality)});
  }

  static const Map<Themes, AlchemyPalette> _palettes = {
    Themes.Alchemy: AlchemyPalette.alchemy,
    Themes.Plum: AlchemyPalette.plum,
    Themes.Graphite: AlchemyPalette.graphite,
    Themes.Light: AlchemyPalette.light,
    Themes.Black: AlchemyPalette.black,
  };

  // `themeData` is read by many widgets: only build a theme when it changes
  final Map<Themes, ThemeData> _themeCache = {};
  (Color, String)? _themeCacheKey;

  ThemeData themeDataFor(Themes theme) {
    final (Color, String) key = (primaryColor, font);
    if (_themeCacheKey != key) {
      _themeCache.clear();
      _themeCacheKey = key;
    }
    return _themeCache[theme] ??= _buildTheme(theme);
  }

  ThemeData _buildTheme(Themes theme) {
    final AlchemyPalette palette = _palettes[theme]!;
    // Google Fonts drops a font from time to time: back to the default one then
    final bool isDefaultFont =
        font == defaultFont || !GoogleFonts.asMap().containsKey(font);
    final ThemeData base = palette.brightness == Brightness.dark
        ? ThemeData.dark()
        : ThemeData.light();
    return buildAlchemyTheme(
      palette,
      primaryColor: primaryColor,
      fontFamily: isDefaultFont ? defaultFont : null,
      textTheme:
          isDefaultFont ? null : GoogleFonts.getTextTheme(font, base.textTheme),
    );
  }

  //Check if is dark, can't use theme directly, because of system themes, and Theme.of(context).brightness broke
  bool get isDark => _effectiveTheme != Themes.Light;

  Future<String> getPath() async =>
      p.join((await getApplicationDocumentsDirectory()).path, 'settings.json');

  //JSON
  factory Settings.fromJson(Map<String, dynamic> json) =>
      _$SettingsFromJson(json);
  Map<String, dynamic> toJson() => _$SettingsToJson(this);
}

enum AudioQuality {
  /// The best there is: Opus at 130 to 160 kbps
  HIGH,

  /// Half the data, still fine for music
  LOW,
}

enum Themes { Alchemy, Plum, Graphite, Light, Black }

@JsonSerializable()
class SpotifyCredentialsSave {
  String? accessToken;
  String? refreshToken;
  List<String>? scopes;
  DateTime? expiration;

  SpotifyCredentialsSave({
    this.accessToken,
    this.refreshToken,
    this.scopes,
    this.expiration,
  });

  //JSON
  factory SpotifyCredentialsSave.fromJson(Map<String, dynamic> json) =>
      _$SpotifyCredentialsSaveFromJson(json);
  Map<String, dynamic> toJson() => _$SpotifyCredentialsSaveToJson(this);
}
