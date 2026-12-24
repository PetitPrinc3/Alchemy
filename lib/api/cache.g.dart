// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cache.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Cache _$CacheFromJson(Map<String, dynamic> json) =>
    Cache()
      ..recognitionHistory =
          (json['recognitionHistory'] as List<dynamic>?)
              ?.map((e) => Track.fromJson(e as Map<String, dynamic>))
              .toList() ??
          []
      ..history =
          (json['history'] as List<dynamic>?)
              ?.map((e) => Track.fromJson(e as Map<String, dynamic>))
              .toList() ??
          []
      ..blindTestScores =
          (json['blindTestScores'] as Map<String, dynamic>?)?.map(
            (k, e) => MapEntry(k, (e as num).toInt()),
          ) ??
          {}
      ..sorts =
          (json['sorts'] as List<dynamic>?)
              ?.map((e) => Sorting.fromJson(e as Map<String, dynamic>))
              .toList() ??
          []
      ..searchHistory = Cache._searchHistoryFromJson(
        json['searchHistory2'] as List?,
      )
      ..searchSections =
          (json['searchSections'] as List<dynamic>?)
              ?.map((e) => HomePageSection.fromJson(e as Map<String, dynamic>))
              .toList() ??
          []
      ..lastUpdateCheck = (json['lastUpdateCheck'] as num?)?.toInt()
      ..latestVersion = json['latestVersion'] as String?
      ..threadsWarning = json['threadsWarning'] as bool? ?? false;

Map<String, dynamic> _$CacheToJson(Cache instance) => <String, dynamic>{
  'recognitionHistory': instance.recognitionHistory,
  'history': instance.history,
  'blindTestScores': instance.blindTestScores,
  'sorts': instance.sorts,
  'searchHistory2': Cache._searchHistoryToJson(instance.searchHistory),
  'searchSections': instance.searchSections,
  'lastUpdateCheck': instance.lastUpdateCheck,
  'latestVersion': instance.latestVersion,
  'threadsWarning': instance.threadsWarning,
};

SearchHistoryItem _$SearchHistoryItemFromJson(Map<String, dynamic> json) =>
    SearchHistoryItem(
      json['data'],
      $enumDecode(_$SearchHistoryItemTypeEnumMap, json['type']),
    );

Map<String, dynamic> _$SearchHistoryItemToJson(SearchHistoryItem instance) =>
    <String, dynamic>{
      'data': instance.data,
      'type': _$SearchHistoryItemTypeEnumMap[instance.type]!,
    };

const _$SearchHistoryItemTypeEnumMap = {
  SearchHistoryItemType.TRACK: 'TRACK',
  SearchHistoryItemType.ALBUM: 'ALBUM',
  SearchHistoryItemType.ARTIST: 'ARTIST',
  SearchHistoryItemType.PLAYLIST: 'PLAYLIST',
  SearchHistoryItemType.SHOW: 'SHOW',
  SearchHistoryItemType.EPISODE: 'EPISODE',
};
