// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Settings _$SettingsFromJson(Map<String, dynamic> json) =>
    Settings(downloadPath: json['downloadPath'] as String?)
      ..language = json['language'] as String?
      ..ignoreInterruptions = json['ignoreInterruptions'] as bool? ?? false
      ..forceOffline = json['forceOffline'] as bool? ?? false
      ..isWelcomed = json['isWelcomed'] as bool? ?? false
      ..episodeAlerts = json['episodeAlerts'] == null
          ? const EpisodeAlerts()
          : EpisodeAlerts.fromJson(
              json['episodeAlerts'] as Map<String, dynamic>,
            )
      ..checkUpdates = json['checkUpdates'] as bool? ?? true
      ..latestFavoritesFirst = json['latestFavoritesFirst'] as bool? ?? false
      ..searchSuggestions = json['searchSuggestions'] as bool? ?? true
      ..showLyrics = json['showLyrics'] as bool? ?? true
      ..keepHistory = json['keepHistory'] as bool? ?? true
      ..keepSearches = json['keepSearches'] as bool? ?? true
      ..reactiveWave = json['reactiveWave'] as bool? ?? false
      ..lyricsNotice = json['lyricsNotice'] as bool? ?? false
      ..wifiQuality =
          $enumDecodeNullable(_$AudioQualityEnumMap, json['wifiQuality']) ??
          AudioQuality.HIGH
      ..mobileQuality =
          $enumDecodeNullable(_$AudioQualityEnumMap, json['mobileQuality']) ??
          AudioQuality.HIGH
      ..offlineQuality =
          $enumDecodeNullable(_$AudioQualityEnumMap, json['offlineQuality']) ??
          AudioQuality.HIGH
      ..dataSaving =
          $enumDecodeNullable(_$DataSavingEnumMap, json['dataSaving']) ??
          DataSaving.balanced
      ..sameVolume = json['sameVolume'] as bool? ?? true
      ..crossfade = (json['crossfade'] as num?)?.toInt() ?? 0
      ..podcastSpeed = (json['podcastSpeed'] as num?)?.toDouble() ?? 1
      ..equalizer = json['equalizer'] == null
          ? const EqualizerChoice()
          : EqualizerChoice.fromJson(json['equalizer'] as Map<String, dynamic>)
      ..refusedTracks =
          $enumDecodeNullable(_$RefusedTracksEnumMap, json['refusedTracks']) ??
          RefusedTracks.replace
      ..downloadFilename =
          json['downloadFilename'] as String? ?? '%artist% - %title%'
      ..albumFolder = json['albumFolder'] as bool? ?? true
      ..artistFolder = json['artistFolder'] as bool? ?? true
      ..overwriteDownload = json['overwriteDownload'] as bool? ?? false
      ..downloadThreads = (json['downloadThreads'] as num?)?.toInt() ?? 2
      ..playlistFolder = json['playlistFolder'] as bool? ?? false
      ..downloadLyrics = json['downloadLyrics'] as bool? ?? true
      ..downloadArtistImages = json['downloadArtistImages'] as bool? ?? false
      ..trackCover = json['trackCover'] as bool? ?? false
      ..albumCover = json['albumCover'] as bool? ?? true
      ..nomediaFiles = json['nomediaFiles'] as bool? ?? false
      ..artistSeparator = json['artistSeparator'] as String? ?? ', '
      ..albumArtResolution =
          (json['albumArtResolution'] as num?)?.toInt() ?? 1000
      ..tags =
          (json['tags'] as List<dynamic>?)?.map((e) => e as String).toList() ??
          [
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
          ]
      ..theme =
          $enumDecodeNullable(_$ThemesEnumMap, json['theme']) ?? Themes.Alchemy
      ..useSystemTheme = json['useSystemTheme'] as bool? ?? false
      ..colorGradientBackground =
          json['colorGradientBackground'] as bool? ?? true
      ..blurPlayerBackground = json['blurPlayerBackground'] as bool? ?? false
      ..font = json['font'] as String? ?? 'Figtree'
      ..lyricsVisualizer = json['lyricsVisualizer'] as bool? ?? false
      ..displayMode = (json['displayMode'] as num?)?.toInt()
      ..primaryColor = Settings._colorFromJson(
        (json['primaryColor'] as num?)?.toInt(),
      )
      ..useArtColor = json['useArtColor'] as bool? ?? false
      ..country = json['country'] as String?
      ..keys =
          (json['keys'] as Map<String, dynamic>?)?.map(
            (k, e) => MapEntry(k, e as String),
          ) ??
          {}
      ..lastFMUsername = json['lastFMUsername'] as String?
      ..lastFMPassword = json['lastFMPassword'] as String?
      ..spotifyClientId = json['spotifyClientId'] as String?
      ..spotifyClientSecret = json['spotifyClientSecret'] as String?
      ..spotifyCredentials = json['spotifyCredentials'] == null
          ? null
          : SpotifyCredentialsSave.fromJson(
              json['spotifyCredentials'] as Map<String, dynamic>,
            );

Map<String, dynamic> _$SettingsToJson(Settings instance) => <String, dynamic>{
  'language': instance.language,
  'ignoreInterruptions': instance.ignoreInterruptions,
  'forceOffline': instance.forceOffline,
  'isWelcomed': instance.isWelcomed,
  'episodeAlerts': instance.episodeAlerts,
  'checkUpdates': instance.checkUpdates,
  'latestFavoritesFirst': instance.latestFavoritesFirst,
  'searchSuggestions': instance.searchSuggestions,
  'showLyrics': instance.showLyrics,
  'keepHistory': instance.keepHistory,
  'keepSearches': instance.keepSearches,
  'reactiveWave': instance.reactiveWave,
  'lyricsNotice': instance.lyricsNotice,
  'wifiQuality': _$AudioQualityEnumMap[instance.wifiQuality]!,
  'mobileQuality': _$AudioQualityEnumMap[instance.mobileQuality]!,
  'offlineQuality': _$AudioQualityEnumMap[instance.offlineQuality]!,
  'dataSaving': _$DataSavingEnumMap[instance.dataSaving]!,
  'sameVolume': instance.sameVolume,
  'crossfade': instance.crossfade,
  'podcastSpeed': instance.podcastSpeed,
  'equalizer': instance.equalizer,
  'refusedTracks': _$RefusedTracksEnumMap[instance.refusedTracks]!,
  'downloadPath': instance.downloadPath,
  'downloadFilename': instance.downloadFilename,
  'albumFolder': instance.albumFolder,
  'artistFolder': instance.artistFolder,
  'overwriteDownload': instance.overwriteDownload,
  'downloadThreads': instance.downloadThreads,
  'playlistFolder': instance.playlistFolder,
  'downloadLyrics': instance.downloadLyrics,
  'downloadArtistImages': instance.downloadArtistImages,
  'trackCover': instance.trackCover,
  'albumCover': instance.albumCover,
  'nomediaFiles': instance.nomediaFiles,
  'artistSeparator': instance.artistSeparator,
  'albumArtResolution': instance.albumArtResolution,
  'tags': instance.tags,
  'theme': _$ThemesEnumMap[instance.theme]!,
  'useSystemTheme': instance.useSystemTheme,
  'colorGradientBackground': instance.colorGradientBackground,
  'blurPlayerBackground': instance.blurPlayerBackground,
  'font': instance.font,
  'lyricsVisualizer': instance.lyricsVisualizer,
  'displayMode': instance.displayMode,
  'primaryColor': Settings._colorToJson(instance.primaryColor),
  'useArtColor': instance.useArtColor,
  'country': instance.country,
  'keys': instance.keys,
  'lastFMUsername': instance.lastFMUsername,
  'lastFMPassword': instance.lastFMPassword,
  'spotifyClientId': instance.spotifyClientId,
  'spotifyClientSecret': instance.spotifyClientSecret,
  'spotifyCredentials': instance.spotifyCredentials,
};

const _$AudioQualityEnumMap = {
  AudioQuality.HIGH: 'HIGH',
  AudioQuality.LOW: 'LOW',
};

const _$DataSavingEnumMap = {
  DataSaving.off: 'off',
  DataSaving.balanced: 'balanced',
  DataSaving.most: 'most',
};

const _$RefusedTracksEnumMap = {
  RefusedTracks.replace: 'replace',
  RefusedTracks.account: 'youtube',
  RefusedTracks.skip: 'skip',
};

const _$ThemesEnumMap = {
  Themes.Alchemy: 'Alchemy',
  Themes.Plum: 'Plum',
  Themes.Graphite: 'Graphite',
  Themes.Light: 'Light',
  Themes.Black: 'Black',
};

SpotifyCredentialsSave _$SpotifyCredentialsSaveFromJson(
  Map<String, dynamic> json,
) => SpotifyCredentialsSave(
  accessToken: json['accessToken'] as String?,
  refreshToken: json['refreshToken'] as String?,
  scopes: (json['scopes'] as List<dynamic>?)?.map((e) => e as String).toList(),
  expiration: json['expiration'] == null
      ? null
      : DateTime.parse(json['expiration'] as String),
);

Map<String, dynamic> _$SpotifyCredentialsSaveToJson(
  SpotifyCredentialsSave instance,
) => <String, dynamic>{
  'accessToken': instance.accessToken,
  'refreshToken': instance.refreshToken,
  'scopes': instance.scopes,
  'expiration': instance.expiration?.toIso8601String(),
};
