import 'dart:async';

import 'package:logging/logging.dart';

import 'definitions.dart';

/// What the mixes are made of, kept from one time to the next. A mix starts at
/// once with what is there, and what it will be made of next time is looked for
/// meanwhile: it takes up to five requests, that nobody has to wait for.
class ReadyMixes {
  ReadyMixes({
    required Future<Object?> Function(String key) read,
    required Future<void> Function(String key, Object? json) write,
    this.now = DateTime.now,
  }) : _read = read,
       _write = write;

  final Future<Object?> Function(String key) _read;
  final Future<void> Function(String key, Object? json) _write;
  final DateTime Function() now;

  /// It is looked for again after that, but still good to start with
  static const Duration fresh = Duration(hours: 1);
  static const Duration usable = Duration(days: 3);

  final Map<String, (List<Track> tracks, DateTime since)> _known = {};
  final Map<String, Future<List<Track>>> _asked = {};

  static String _file(String key) => 'mix_$key';

  Future<Duration?> _ageOf(String key) async {
    if (!_known.containsKey(key)) {
      try {
        final Object? saved = await _read(_file(key));
        if (saved case {'since': final int since, 'tracks': final List list}) {
          _known[key] ??= (
            [
              for (final Object? track in list)
                if (track is Map<String, dynamic>) Track.fromJson(track),
            ],
            DateTime.fromMillisecondsSinceEpoch(since),
          );
        }
      } catch (e) {
        Logger.root.info('Mix $key not read: $e');
      }
    }
    final DateTime? since = _known[key]?.$2;
    return since == null ? null : now().difference(since).abs();
  }

  Future<List<Track>> _ask(String key, Future<List<Track>> Function() ask) =>
      _asked[key] ??= () async {
        try {
          final List<Track> tracks = await ask();
          if (tracks.isEmpty) return _known[key]?.$1 ?? tracks;
          final DateTime since = now();
          _known[key] = (tracks, since);
          unawaited(
            _write(_file(key), {
              'since': since.millisecondsSinceEpoch,
              'tracks': [for (final Track track in tracks) track.toJson()],
            }).catchError(
              (Object e) => Logger.root.info('Mix $key not kept: $e'),
            ),
          );
          return tracks;
        } finally {
          _asked.remove(key)?.ignore();
        }
      }();

  /// The tracks of a mix. Only the first time has to wait. Not [isRefreshed] when
  /// the next time does not matter yet.
  Future<List<Track>> of(
    String key,
    Future<List<Track>> Function() ask, {
    bool isRefreshed = true,
  }) async {
    final Duration? age = await _ageOf(key);
    if (age == null || age > usable) return _ask(key, ask);
    final List<Track> tracks = _known[key]!.$1;
    if (isRefreshed && age > fresh) _ask(key, ask).ignore();
    return tracks;
  }

  /// Looks for a mix that is likely to be asked for. Not [isRefreshed]: only if
  /// nothing can start it.
  Future<void> prepare(
    String key,
    Future<List<Track>> Function() ask, {
    bool isRefreshed = true,
  }) async {
    final Duration? age = await _ageOf(key);
    if (age == null || age > (isRefreshed ? fresh : usable)) {
      await _ask(key, ask);
    }
  }

  /// Others than those that were given: the mix goes on.
  Future<List<Track>> more(String key, Future<List<Track>> Function() ask) =>
      _ask(key, ask);
}
