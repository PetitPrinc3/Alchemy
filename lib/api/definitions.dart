import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../api/cache.dart';
import '../translations.i18n.dart';
import '../utils/cover_url.dart';
import '../utils/json_file.dart';

part 'definitions.g.dart';

/// Ids kept as "1,2,3" in the database.
List<String> _splitIds(dynamic ids) => ids is String
    ? ids.split(',').where((id) => id.isNotEmpty && id != 'null').toList()
    : const [];

Lyrics? _lyricsFromSQL(dynamic json) {
  if (json is! String || json.isEmpty) return null;
  final dynamic lyrics = jsonDecode(json);
  return lyrics is Map<String, dynamic> ? Lyrics.fromJson(lyrics) : null;
}

@JsonSerializable()
class Track {
  String? id;
  String? title;
  Album? album;
  List<Artist>? artists;
  Duration duration;
  ImageDetails? image;
  int? trackNumber;
  bool? offline;
  Lyrics? lyrics;
  bool? favorite;
  int? diskNumber;
  bool? explicit;
  //Date added to playlist / favorites
  int? addedDate;

  /// Of the file, for the music of the phone
  String? uri;

  Track(
      {this.id,
      this.title,
      this.duration = Duration.zero,
      this.album,
      this.uri,
      this.image,
      this.artists,
      this.trackNumber,
      this.offline,
      this.lyrics,
      this.favorite,
      this.diskNumber,
      this.explicit,
      this.addedDate});

  String? get artistString =>
      artists?.map<String>((art) => art.name ?? '').join(', ');
  String? get durationString =>
      "${duration.inMinutes}:${duration.inSeconds.remainder(60).toString().padLeft(2, '0')}";

  //MediaItem
  MediaItem toMediaItem() => MediaItem(
          title: title ?? '',
          album: album?.title ?? '',
          artist: artists?.firstOrNull?.name,
          displayTitle: title,
          displaySubtitle: artistString,
          displayDescription: album?.title,
          artUri: image?.full == null ? null : Uri.parse(image!.full!),
          duration: duration == Duration.zero ? null : duration,
          id: id ?? '',
          extras: {
            'uri': uri,
            'thumb': image?.thumb,
            'lyrics': jsonEncode(lyrics?.toJson()),
            'albumId': album?.id,
            'artists':
                jsonEncode(artists?.map<Map>((art) => art.toJson()).toList()),
          });

  factory Track.fromMediaItem(MediaItem mi) {
    //Load album, artists & originalId (if track is result of fallback).
    //It is stored separately, to save id and other metadata
    Album album = Album(title: mi.album);
    List<Artist> artists = [Artist(name: mi.displaySubtitle ?? mi.artist)];
    album.id = mi.extras?['albumId'];
    if (mi.extras?['artists'] != null) {
      artists = jsonDecode(mi.extras?['artists'])
          .map<Artist>((j) => Artist.fromJson(j))
          .toList();
    }
    return Track(
        title: mi.title.isEmpty ? mi.displayTitle : mi.title,
        artists: artists,
        album: album,
        id: mi.id,
        image: ImageDetails(
            // The original one: `artUri` may be a local copy
            fullUrl: mi.extras?['cover'] ?? mi.artUri?.toString(),
            thumbUrl: mi.extras?['thumb']),
        duration: mi.duration ?? Duration.zero,
        uri: mi.extras?['uri'],
        lyrics: Lyrics.fromJson(
            jsonDecode(((mi.extras ?? {})['lyrics']) ?? '{}') ?? {}));
  }

  Map<String, dynamic> toSQL({bool off = false}) => {
        'id': id,
        'title': title,
        'album': album?.id,
        'artists': artists?.map<String>((dynamic a) => a.id).join(','),
        'duration': duration.inSeconds,
        'image': image?.full,
        'trackNumber': trackNumber,
        'offline': off ? 1 : 0,
        'lyrics': jsonEncode(lyrics?.toJson()),
        'favorite': (favorite ?? false) ? 1 : 0,
        'diskNumber': diskNumber,
        'explicit': (explicit ?? false) ? 1 : 0,
        //'favoriteDate': favoriteDate
      };
  factory Track.fromSQL(Map<String, dynamic> data) => Track(
        id: data['trackId'] ?? data['id'], //If loading from downloads table
        title: data['title'],
        album: Album(id: data['album'], title: ''),
        duration: Duration(seconds: data['duration'] ?? 0),
        image: ImageDetails.fromSQL(data['image']),
        trackNumber: data['trackNumber'],
        artists: [for (final String id in _splitIds(data['artists'])) Artist(id: id)],
        offline: (data['offline'] == 1) ? true : false,
        // Not read with lists of tracks: they are heavy
        lyrics: _lyricsFromSQL(data['lyrics']),
        favorite: (data['favorite'] == 1) ? true : false,
        diskNumber: data['diskNumber'],
        explicit: (data['explicit'] == 1) ? true : false,
        //favoriteDate: data['favoriteDate']
      );

  factory Track.fromJson(Map<String, dynamic> json) => _$TrackFromJson(json);
  Map<String, dynamic> toJson() => _$TrackToJson(this);
}

enum AlbumType {
  ALBUM,
  SINGLE,
  EP,
}

@JsonSerializable()
class Album {
  String? id;
  String? title;
  List<Artist>? artists;
  List<Track>? tracks;
  ImageDetails? image;
  int? fans;
  bool? offline; //If the album is offline, or just saved in db as metadata
  bool? library;
  AlbumType? type;
  String? releaseDate;
  String? favoriteDate;

  Album(
      {this.id,
      this.title,
      this.image,
      this.artists,
      this.tracks,
      this.fans,
      this.offline,
      this.library,
      this.type,
      this.releaseDate,
      this.favoriteDate});

  String? get artistString =>
      artists?.map<String>((art) => art.name ?? '').join(', ');
  Duration get duration => tracks == null
      ? Duration(seconds: 0)
      : Duration(seconds: tracks!.fold(0, (v, t) => v += t.duration.inSeconds));
  String get durationString =>
      "${duration.inMinutes}:${duration.inSeconds.remainder(60).toString().padLeft(2, '0')}";
  String? get fansString => NumberFormat.compact().format(fans);

  Map<String, dynamic> toSQL({bool off = false}) => {
        'id': id,
        'title': title,
        'artists': (artists ?? []).map<String>((dynamic a) => a.id).join(','),
        'tracks': (tracks ?? []).map<String>((dynamic t) => t.id).join(','),
        'image': image?.full ?? '',
        'fans': fans,
        'offline': off ? 1 : 0,
        'library': (library ?? false) ? 1 : 0,
        'type': (type != null) ? AlbumType.values.indexOf(type!) : -1,
        'releaseDate': releaseDate,
        //'favoriteDate': favoriteDate
      };
  factory Album.fromSQL(Map<String, dynamic> data) => Album(
        id: data['id'],
        title: data['title'],
        artists: [for (final String id in _splitIds(data['artists'])) Artist(id: id)],
        tracks: [for (final String id in _splitIds(data['tracks'])) Track(id: id)],
        image: ImageDetails.fromSQL(data['image']),
        fans: data['fans'],
        offline: (data['offline'] == 1) ? true : false,
        library: (data['library'] == 1) ? true : false,
        type: AlbumType.values.elementAtOrNull(max(0, data['type'] ?? 0)) ??
            AlbumType.ALBUM,
        releaseDate: data['releaseDate'],
        //favoriteDate: data['favoriteDate']
      );

  factory Album.fromJson(Map<String, dynamic> json) => _$AlbumFromJson(json);
  Map<String, dynamic> toJson() => _$AlbumToJson(this);

  bool isIn(List<Album> listOfAlbums) {
    for (Album candidate in listOfAlbums) {
      if (id == candidate.id) {
        return true;
      }
    }
    return false;
  }
}

@JsonSerializable()
class Bio {
  String? summary;
  String? full;
  String? source;

  Bio({this.summary, this.full, this.source});

  //JSON
  factory Bio.fromJson(Map<String, dynamic> json) => _$BioFromJson(json);
  Map<String, dynamic> toJson() => _$BioToJson(this);
}

@JsonSerializable()
class Artist {
  String? id;
  String? name;
  List<Album> albums;
  List<Track> topTracks;
  List<Album>? featuredIn;
  List<Playlist>? playlists;
  List<Artist>? relatedArtists;
  Bio? biography;
  ImageDetails? image;
  int? fans;
  bool? offline;
  bool? library;
  bool? radio;
  String? favoriteDate;
  bool? hasNextPage;

  Artist(
      {this.id,
      this.name,
      this.albums = const [],
      this.topTracks = const [],
      this.image,
      this.fans,
      this.offline,
      this.library,
      this.radio,
      this.featuredIn,
      this.relatedArtists,
      this.playlists,
      this.biography,
      this.favoriteDate,
      this.hasNextPage});

  String get fansString => NumberFormat.decimalPattern().format(fans ?? 0);

  Map<String, dynamic> toSQL({bool off = false}) => {
        'id': id,
        'name': name,
        'albums': albums.map<String>((dynamic a) => a.id).join(','),
        'topTracks': topTracks.map<String>((dynamic t) => t.id).join(','),
        'image': image?.full ?? '',
        'fans': fans,
        'hasNextPage': (hasNextPage ?? true) ? 1 : 0,
        'offline': off ? 1 : 0,
        'library': (library ?? false) ? 1 : 0,
        'radio': (radio ?? false) ? 1 : 0,
        //'favoriteDate': favoriteDate
      };
  factory Artist.fromSQL(Map<String, dynamic> data) => Artist(
        id: data['id'],
        name: data['name'],
        topTracks: [
          for (final String id in _splitIds(data['topTracks'])) Track(id: id)
        ],
        albums: [
          for (final String id in _splitIds(data['albums']))
            Album(id: id, title: '')
        ],
        hasNextPage: (data['hasNextPage'] == 1) ? true : false,
        image: ImageDetails.fromSQL(data['image']),
        fans: data['fans'],
        offline: (data['offline'] == 1) ? true : false,
        library: (data['library'] == 1) ? true : false,
        radio: (data['radio'] == 1) ? true : false,
        //favoriteDate: data['favoriteDate']
      );

  factory Artist.fromJson(Map<String, dynamic> json) => _$ArtistFromJson(json);
  Map<String, dynamic> toJson() => _$ArtistToJson(this);

  bool isIn(List<Artist> listOfArtists) {
    for (Artist candidate in listOfArtists) {
      if (id == candidate.id) {
        return true;
      }
    }
    return false;
  }
}

@JsonSerializable()
class Playlist {
  String? id;
  String? title;
  List<Track>? tracks;
  ImageDetails? image;
  Duration? duration;
  int? trackCount;
  User? user;
  int? fans;
  bool? library;
  String? description;
  String addedDate;

  Playlist({
    this.id,
    this.title,
    this.tracks,
    this.image,
    this.trackCount,
    this.duration,
    this.user,
    this.fans,
    this.library,
    this.description,
    this.addedDate = '',
  });

  String get durationString =>
      "${duration?.inHours}:${duration?.inMinutes.remainder(60).toString().padLeft(2, '0')}:${duration?.inSeconds.remainder(60).toString().padLeft(2, '0')}";

  Map<String, dynamic> toSQL() => {
        'id': id,
        'title': title,
        'tracks': tracks?.map<String>((dynamic t) => t.id).join(','),
        'image': image?.full,
        'duration': duration?.inSeconds,
        'userId': user?.id,
        'userName': user?.name,
        'fans': fans,
        'description': description,
        'library': (library ?? false) ? 1 : 0
      };
  factory Playlist.fromSQL(dynamic data) => Playlist(
        id: data['id'].toString(),
        title: data['title'],
        description: data['description'],
        tracks: [for (final String id in _splitIds(data['tracks'])) Track(id: id)],
        trackCount: _splitIds(data['tracks']).length,
        image: ImageDetails.fromSQL(data['image']),
        duration: Duration(seconds: data?['duration'] ?? 0),
        user: User(id: data['userId'], name: data['userName']),
        fans: data['fans'],
        library: (data['library'] == 1) ? true : false,
      );

  factory Playlist.fromJson(Map<String, dynamic> json) =>
      _$PlaylistFromJson(json);
  Map<String, dynamic> toJson() => _$PlaylistToJson(this);

  bool isIn(List<Playlist> listOfPlaylists) {
    for (Playlist candidate in listOfPlaylists) {
      if (id == candidate.id) {
        return true;
      }
    }
    return false;
  }

  factory Playlist.fromMix(Mix trackList) => Playlist(
        id: trackList.id,
        title: trackList.title,
        tracks: trackList.tracks,
        image: trackList.image,
        duration: Duration.zero,
        trackCount: trackList.trackCount,
        description: trackList.description,
      );
}

@JsonSerializable()
class User {
  String? id;
  String? name;
  ImageDetails? image;

  User({this.id, this.name, this.image});

  //Mostly handled by playlist

  factory User.fromJson(Map<String, dynamic> json) => _$UserFromJson(json);
  Map<String, dynamic> toJson() => _$UserToJson(this);
}

@JsonSerializable()
class ImageDetails {
  String? fullUrl;
  String? thumbUrl;
  String? type;

  /// Four other pictures to show side by side, in the place of this one. Only for
  /// what is drawn: the rest of the world gets a single picture.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final List<ImageDetails>? parts;

  ImageDetails({this.fullUrl, this.thumbUrl, this.type, this.parts});

  //Get full/thumb with fallback
  String? get full => fullUrl ?? thumbUrl;
  String? get thumb => thumbUrl ?? fullUrl;

  /// Only the full size is kept in the database.
  factory ImageDetails.fromSQL(String? url) => url == null || url.isEmpty
      ? ImageDetails()
      : ImageDetails(fullUrl: url, thumbUrl: CoverUrl.sized(url, 180));

  factory ImageDetails.fromJson(Map<String, dynamic> json) =>
      _$ImageDetailsFromJson(json);
  Map<String, dynamic> toJson() => _$ImageDetailsToJson(this);
}

class SearchResults {
  dynamic bestResult;
  List<Track>? tracks;
  List<Album>? albums;
  List<Artist>? artists;
  List<Playlist>? playlists;
  List<Show>? shows;
  List<ShowEpisode>? episodes;

  SearchResults(
      {this.bestResult,
      this.tracks,
      this.albums,
      this.artists,
      this.playlists,
      this.shows,
      this.episodes});

  //Check if no search results
  bool get empty {
    return ((tracks == null || tracks!.isEmpty) &&
        (albums == null || albums!.isEmpty) &&
        (artists == null || artists!.isEmpty) &&
        (playlists == null || playlists!.isEmpty) &&
        (shows == null || shows!.isEmpty) &&
        (episodes == null || episodes!.isEmpty));
  }

}

@JsonSerializable()
class Lyrics {
  String? id;
  String? writers;
  List<SynchronizedLyric>? syncedLyrics;
  String? errorMessage;
  String? unsyncedLyrics;
  bool? isExplicit;
  String? copyright;

  Lyrics({
    this.id,
    this.writers,
    this.syncedLyrics,
    this.unsyncedLyrics,
    this.errorMessage,
    this.isExplicit,
    this.copyright,
  });

  static Lyrics error(String? message) => Lyrics(
        id: null,
        writers: null,
        syncedLyrics: [
          SynchronizedLyric(
            offset: const Duration(milliseconds: 0),
            text: 'Lyrics unavailable, empty or failed to load!'.i18n,
          ),
        ],
        errorMessage: message,
      );

  factory Lyrics.fromJson(Map<String, dynamic> json) => _$LyricsFromJson(json);
  Map<String, dynamic> toJson() => _$LyricsToJson(this);

  bool isLoaded() =>
      syncedLyrics?.isNotEmpty == true || unsyncedLyrics?.isNotEmpty == true;

  bool isSynced() =>
      syncedLyrics?.isNotEmpty == true && syncedLyrics!.length > 1;

  bool isUnsynced() => !isSynced() && unsyncedLyrics?.isNotEmpty == true;
}

@JsonSerializable()
class SynchronizedLyric {
  Duration? offset;
  Duration? duration;
  String? text;
  String? lrcTimestamp;

  SynchronizedLyric({this.offset, this.duration, this.text, this.lrcTimestamp});

  factory SynchronizedLyric.fromJson(Map<String, dynamic> json) =>
      _$SynchronizedLyricFromJson(json);
  Map<String, dynamic> toJson() => _$SynchronizedLyricToJson(this);
}

@JsonSerializable()
class QueueSource {
  String? id;
  String? text;
  String? source;

  QueueSource({this.id, this.text, this.source});

  factory QueueSource.fromJson(Map<String, dynamic> json) =>
      _$QueueSourceFromJson(json);
  Map<String, dynamic> toJson() => _$QueueSourceToJson(this);
}

@JsonSerializable()
class Mix {
  String? id;
  String? title;
  String? subtitle;
  String? description;
  int? trackCount;
  List<Track>? tracks;
  ImageDetails? image;
  String? flowType;

  Mix(
      {this.id,
      this.title,
      this.description,
      this.trackCount,
      this.tracks,
      this.image,
      this.subtitle,
      this.flowType});

  factory Mix.fromJson(Map<String, dynamic> json) => _$MixFromJson(json);
  Map<String, dynamic> toJson() => _$MixToJson(this);
}

@JsonSerializable()
class HomePage {
  HomePageSection? flowSection;
  HomePageSection? mainSection;
  List<HomePageSection> sections;

  HomePage({this.flowSection, this.mainSection, this.sections = const []});

  //Save/Load
  static Future<String> _getPath() async {
    Directory d = await getApplicationDocumentsDirectory();
    return p.join(d.path, 'homescreen.json');
  }

  static JsonFile? _savedFile;
  static Future<JsonFile> _file() async =>
      _savedFile ??= JsonFile(await _getPath());

  Future save() async => (await _file()).write(toJson());

  Future<HomePage> load() async {
    final Object? data = await (await _file()).read();
    if (data is! Map<String, dynamic>) {
      throw Exception('HomePage is not available.');
    }
    return HomePage.fromJson(data);
  }

  static Future wipe() async => (await _file()).delete();

  factory HomePage.fromJson(Map<String, dynamic> json) =>
      _$HomePageFromJson(json);
  Map<String, dynamic> toJson() => _$HomePageToJson(this);

}

@JsonSerializable()
class HomePageSection {
  String? title;
  HomePageSectionLayout? layout;
  HomePageSectionType? type;
  String? source;

  //For loading more items
  String? pagePath;
  bool? hasMore;

  @JsonKey(fromJson: _homePageItemFromJson, toJson: _homePageItemToJson)
  List<HomePageItem?>? items;

  HomePageSection(
      {this.layout,
      this.type,
      this.source,
      this.items,
      this.title,
      this.pagePath,
      this.hasMore});

  factory HomePageSection.fromJson(Map<String, dynamic> json) =>
      _$HomePageSectionFromJson(json);
  Map<String, dynamic> toJson() => _$HomePageSectionToJson(this);

  static dynamic _homePageItemFromJson(dynamic json) =>
      json.map<HomePageItem>((d) => HomePageItem.fromJson(d)).toList();
  static dynamic _homePageItemToJson(dynamic items) =>
      items.map((i) => i.toJson()).toList();
}

class HomePageItem {
  HomePageItemType? type;
  dynamic value;

  HomePageItem({this.type, this.value});

  factory HomePageItem.fromJson(Map<String, dynamic> json) {
    String t = json['type'];
    switch (t) {
      case 'TRACK':
        return HomePageItem(
            type: HomePageItemType.TRACK, value: Track.fromJson(json['value']));
      case 'FLOW':
        return HomePageItem(
            type: HomePageItemType.FLOW,
            value: FlowMood.fromJson(json['value']));
      case 'MIX':
        return HomePageItem(
            type: HomePageItemType.MIX,
            value: Mix.fromJson(json['value']));
      case 'PLAYLIST':
        return HomePageItem(
            type: HomePageItemType.PLAYLIST,
            value: Playlist.fromJson(json['value']));
      case 'ARTIST':
        return HomePageItem(
            type: HomePageItemType.ARTIST,
            value: Artist.fromJson(json['value']));
      case 'CHANNEL':
        return HomePageItem(
            type: HomePageItemType.CHANNEL,
            value: Channel.fromJson(json['value']));
      case 'ALBUM':
        return HomePageItem(
            type: HomePageItemType.ALBUM, value: Album.fromJson(json['value']));
      case 'SHOW':
        return HomePageItem(
            type: HomePageItemType.SHOW, value: Show.fromJson(json['value']));
      default:
        return HomePageItem();
    }
  }

  Map<String, dynamic> toJson() {
    String type = this.type.toString().split('.').last;
    return {'type': type, 'value': value.toJson()};
  }
}

@JsonSerializable()
class Channel {
  String? id;
  String? target;
  String? title;
  @JsonKey(fromJson: _colorFromJson, toJson: _colorToJson)
  Color? backgroundColor;
  ImageDetails? backgroundImage;

  Channel(
      {this.id,
      this.title,
      this.backgroundColor,
      this.target,
      this.backgroundImage});

  //JSON
  static int _colorToJson(Color? c) => c?.toARGB32() ?? 0;
  static Color _colorFromJson(int? v) => Color(v ?? Colors.blue.toARGB32());
  factory Channel.fromJson(Map<String, dynamic> json) =>
      _$ChannelFromJson(json);
  Map<String, dynamic> toJson() => _$ChannelToJson(this);
}

@JsonSerializable()
class FlowMood {
  String? id;
  String? target;
  String? title;
  ImageDetails? image;

  FlowMood({this.id, this.title, this.target, this.image});

  //JSON
  factory FlowMood.fromJson(Map<String, dynamic> json) =>
      _$FlowMoodFromJson(json);
  Map<String, dynamic> toJson() => _$FlowMoodToJson(this);
}

enum HomePageItemType {
  TRACK,
  FLOW,
  MIX,
  PLAYLIST,
  ARTIST,
  CHANNEL,
  ALBUM,
  SHOW
}

enum HomePageSectionLayout { ROW, GRID }

enum HomePageSectionType { FLOW, MAIN, OTHER }

enum RepeatType { NONE, LIST, TRACK }

enum LinkType { TRACK, ALBUM, ARTIST, PLAYLIST, SHOW }

class MusicLink {
  LinkType? type;
  String? id;

  MusicLink({this.type, this.id});

  //String to LinkType
  static LinkType? typeFromString(String t) {
    t = t.toLowerCase().trim();
    if (t == 'album') return LinkType.ALBUM;
    if (t == 'artist') return LinkType.ARTIST;
    if (t == 'playlist') return LinkType.PLAYLIST;
    if (t == 'track') return LinkType.TRACK;
    return null;
  }
}

//Sorting
enum SortType {
  DEFAULT,
  ALPHABETIC,
  ARTIST,
  ALBUM,
  RELEASE_DATE,
  POPULARITY,
  USER,
  TRACK_COUNT,
  DATE_ADDED
}

enum SortSourceTypes {
  //Library
  TRACKS,
  PLAYLISTS,
  ALBUMS,
  ARTISTS,

  PLAYLIST
}

@JsonSerializable()
class Sorting {
  SortType type;
  bool reverse;

  //For preserving sorting
  String? id;
  SortSourceTypes? sourceType;

  Sorting(
      {this.type = SortType.DEFAULT,
      this.reverse = false,
      this.id,
      this.sourceType});

  //Find index of sorting from cache
  static int? index(SortSourceTypes type, {String? id}) {
    //Find index
    int? index;
    if (id != null) {
      index = cache.sorts.indexWhere((s) => s.sourceType == type && s.id == id);
    } else {
      index = cache.sorts.indexWhere((s) => s.sourceType == type);
    }
    if (index == -1) return null;
    return index;
  }

  factory Sorting.fromJson(Map<String, dynamic> json) =>
      _$SortingFromJson(json);
  Map<String, dynamic> toJson() => _$SortingToJson(this);
}

@JsonSerializable()
class Show {
  String? name;
  String? description;
  String? authors;
  ImageDetails? image;
  String? id;

  /// Address of its RSS feed: where its episodes are
  String? feed;
  int? fans;
  bool? isExplicit;
  bool? isLibrary;
  List<ShowEpisode>? episodes;

  Show({
    this.name,
    this.authors,
    this.description,
    this.image,
    this.id,
    this.feed,
    this.fans,
    this.isExplicit,
    this.isLibrary,
    this.episodes,
  });

  bool isIn(List<Show> listOfShows) {
    for (Show candidate in listOfShows) {
      if (id == candidate.id) {
        return true;
      }
    }
    return false;
  }

  factory Show.fromSQL(Map<dynamic, dynamic> data) => Show(
        id: data['id'],
        name: data['name'],
        authors: data['authors'],
        feed: data['feed'],
        description: data['description'],
        fans: data['fans'],
        isExplicit: data['isExplicit'] == 1,
        isLibrary: data['isLibrary'] == 1,
        image: ImageDetails.fromSQL(data['image']),
      );

  Map<String, dynamic> toSQL({bool off = false}) => {
        'id': id,
        'name': name,
        'authors': authors,
        'feed': feed,
        'description': description,
        'fans': fans,
        'isExplicit': (isExplicit ?? false) ? 1 : 0,
        'isLibrary': (isLibrary ?? false) ? 1 : 0,
        'offline': off ? 1 : 0,
        'image': image?.fullUrl,
      };

  factory Show.fromJson(Map<String, dynamic> json) => _$ShowFromJson(json);
  Map<String, dynamic> toJson() => _$ShowToJson(this);

  /// Enough to name it and to open its page, for each of its episodes to carry.
  /// With the episodes inside, a podcast that has a thousand of them was written
  /// a thousand times: gigabytes.
  String toLightJson() => jsonEncode({
        'id': id,
        'name': name,
        'authors': authors,
        'feed': feed,
        'image': image?.toJson(),
      });
}

@JsonSerializable()
class ShowEpisode {
  String? id;
  String? title;
  String? description;
  String? url;
  Duration? duration;
  String? publishedDate;

  /// The same, to compare it
  DateTime? date;
  ImageDetails? image;
  bool? isExplicit;
  Show? show;

  ShowEpisode({
    this.id,
    this.title,
    this.description,
    this.url,
    this.duration,
    this.publishedDate,
    this.date,
    this.image,
    this.isExplicit,
    this.show,
  });

  bool isIn(List<ShowEpisode> listOfEpisode) {
    for (ShowEpisode candidate in listOfEpisode) {
      if (id == candidate.id) {
        return true;
      }
    }
    return false;
  }

  factory ShowEpisode.fromSQL(Map<dynamic, dynamic> data) => ShowEpisode(
      id: data['id'],
      title: data['title'],
      description: data['description'],
      url: data['url'],
      duration: Duration(seconds: data['duration'] ?? 0),
      publishedDate: data['publishedDate'],
      image: ImageDetails.fromSQL(data['image']),
      isExplicit: data['isExplicit'] == 1,
      show: Show(id: data['showId']));

  Map<String, dynamic> toSQL({bool off = false}) => {
        'id': id,
        'title': title,
        'description': description,
        'url': url,
        'duration': duration?.inSeconds,
        'publishedDate': publishedDate,
        'image': image?.fullUrl,
        'isExplicit': (isExplicit ?? false) ? 1 : 0,
        'showId': show?.id ?? '',
      };

  String get durationString =>
      "${duration?.inMinutes}:${duration?.inSeconds.remainder(60).toString().padLeft(2, '0')}";

  //Generate MediaItem for playback
  MediaItem toMediaItem(Show show) {
    return MediaItem(
      title: title ?? '',
      displayTitle: title,
      displaySubtitle: show.name,
      album: show.name ?? '',
      id: id ?? '',
      extras: {
        'showUrl': url,
        'show': show.toLightJson(),
        'thumb': image?.thumb ?? show.image?.thumb
      },
      displayDescription: description,
      duration: duration,
      artUri: image?.full == null ? null : Uri.parse(image!.full!),
    );
  }

  factory ShowEpisode.fromMediaItem(MediaItem mi) {
    final Object? show = mi.extras?['show'];
    return ShowEpisode(
      show: show is String
          ? Show.fromJson(jsonDecode(show) as Map<String, dynamic>)
          : null,
      image: ImageDetails(
        // The original one: `artUri` may be a local copy
        fullUrl: mi.extras?['cover'] ?? mi.artUri?.toString(),
        thumbUrl: mi.extras?['thumb'],
      ),
      id: mi.id,
      title: mi.title,
      description: mi.displayDescription,
      url: mi.extras?['showUrl'],
      duration: mi.duration,
    );
  }

  factory ShowEpisode.fromJson(Map<String, dynamic> json) =>
      _$ShowEpisodeFromJson(json);
  Map<String, dynamic> toJson() => _$ShowEpisodeToJson(this);
}

enum BlindTestSubType { TRACKS, ARTISTS }
