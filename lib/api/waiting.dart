import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../exports/foreign_library.dart';
import '../utils/track_match.dart';
import 'definitions.dart';
import 'http_client.dart';
import 'user_library.dart';

/// What comes from another service is in the library at once, before anybody
/// knows where it is on YouTube Music. Each item is looked for when it is needed:
/// it is on the screen, or it is about to play. A library of thousands of tracks
/// would take an hour otherwise, and look like an attack.
class Waiting extends ChangeNotifier {
  Waiting({
    required Future<Object?> Function(LibraryKind kind, MusicMatch wanted)
    search,
    this.onFound,
    this.onMissing,
    this.saved,
    this.known,
  }) : _search = search;

  final Future<Object?> Function(LibraryKind kind, MusicMatch wanted) _search;

  /// The library keeps what was found.
  final void Function(LibraryKind kind, MusicMatch wanted, Object item)?
  onFound;
  final void Function(LibraryKind kind, MusicMatch wanted)? onMissing;

  /// What the library knows about an item that waits
  final MusicMatch? Function(String id)? saved;

  /// What an item turned out to be another day
  final Object? Function(Object item)? known;

  // ---- Ids ----

  static const String prefix = 'find_';
  static const Map<LibraryKind, String> _marks = {
    LibraryKind.tracks: '',
    LibraryKind.albums: 'a_',
    LibraryKind.artists: 'r_',
    LibraryKind.shows: 's_',
    LibraryKind.playlists: 'p_',
  };

  /// Whether an item still has to be found.
  static bool owns(String? id) => id?.startsWith(prefix) ?? false;

  /// The same item always has the same one, wherever it comes from.
  static String idFor(LibraryKind kind, MusicMatch wanted) {
    if (kind == LibraryKind.tracks) return idOfTrack(wanted);
    return '$prefix${_marks[kind]}'
        '${_hash(trackKey(wanted.title, wanted.artists.firstOrNull))}';
  }

  static String idOfTrack(MusicMatch wanted) => wanted.id != null
      ? '${prefix}v_${wanted.id}'
      : '$prefix${_hash(trackKey(wanted.title, wanted.artists.firstOrNull))}';

  // ---- Clips ----

  static const String _clip = '${prefix}c_';

  /// A music video, which waits for the song it was made for. It is found in any
  /// case: without a song, it is the video itself.
  static Track clip(Track video) => _copy(video, '$_clip${video.id}');

  static bool isClip(String? id) => id?.startsWith(_clip) ?? false;

  /// The video behind a [clip].
  static Track videoOf(Track clip) => isClip(clip.id)
      ? _copy(clip, clip.id!.substring(_clip.length))
      : clip;

  static Track _copy(Track track, String id) => Track(
    id: id,
    title: track.title,
    album: track.album,
    artists: track.artists,
    duration: track.duration,
    image: track.image,
    explicit: track.explicit,
    diskNumber: track.diskNumber,
  );

  static String _hash(String key) =>
      md5.convert(utf8.encode(key)).toString().substring(0, 16);

  static LibraryKind kindOf(String id) {
    for (final MapEntry(key: kind, value: mark) in _marks.entries) {
      if (mark.isNotEmpty && id.startsWith('$prefix$mark')) return kind;
    }
    return LibraryKind.tracks;
  }

  // ---- What is known ----

  final Map<String, MusicMatch> _wanted = {};
  final Map<String, Object> _found = {};
  final Set<String> _missing = {};

  /// What an item turned out to be, or itself.
  T now<T extends Object>(T item) {
    final String? id = _idOf(item);
    if (!owns(id)) return item;
    final Object? found = _found[id] ?? known?.call(item);
    if (found is T) return _found[id!] = found;
    _wanted[id!] ??= saved?.call(id) ?? _describe(item);
    return item;
  }

  static String? _idOf(Object item) => switch (item) {
    Track(:final id) => id,
    Album(:final id) => id,
    Artist(:final id) => id,
    Show(:final id) => id,
    _ => null,
  };

  static MusicMatch _describe(Object item) {
    List<String> names(List<Artist>? artists) => [
      for (final Artist a in artists ?? const []) ?a.name,
    ];
    return switch (item) {
      // Only its address: YouTube knows the rest
      Track(id: final String id, :final title)
          when isClip(id) && (title ?? '').isEmpty =>
        _fromId(id)!,
      Track(:final id) when isClip(id) => MusicMatch(
        title: item.title!,
        item: videoOf(item),
      ),
      Track() => MusicMatch(
        title: item.title ?? '',
        artists: names(item.artists),
        album: item.album?.title,
        duration: item.duration == Duration.zero ? null : item.duration,
      ),
      Album() => MusicMatch(
        title: item.title ?? '',
        artists: names(item.artists),
      ),
      Artist() => MusicMatch(title: item.name ?? ''),
      Show() => MusicMatch(title: item.name ?? ''),
      _ => const MusicMatch(title: ''),
    };
  }

  Track? trackOf(String? id) => switch (_found[id]) {
    final Track track => track,
    _ => null,
  };

  String? idNow(String? id) {
    final Object? found = _found[id];
    return found == null ? id : _idOf(found);
  }

  bool isMissing(String? id) => _missing.contains(id);

  /// From the library, when it is read.
  void addMissing(Iterable<String> ids) => _missing.addAll(ids);

  // ---- The search ----

  /// At the same time, whatever asks for them
  static const int _atOnce = 2;

  final Map<String, Completer<Object?>> _running = {};

  /// About to be played: before the others
  final List<String> _urgent = [];
  final Map<String, Completer<Object?>> _asked = {};

  /// On the screen, and how many times
  final Map<String, int> _shown = {};

  /// After a failure, those on the screen wait a bit too
  DateTime? _pausedUntil;
  Timer? _resuming;

  /// Finds an item now. Null if it is not on YouTube Music. Throws when the
  /// search itself fails: it can work later.
  Future<Object?> find(String id) {
    if (_found[id] case final Object found) return Future.value(found);
    if (_missing.contains(id)) return Future.value();
    if (_running[id] case final Completer<Object?> running) {
      return running.future;
    }
    final Completer<Object?> asked = _asked[id] ??= Completer<Object?>();
    if (!_urgent.contains(id)) _urgent.add(id);
    _next();
    return asked.future;
  }

  Future<Track?> findTrack(Track track) async {
    if (!owns(track.id)) return track;
    now(track);
    return await find(track.id!) as Track?;
  }

  /// Tells that an item is on the screen: it will be looked for, unless it
  /// leaves before its turn.
  void show(Object item) {
    final String? id = _idOf(item);
    if (!owns(id)) return;
    now(item);
    _shown[id!] = (_shown[id] ?? 0) + 1;
    _next();
  }

  void hide(Object item) {
    final String? id = _idOf(item);
    final int? count = _shown[id];
    if (count == null) return;
    count > 1 ? _shown[id!] = count - 1 : _shown.remove(id);
  }

  void _next() {
    while (_running.length < _atOnce) {
      final String? id = _urgent.firstOrNull ?? _nextShown();
      if (id == null) return;
      _urgent.remove(id);
      final Completer<Object?> answer = _running[id] =
          _asked.remove(id) ?? Completer<Object?>();
      // Those on the screen have nobody waiting for their answer
      answer.future.ignore();
      unawaited(_run(id, answer));
    }
  }

  String? _nextShown() {
    if (_pausedUntil?.isAfter(DateTime.now()) ?? false) return null;
    return _shown.keys
        .where(
          (id) =>
              !_running.containsKey(id) &&
              !_found.containsKey(id) &&
              !_missing.contains(id),
        )
        .firstOrNull;
  }

  static const Duration _rest = Duration(seconds: 20);

  Future<void> _run(String id, Completer<Object?> answer) async {
    Object? found;
    Object? error;
    final MusicMatch? wanted = _wanted[id] ?? saved?.call(id) ?? _fromId(id);
    if (wanted == null) {
      error = StateError('Nobody knows what $id is');
    } else {
      _wanted[id] = wanted;
      try {
        found = await _search(kindOf(id), wanted);
      } catch (e) {
        error = e;
        Logger.root.info('${wanted.title} not looked for: $e');
      }
    }
    _running.remove(id);
    if (error != null) {
      _pausedUntil = DateTime.now().add(_rest);
      _resuming?.cancel();
      _resuming = Timer(_rest, _next);
      answer.completeError(error);
    } else {
      if (found == null) {
        _missing.add(id);
        onMissing?.call(kindOf(id), wanted!);
      } else {
        _found[id] = found;
        onFound?.call(kindOf(id), wanted!, found);
      }
      notifyListeners();
      answer.complete(found);
    }
    _next();
  }

  /// The address of a video says enough.
  static MusicMatch? _fromId(String id) {
    for (final String start in const ['${prefix}v_', _clip]) {
      if (id.startsWith(start)) {
        return MusicMatch(id: id.substring(start.length), title: '');
      }
    }
    return null;
  }

  /// Finds many, one after the other: to download them. Stops at the first
  /// failure of the network.
  Future<List<Track>> findAll(
    List<Track> tracks, {
    void Function(int done)? onProgress,
    bool Function()? isStopped,
  }) async {
    final List<Track> found = [];
    for (int i = 0; i < tracks.length; i += _atOnce) {
      if (isStopped?.call() ?? false) break;
      final List<Track?> part = await Future.wait([
        for (final Track track in tracks.skip(i).take(_atOnce))
          findTrack(track).then<Track?>(
            (t) => t,
            onError: (Object e) {
              if (isNetworkFailure(e)) throw e;
              return null;
            },
          ),
      ]);
      found.addAll(part.nonNulls);
      onProgress?.call(i + part.length);
    }
    return found;
  }

  /// The user knows better, or wants another version.
  void choose(String id, Track track) {
    final MusicMatch? wanted = _wanted[id] ?? saved?.call(id);
    _missing.remove(id);
    _found[id] = track;
    if (wanted != null) onFound?.call(LibraryKind.tracks, wanted, track);
    notifyListeners();
  }

  /// Looks again for what was not there.
  void retry(Iterable<String> ids) {
    _missing.removeAll(ids.toList());
    notifyListeners();
    _next();
  }
}
