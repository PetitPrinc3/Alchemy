import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:alchemy/api/definitions.dart';
import 'package:external_path/external_path.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api/download.dart';
import 'main.dart';
import 'service/audio_service.dart';
import 'ui/cached_image.dart';
import 'ui/theme.dart';
import 'utils/json_file.dart';

part 'settings.g.dart';

late Settings settings;

@JsonSerializable()
class Settings {
  //Language
  @JsonKey(defaultValue: null)
  String? language;

  //Main
  @JsonKey(defaultValue: false)
  late bool ignoreInterruptions;

  //Account
  String? arl;

  /// Offline mode chosen by the user. For the actual state, see `network`.
  @JsonKey(defaultValue: false)
  bool forceOffline = false;

  /// Used for the music of the phone only
  @JsonKey(defaultValue: false)
  bool withoutAccount = false;

  /// The wave of the wallpaper follows the sound
  @JsonKey(defaultValue: false)
  bool reactiveWave = false;

  //Quality
  @JsonKey(defaultValue: AudioQuality.MP3_320)
  late AudioQuality wifiQuality;
  @JsonKey(defaultValue: AudioQuality.MP3_128)
  late AudioQuality mobileQuality;
  @JsonKey(defaultValue: AudioQuality.FLAC)
  late AudioQuality offlineQuality;
  @JsonKey(defaultValue: AudioQuality.FLAC)
  late AudioQuality downloadQuality;

  //Download options
  String? downloadPath;

  @JsonKey(defaultValue: '%artist% - %title%')
  late String downloadFilename;
  @JsonKey(defaultValue: true)
  late bool albumFolder;
  @JsonKey(defaultValue: true)
  late bool artistFolder;
  @JsonKey(defaultValue: false)
  late bool albumDiscFolder;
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
  @JsonKey(defaultValue: '%artist% - %title%')
  late String singletonFilename;
  @JsonKey(defaultValue: 1400)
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
      'label',
      'isrc',
      'upc',
      'trackTotal',
      'bpm',
      'lyrics',
      'genre',
      'contributors',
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
  @JsonKey(defaultValue: 'Deezer')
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

  //Deezer
  @JsonKey(defaultValue: 'en')
  late String deezerLanguage;
  @JsonKey(defaultValue: 'US')
  late String deezerCountry;
  @JsonKey(defaultValue: false)
  late bool logListen;
  @JsonKey(defaultValue: null)
  String? proxyAddress;
  @JsonKey(defaultValue: BlindTestType.DEEZER)
  BlindTestType blindTestType = BlindTestType.DEEZER;

  @JsonKey(defaultValue: ['DEEZER', 'LRCLIB', 'LYRICFIND'])
  List<String> lyricsProviders = ['DEEZER', 'LRCLIB', 'LYRICFIND'];

  @JsonKey(defaultValue: false)
  bool advancedLRCLib = false;

  @JsonKey(defaultValue: '')
  String? lyricfindKey;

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

  Settings({this.downloadPath, this.arl});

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

  //Get all available fonts
  List<String> get fonts {
    return ['Deezer', ...GoogleFonts.asMap().keys];
  }

  //JSON to forward into download service
  Map getServiceSettings() {
    return {'json': jsonEncode(toJson())};
  }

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
        return Settings.fromJson(saved);
      } catch (e, st) {
        Logger.root.severe('Settings lost', e, st);
        // The account is what matters most, above all without a network
        return Settings.fromJson({'arl': saved['arl']});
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

  Future save() async {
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

  //AudioQuality to deezer int
  int getQualityInt(AudioQuality q) {
    switch (q) {
      case AudioQuality.MP3_128:
        return 1;
      case AudioQuality.MP3_320:
        return 3;
      case AudioQuality.FLAC:
        return 9;
      //Deezer default
      default:
        return 8;
    }
  }

  static const Map<Themes, AlchemyPalette> _palettes = {
    Themes.Alchemy: AlchemyPalette.alchemy,
    Themes.Deezer: AlchemyPalette.deezer,
    Themes.Spotify: AlchemyPalette.spotify,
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
        font == 'Deezer' || !GoogleFonts.asMap().containsKey(font);
    final ThemeData base = palette.brightness == Brightness.dark
        ? ThemeData.dark()
        : ThemeData.light();
    return buildAlchemyTheme(
      palette,
      primaryColor: primaryColor,
      fontFamily: isDefaultFont ? 'Figtree' : null,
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

enum AudioQuality { MP3_128, MP3_320, FLAC, ASK }

enum Themes { Alchemy, Deezer, Spotify, Light, Black }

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
