import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/json_file.dart';

final EpisodeProgress episodeProgress = EpisodeProgress();

/// How far an episode was listened to.
@immutable
class Listened {
  const Listened({
    required this.position,
    required this.duration,
    required this.at,
    this.isDone = false,
  });

  final Duration position;

  /// Zero when unknown
  final Duration duration;
  final DateTime at;
  final bool isDone;

  Duration get left => duration - position;

  /// Between 0 and 1. Null when the length is unknown.
  double? get fraction => isDone
      ? 1
      : duration == Duration.zero
          ? null
          : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);
}

/// Remembers where each podcast episode was left, on this device.
///
/// The saved queue only knows the last thing that played: an episode left for
/// some music, or for another one, started again from its beginning.
class EpisodeProgress extends ChangeNotifier {
  EpisodeProgress({Future<String> Function()? path}) : _path = path;

  final Future<String> Function()? _path;

  /// Under that, it was only opened: nothing to go back to
  static const Duration _least = Duration(seconds: 10);
  static const int _maxEpisodes = 1000;

  final Map<String, Listened> _episodes = {};
  JsonFile? _file;
  Timer? _saving;
  Future<void> _written = Future.value();

  Future<void>? _ready;

  /// Read from the disk. Safe to call several times.
  Future<void> get ready => _ready ??= _read();

  Future<void> _read() async {
    final JsonFile file = _file = JsonFile(await _path?.call() ??
        p.join((await getApplicationDocumentsDirectory()).path,
            'episodes.json'));
    final Object? json = await file.read();
    if (json is! Map) return;
    for (final MapEntry(:key, :value) in json.entries) {
      // What was played meanwhile is more recent
      if (value is! List || value.length < 4 || _episodes.containsKey(key)) {
        continue;
      }
      _episodes['$key'] = Listened(
        position: Duration(milliseconds: value[0] as int),
        duration: Duration(milliseconds: value[1] as int),
        at: DateTime.fromMillisecondsSinceEpoch(value[2] as int),
        isDone: value[3] == 1,
      );
    }
    notifyListeners();
  }

  Listened? of(String? id) => _episodes[id];

  /// Where to start: the beginning if it was never opened, or finished.
  Duration startOf(String? id) {
    final Listened? listened = _episodes[id];
    return listened == null || listened.isDone
        ? Duration.zero
        : listened.position;
  }

  /// The episode to go on with, among these: the last one left unfinished.
  String? lastUnfinished(Iterable<String?> ids) {
    String? last;
    for (final String? id in ids) {
      final Listened? listened = _episodes[id];
      if (listened == null || listened.isDone) continue;
      if (last == null || listened.at.isAfter(_episodes[last]!.at)) last = id;
    }
    return last;
  }

  /// The end is a matter of credits: nobody goes back for these.
  static bool _isOver(Duration position, Duration duration) {
    if (duration == Duration.zero) return false;
    final int left = (duration - position).inMilliseconds;
    return left < min(30000, duration.inMilliseconds ~/ 20);
  }

  /// Called while it plays. The very beginning is ignored: the player is briefly
  /// there before it gets where it should.
  void save(String id, Duration position, Duration? duration) {
    if (position < _least) return;
    final Duration length = duration ?? _episodes[id]?.duration ?? Duration.zero;
    _put(
      id,
      Listened(
        position: position,
        duration: length,
        at: DateTime.now(),
        isDone: _isOver(position, length),
      ),
    );
  }

  void finish(String id, Duration? duration) {
    final Duration length = duration ?? _episodes[id]?.duration ?? Duration.zero;
    _put(
      id,
      Listened(
        position: length,
        duration: length,
        at: DateTime.now(),
        isDone: true,
      ),
    );
  }

  /// Chosen by the user: it starts from its beginning next time.
  void restart(String id) {
    if (_episodes.remove(id) == null) return;
    _changed();
  }

  void _put(String id, Listened listened) {
    _episodes[id] = listened;
    if (_episodes.length > _maxEpisodes) {
      final List<String> oldest = _episodes.keys.toList()
        ..sort((a, b) => _episodes[a]!.at.compareTo(_episodes[b]!.at));
      oldest
          .take(_episodes.length - _maxEpisodes)
          .toList()
          .forEach(_episodes.remove);
    }
    _changed();
  }

  void _changed() {
    notifyListeners();
    // Several jumps in a row are written once
    _saving ??= Timer(const Duration(seconds: 1), flush);
  }

  /// Writes now what is not yet: the app may be closing.
  Future<void> flush() {
    if (_saving == null) return _written;
    _saving!.cancel();
    _saving = null;
    return _written = _write();
  }

  Future<void> _write() async {
    await ready; // Never over what was not read yet
    await _file!.write({
      for (final MapEntry(key: id, value: e) in _episodes.entries)
        id: [
          e.position.inMilliseconds,
          e.duration.inMilliseconds,
          e.at.millisecondsSinceEpoch,
          e.isDone ? 1 : 0,
        ],
    });
  }

  /// The account is closed.
  Future<void> clear() async {
    _saving?.cancel();
    _saving = null;
    await ready;
    _episodes.clear();
    notifyListeners();
    await _file!.delete();
  }
}
