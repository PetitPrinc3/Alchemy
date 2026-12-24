import 'dart:async';

import 'package:logging/logging.dart';

import '../utils/json_file.dart';

/// What was listened to, on its way to Last.fm: kept across restarts, sent in
/// order when there is a network.
class Scrobbles {
  Scrobbles(this._file, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final JsonFile _file;
  final DateTime Function() _now;
  final List<Map<String, dynamic>> _waiting = [];
  Future<void>? _sending;

  static const int _most = 1000;

  /// Last.fm ignores what is older than that.
  static const Duration _oldest = Duration(days: 14);

  /// Sends one. Set once signed in there. Throws if it could not.
  Future<void> Function(Map<String, dynamic> track, DateTime date)? send;

  int get length => _waiting.length;

  Future<void> load() async {
    final Object? saved = await _file.read();
    if (saved is! List) return;
    _waiting.addAll([
      for (final Object? item in saved)
        if (item is Map && item['date'] is int) Map<String, dynamic>.from(item),
    ]);
  }

  Future<void> add(Map<String, dynamic> track) {
    _waiting.add({...track, 'date': _now().millisecondsSinceEpoch});
    if (_waiting.length > _most) _waiting.removeAt(0);
    return _save();
  }

  /// Sends everything, one after the other. Safe to call at any time.
  Future<void> flush() =>
      _sending ??= _run().whenComplete(() => _sending = null);

  Future<void> _run() async {
    while (_waiting.isNotEmpty) {
      final Map<String, dynamic> first = _waiting.first;
      final DateTime date =
          DateTime.fromMillisecondsSinceEpoch(first['date'] as int);
      if (_now().difference(date) < _oldest) {
        final Future<void> Function(Map<String, dynamic>, DateTime)? send =
            this.send;
        if (send == null) return;
        try {
          await send(first, date);
        } catch (e) {
          Logger.root.info('Not scrobbled yet: $e');
          return;
        }
      }
      _waiting.remove(first);
      await _save();
    }
  }

  Future<void> _save() => _file.write(_waiting);
}
