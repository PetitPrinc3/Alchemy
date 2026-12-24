import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../exports/foreign_library.dart';
import '../utils/json_file.dart';
import '../utils/track_match.dart';
import 'definitions.dart';
import 'waiting.dart';

final Listening listening = Listening();

/// A track that was listened to, here or on another service.
class PlayedTrack {
  PlayedTrack({
    required this.key,
    required this.title,
    required this.artists,
    this.album,
    this.isrc,
    this.id,
    this.cover,
    this.last,
  });

  factory PlayedTrack._fromJson(String key, Map<String, dynamic> json) =>
      PlayedTrack(
        key: key,
        title: json['t'] as String? ?? '',
        artists: [for (final Object? a in json['a'] as List? ?? const []) '$a'],
        album: json['b'] as String?,
        isrc: json['r'] as String?,
        id: json['i'] as String?,
        cover: json['c'] as String?,
        last: json['l'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['l'] as int)
            : null,
      ).._readCounts(json['s']);

  final String key;
  String title;
  List<String> artists;
  String? album;
  String? isrc;

  /// On YouTube Music, once it is known
  String? id;
  String? cover;
  DateTime? last;

  /// By source, then by year
  final Map<String, Map<int, Heard>> _counts = {};

  void _readCounts(Object? json) {
    if (json is! Map) return;
    for (final MapEntry(key: source, value: years) in json.entries) {
      _counts['$source'] = {
        for (final MapEntry(key: year, value: count) in (years as Map).entries)
          int.parse('$year'): Heard(count[0] as int, count[1] as int),
      };
    }
  }

  Map<String, dynamic> _toJson(bool Function(String source) isWanted) => {
    't': title,
    'a': artists,
    if (album != null) 'b': album,
    if (isrc != null) 'r': isrc,
    if (id != null) 'i': id,
    if (cover != null) 'c': cover,
    if (last != null) 'l': last!.millisecondsSinceEpoch,
    's': {
      for (final MapEntry(key: source, value: years) in _counts.entries)
        if (isWanted(source))
          source: {
            for (final MapEntry(key: year, value: heard) in years.entries)
              '$year': [heard.plays, heard.seconds],
          },
    },
  };

  /// In a year, or ever.
  Heard total([int? year]) {
    final Heard sum = Heard();
    for (final Map<int, Heard> years in _counts.values) {
      if (year != null) {
        if (years[year] case final Heard heard) sum.add(heard);
      } else {
        years.values.forEach(sum.add);
      }
    }
    return sum;
  }

  String get artist => artists.firstOrNull ?? '';

  MusicMatch get match => MusicMatch(
    id: id,
    title: title,
    artists: artists,
    album: album,
    isrc: isrc,
  );

  /// Can be played: it is looked for then, if it never was.
  Track toTrack() => Track(
    id: id ?? Waiting.idOfTrack(match),
    title: title,
    artists: [for (final String name in artists) Artist(name: name)],
    album: album == null ? null : Album(title: album),
    image: cover == null ? null : ImageDetails(fullUrl: cover),
  );
}

/// Everything that was listened to, summed up by track and by year. It feeds the
/// mixes and the yearly recap, and never leaves the phone.
///
/// Counts are kept apart by source: this phone, Spotify, another phone... The
/// same file can be imported twice, or a copy restored, without counting twice.
class Listening extends ChangeNotifier {
  JsonFile? _own;
  JsonFile? _others;

  /// Name of this phone among the sources
  String _name = _newName();

  static String _newName() =>
      'phone_${Random().nextInt(0x7fffffff).toRadixString(36)}';

  final Map<String, PlayedTrack> _tracks = {};

  /// By source, then by month
  final Map<String, Map<String, Heard>> _months = {};
  Timer? _saving;

  final Completer<void> _ready = Completer<void>();

  /// Read from the disk: years of music take a moment, nothing waits for them.
  Future<void> get ready => _ready.future;

  /// What this phone counts is written often: apart from years of imports
  Future<void> open(JsonFile own, JsonFile others) async {
    _own = own;
    _others = others;
    try {
      final (Object? mine, Object? theirs) = await (
        own.read(),
        others.read(),
      ).wait;
      if (theirs is Map<String, dynamic>) _read(theirs);
      if (mine is Map<String, dynamic>) {
        _name = mine['name'] as String? ?? _name;
        _read(mine);
      }
    } finally {
      _ready.complete();
    }
    notifyListeners();
  }

  /// Adds what a file holds. The largest count of each source wins.
  void _read(Map<String, dynamic> json) {
    for (final MapEntry(key: source, value: months)
        in (json['months'] as Map? ?? const {}).entries) {
      final Map<String, Heard> known = _months['$source'] ??= {};
      for (final MapEntry(key: month, value: count)
          in (months as Map).entries) {
        _keepMost(known, '$month', Heard(count[0] as int, count[1] as int));
      }
    }
    for (final MapEntry(:key, :value)
        in (json['tracks'] as Map? ?? const {}).entries) {
      if (value is! Map<String, dynamic>) continue;
      _merge(PlayedTrack._fromJson('$key', value));
    }
  }

  void _merge(PlayedTrack track) {
    final PlayedTrack? known = _tracks[track.key];
    if (known == null) {
      _tracks[track.key] = track;
      return;
    }
    known
      ..id ??= track.id
      ..cover ??= track.cover
      ..album ??= track.album
      ..isrc ??= track.isrc;
    if (known.last == null || (track.last?.isAfter(known.last!) ?? false)) {
      known.last = track.last;
    }
    for (final MapEntry(key: source, value: years) in track._counts.entries) {
      final Map<int, Heard> mine = known._counts[source] ??= {};
      for (final MapEntry(key: year, value: heard) in years.entries) {
        _keepMost(mine, year, heard);
      }
    }
  }

  static void _keepMost<K>(Map<K, Heard> counts, K key, Heard heard) {
    final Heard known = counts[key] ??= Heard();
    known
      ..plays = max(known.plays, heard.plays)
      ..seconds = max(known.seconds, heard.seconds);
  }

  Map<String, dynamic> _json(bool Function(String source) isWanted) => {
    'months': {
      for (final MapEntry(key: source, value: months) in _months.entries)
        if (isWanted(source))
          source: {
            for (final MapEntry(key: month, value: heard) in months.entries)
              month: [heard.plays, heard.seconds],
          },
    },
    'tracks': {
      for (final PlayedTrack track in _tracks.values)
        if (track._counts.keys.any(isWanted))
          track.key: track._toJson(isWanted),
    },
  };

  /// For the copy of the library: every source, this phone included.
  Map<String, dynamic> toJson() => _json((_) => true);

  /// Adds what a copy holds.
  Future<void> merge(Map<String, dynamic> copy) async {
    if (_own != null) await ready;
    _read(copy);
    notifyListeners();
    await _saveOthers();
    await _saveOwn();
  }

  // ---- What is listened to ----

  static const Duration _least = Duration(seconds: 30);

  /// [track] was played for [time]: under 30 seconds, it was skipped.
  void heard(Track track, Duration time, {DateTime? at}) {
    if (_own != null && !_ready.isCompleted) {
      // Counted once what came before is known
      unawaited(ready.then((_) => heard(track, time, at: at)));
      return;
    }
    final String title = track.title ?? '';
    if (title.isEmpty || time < const Duration(seconds: 2)) return;
    final DateTime now = at ?? DateTime.now();
    final Duration length = track.duration;
    // Shorter tracks exist, and some play again and again
    final Duration least = length > Duration.zero && length < _least * 2
        ? length ~/ 2
        : _least;
    final int plays = time < least
        ? 0
        : length == Duration.zero
        ? 1
        : max(1, (time.inSeconds / length.inSeconds).round());
    final List<String> artists = [
      for (final Artist a in track.artists ?? const <Artist>[]) ?a.name,
    ];
    final Heard count = Heard(plays, time.inSeconds);
    final String key = trackKey(title, artists.firstOrNull);
    final PlayedTrack played = _tracks[key] ??= PlayedTrack(
      key: key,
      title: title,
      artists: artists,
    );
    if (!Waiting.owns(track.id)) {
      played
        ..id = track.id
        ..cover = track.image?.thumb ?? played.cover;
    }
    played
      ..album ??= track.album?.title
      ..last = now;
    ((played._counts[_name] ??= {})[now.year] ??= Heard()).add(count);
    ((_months[_name] ??= {})[Listens.monthOf(now)] ??= Heard()).add(count);
    notifyListeners();
    _saving ??= Timer(const Duration(seconds: 20), flush);
  }

  /// Writes now what is not yet: the app may be closing.
  Future<void> flush() async {
    if (_saving == null) return;
    _saving!.cancel();
    _saving = null;
    await _saveOwn();
  }

  Future<void> _saveOwn() async =>
      _own?.write({'name': _name, ..._json((source) => source == _name)});

  Future<void> _saveOthers() async =>
      _others?.write(_json((source) => source != _name));

  /// The years spent on another service.
  Future<void> addForeign(Service service, Listens listens) async {
    if (_own != null) await ready;
    final String source = service.name;
    final Map<String, Heard> months = _months[source] ??= {};
    listens.months.forEach((month, heard) => _keepMost(months, month, heard));
    for (final MapEntry(:key, value: heard) in listens.tracks.entries) {
      _merge(
        PlayedTrack(
          key: key,
          title: heard.track.title,
          artists: heard.track.artists,
          album: heard.track.album,
          isrc: heard.track.isrc,
          id: heard.track.id,
          last: heard.last,
        ).._counts[source] = heard.byYear,
      );
    }
    notifyListeners();
    await _saveOthers();
  }

  /// A track was found on YouTube Music: it does not have to be looked for again.
  void learn(MusicMatch wanted, Track found) {
    final PlayedTrack? track =
        _tracks[trackKey(wanted.title, wanted.artists.firstOrNull)];
    if (track == null || track.id == found.id) return;
    track
      ..id = found.id
      ..cover = found.image?.thumb;
    _learning ??= Timer(const Duration(seconds: 30), () {
      _learning = null;
      unawaited(_saveOthers());
    });
  }

  Timer? _learning;

  Future<void> clear() async {
    _saving?.cancel();
    _saving = null;
    _tracks.clear();
    _months.clear();
    notifyListeners();
    await _saveOwn();
    await _others?.delete();
  }

  // ---- Questions ----

  bool get isEmpty => _tracks.isEmpty;
  Iterable<PlayedTrack> get tracks => _tracks.values;

  /// What waits under this id, see [Waiting].
  MusicMatch? wanted(String id) => _tracks.values
      .map((t) => t.match)
      .where((match) => Waiting.idOfTrack(match) == id)
      .firstOrNull;

  PlayedTrack? of(Track track) =>
      _tracks[trackKey(track.title ?? '', track.artists?.firstOrNull?.name)];

  /// Those with something to tell, latest first.
  List<int> get years {
    final Map<int, int> seconds = {};
    for (final Map<String, Heard> months in _months.values) {
      for (final MapEntry(key: month, value: heard) in months.entries) {
        final int year = int.parse(month.substring(0, 4));
        seconds[year] =
            (seconds[year] ?? 0) + heard.seconds + heard.plays * 180;
      }
    }
    return seconds.keys.where((y) => seconds[y]! > 1800).toList()
      ..sort((a, b) => b.compareTo(a));
  }

  /// January first.
  List<Heard> monthsOf(int year) => [
    for (int month = 1; month <= 12; month++)
      _months.values.fold(Heard(), (sum, months) {
        final Heard? heard =
            months['$year-${month.toString().padLeft(2, '0')}'];
        if (heard != null) sum.add(heard);
        return sum;
      }),
  ];

  /// Years of music take a while to sort: once is enough
  final Map<int?, List<PlayedTrack>> _sorted = {};

  @override
  void notifyListeners() {
    _sorted.clear();
    super.notifyListeners();
  }

  /// The most played first.
  List<PlayedTrack> top({int? year, int count = 50}) =>
      (_sorted[year] ??= _sort(year)).take(count).toList();

  List<PlayedTrack> _sort(int? year) {
    final List<(PlayedTrack, Heard)> played =
        [
          for (final PlayedTrack track in _tracks.values)
            if (track.total(year) case final Heard heard when heard.plays > 0)
              (track, heard),
        ]..sort((a, b) {
          final int plays = b.$2.plays.compareTo(a.$2.plays);
          return plays != 0 ? plays : b.$2.seconds.compareTo(a.$2.seconds);
        });
    return [for (final (PlayedTrack track, _) in played) track];
  }

  List<(String name, Heard heard)> topArtists({int? year, int count = 10}) {
    final Map<String, (String, Heard)> artists = {};
    for (final PlayedTrack track in _tracks.values) {
      final Heard heard = track.total(year);
      if (heard.plays == 0 || track.artist.isEmpty) continue;
      (artists[artistKey(track.artist)] ??= (
        track.artist,
        Heard(),
      )).$2.add(heard);
    }
    final List<(String, Heard)> sorted = artists.values.toList()
      ..sort((a, b) => b.$2.plays.compareTo(a.$2.plays));
    return sorted.take(count).toList();
  }
}
