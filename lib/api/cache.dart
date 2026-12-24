import 'dart:async';
import 'dart:convert';

import 'package:json_annotation/json_annotation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../api/definitions.dart';
import '../utils/json_file.dart';

part 'cache.g.dart';

late Cache cache;

//Cache for miscellaneous things
@JsonSerializable()
class Cache {
  @JsonKey(defaultValue: [])
  List<Track> recognitionHistory = [];

  @JsonKey(defaultValue: [])
  List<Track> history = [];

  /// Best scores of the blind tests played on this device, by playlist
  @JsonKey(defaultValue: {})
  Map<String, int> blindTestScores = {};

  //All sorting cached
  @JsonKey(defaultValue: [])
  List<Sorting> sorts = [];

  //Sleep timer
  @JsonKey(includeFromJson: false)
  @JsonKey(includeToJson: false)
  DateTime? sleepTimerTime;
  @JsonKey(includeFromJson: false)
  @JsonKey(includeToJson: false)
  StreamSubscription? sleepTimer;

  //Search history
  @JsonKey(
      name: 'searchHistory2',
      toJson: _searchHistoryToJson,
      fromJson: _searchHistoryFromJson)
  List<SearchHistoryItem>? searchHistory;

  @JsonKey(defaultValue: [])
  List<HomePageSection> searchSections = [];

  /// When a new version of the app was last looked for, in milliseconds
  int? lastUpdateCheck;

  /// The last one that was found
  String? latestVersion;

  //If download threads warning was shown
  @JsonKey(defaultValue: false)
  bool threadsWarning = false;

  @JsonKey(includeFromJson: false)
  @JsonKey(includeToJson: false)
  bool wakelock = false;

  Cache();

  //Add to history
  void addToSearchHistory(dynamic item) async {
    searchHistory ??= [];

    // Remove duplicate
    int i = searchHistory!.indexWhere((e) => e.data.id == item.id);
    if (i != -1) {
      searchHistory!.removeAt(i);
    }

    if (item is Track) {
      searchHistory!.add(SearchHistoryItem(item, SearchHistoryItemType.TRACK));
    }
    if (item is Album) {
      searchHistory!.add(SearchHistoryItem(item, SearchHistoryItemType.ALBUM));
    }
    if (item is Artist) {
      searchHistory!.add(SearchHistoryItem(item, SearchHistoryItemType.ARTIST));
    }
    if (item is Playlist) {
      searchHistory!
          .add(SearchHistoryItem(item, SearchHistoryItemType.PLAYLIST));
    }
    if (item is Show) {
      // Without its episodes: there can be thousands
      final Show show = Show.fromJson(jsonDecode(item.toLightJson()));
      searchHistory!.add(SearchHistoryItem(show, SearchHistoryItemType.SHOW));
    }
    if (item is ShowEpisode) {
      searchHistory!.add(SearchHistoryItem(item, SearchHistoryItemType.EPISODE));
    }

    if (searchHistory!.length > 50) {
      searchHistory!.removeRange(0, searchHistory!.length - 50);
    }
    await save();
  }

  //Save, load
  static Future<String> getPath() async {
    return p.join(
        (await getApplicationDocumentsDirectory()).path, 'metacache.json');
  }

  static Future wipe() async => _file?.delete();

  static Future<Cache> load() async {
    _file = JsonFile(await Cache.getPath());
    final Object? saved = await _file!.read();
    if (saved is! Map<String, dynamic>) return Cache();
    try {
      return Cache.fromJson(saved);
    } catch (e, st) {
      // Only a cache: starting empty beats not starting at all
      Logger.root.severe('Unreadable cache, starting fresh', e, st);
      return Cache();
    }
  }

  static JsonFile? _file;
  static Future<void>? _pendingSave;

  /// Calls made close together share one write.
  Future<void> save() => _pendingSave ??=
          Future<void>.delayed(const Duration(milliseconds: 400)).then((_) {
        _pendingSave = null;
        return _file?.write(toJson());
      });

  //JSON
  factory Cache.fromJson(Map<String, dynamic> json) => _$CacheFromJson(json);
  Map<String, dynamic> toJson() => _$CacheToJson(this);

  //Search History JSON
  static List<SearchHistoryItem> _searchHistoryFromJson(List<dynamic>? json) {
    return (json ?? [])
        .map<SearchHistoryItem>((i) => _searchHistoryItemFromJson(i))
        .toList();
  }

  static SearchHistoryItem _searchHistoryItemFromJson(
      Map<String, dynamic> json) {
    SearchHistoryItemType type = SearchHistoryItemType.values[json['type']];
    dynamic data;
    switch (type) {
      case SearchHistoryItemType.TRACK:
        data = Track.fromJson(json['data']);
        break;
      case SearchHistoryItemType.ALBUM:
        data = Album.fromJson(json['data']);
        break;
      case SearchHistoryItemType.ARTIST:
        data = Artist.fromJson(json['data']);
        break;
      case SearchHistoryItemType.PLAYLIST:
        data = Playlist.fromJson(json['data']);
        break;
      case SearchHistoryItemType.SHOW:
        data = Show.fromJson(json['data']);
        break;
      case SearchHistoryItemType.EPISODE:
        data = ShowEpisode.fromJson(json['data']);
    }
    return SearchHistoryItem(data, type);
  }

  static List<Map<String, dynamic>> _searchHistoryToJson(
          List<SearchHistoryItem>? data) =>
      (data ?? [])
          .map<Map<String, dynamic>>(
              (i) => {'type': i.type.index, 'data': i.data.toJson()})
          .toList();
}

@JsonSerializable()
class SearchHistoryItem {
  dynamic data;
  SearchHistoryItemType type;

  SearchHistoryItem(this.data, this.type);

  Map<String, dynamic> toJson() {
    switch (type) {
      case SearchHistoryItemType.TRACK:
        return (data as Track).toJson();
      case SearchHistoryItemType.ALBUM:
        return (data as Album).toJson();
      case SearchHistoryItemType.ARTIST:
        return (data as Artist).toJson();
      case SearchHistoryItemType.PLAYLIST:
        return (data as Playlist).toJson();
      case SearchHistoryItemType.SHOW:
        return (data as Show).toJson();
      case SearchHistoryItemType.EPISODE:
        return (data as ShowEpisode).toJson();
    }
  }
}

enum SearchHistoryItemType { TRACK, ALBUM, ARTIST, PLAYLIST, SHOW, EPISODE }
