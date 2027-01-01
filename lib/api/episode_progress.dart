import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/json_file.dart';
import 'definitions.dart';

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

  /// What those left unfinished are, to show them where nothing else tells
  final Map<String, (ShowEpisode, Show)> _about = {};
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
    _add(json);
    notifyListeners();
  }

  void _add(Map<dynamic, dynamic> json) {
    for (final MapEntry(:key, :value) in json.entries) {
      if (value is! List || value.length < 4) continue;
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(value[2] as int);
      // The last time it was listened to is the one that counts
      if (_episodes[key]?.at.isAfter(at) ?? false) continue;
      _episodes['$key'] = Listened(
        position: Duration(milliseconds: value[0] as int),
        duration: Duration(milliseconds: value[1] as int),
        at: at,
        isDone: value[3] == 1,
      );
      if (value.elementAtOrNull(4) case {
        'episode': final Map<String, dynamic> episode,
        'show': final Map<String, dynamic> show,
      }) {
        _about['$key'] = (ShowEpisode.fromJson(episode), Show.fromJson(show));
      }
    }
  }

  /// For the copy of the library.
  Map<String, dynamic> toJson() => {
        for (final MapEntry(key: id, value: e) in _episodes.entries)
          id: [
            e.position.inMilliseconds,
            e.duration.inMilliseconds,
            e.at.millisecondsSinceEpoch,
            e.isDone ? 1 : 0,
            if (_about[id] case (final ShowEpisode episode, final Show show))
              {
                'episode': episode,
                'show': jsonDecode(show.toLightJson()),
              },
          ],
      };

  /// Adds what a copy holds.
  Future<void> merge(Map<dynamic, dynamic> copy) async {
    await ready;
    _add(copy);
    notifyListeners();
    await _write();
  }

  /// Takes the place of all that is there: it was put together with what other
  /// devices have.
  Future<void> replaceAll(Map<String, dynamic> episodes) async {
    await ready;
    _episodes.clear();
    _about.clear();
    _add(episodes);
    notifyListeners();
    await _write();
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

  /// Those left unfinished, the last one first.
  List<(ShowEpisode, Show)> started({int count = 10}) {
    final List<String> ids = _about.keys
        .where((id) => !(_episodes[id]?.isDone ?? true))
        .toList()
      ..sort((a, b) => _episodes[b]!.at.compareTo(_episodes[a]!.at));
    return [for (final String id in ids.take(count)) _about[id]!];
  }

  /// Tells what an episode is, if it was left unfinished before anybody did.
  void describe(ShowEpisode episode, Show show) {
    final String? id = episode.id;
    if (_about.containsKey(id) || (_episodes[id]?.isDone ?? true)) return;
    _about[id!] = _light(episode, show);
    _changed();
  }

  static (ShowEpisode, Show) _light(ShowEpisode episode, Show show) {
    // A show comes with all of its episodes, and some notes are books
    final String text = episode.description ?? '';
    return (
      ShowEpisode(
        id: episode.id,
        title: episode.title,
        description: text.length > 1500 ? '${text.substring(0, 1500)}…' : text,
        url: episode.url,
        duration: episode.duration,
        publishedDate: episode.publishedDate,
        date: episode.date,
        image: episode.image,
        isExplicit: episode.isExplicit,
      ),
      Show.fromJson(jsonDecode(show.toLightJson()) as Map<String, dynamic>),
    );
  }

  /// Called while it plays. The very beginning is ignored: the player is briefly
  /// there before it gets where it should.
  void save(String id, Duration position, Duration? duration,
      {ShowEpisode Function()? about}) {
    if (position < _least) return;
    if (about != null && !_about.containsKey(id)) {
      final ShowEpisode episode = about();
      if (episode.show case final Show show) {
        _about[id] = _light(episode, show);
      }
    }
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
    _about.remove(id);
    if (_episodes.remove(id) == null) return;
    _changed();
  }

  void _put(String id, Listened listened) {
    _episodes[id] = listened;
    if (listened.isDone) _about.remove(id);
    if (_episodes.length > _maxEpisodes) {
      final List<String> oldest = _episodes.keys.toList()
        ..sort((a, b) => _episodes[a]!.at.compareTo(_episodes[b]!.at));
      oldest
          .take(_episodes.length - _maxEpisodes)
          .toList()
          .forEach(_episodes.remove);
      _about.removeWhere((id, _) => !_episodes.containsKey(id));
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
    await _file!.write(toJson());
  }

  /// The account is closed.
  Future<void> clear() async {
    _saving?.cancel();
    _saving = null;
    await ready;
    _episodes.clear();
    _about.clear();
    notifyListeners();
    await _file!.delete();
  }
}
