import 'dart:async';

import 'package:logging/logging.dart';

import '../utils/json_file.dart';

/// What can be done offline, then sent to the account later.
enum PendingKind {
  favoriteTrack,
  favoriteAlbum,
  favoriteArtist,
  favoritePlaylist,
  favoriteShow,
  playlistTrack,
  createPlaylist,
  listen,
  scrobble,
}

class PendingAction {
  PendingAction(
    this.kind,
    this.target, {
    this.add = true,
    this.playlist,
    this.data = const {},
    DateTime? date,
    this.refusals = 0,
  }) : date = date ?? DateTime.now();

  factory PendingAction.fromJson(Map<String, dynamic> json) => PendingAction(
        PendingKind.values.byName(json['kind'] as String),
        json['target'] as String,
        add: json['add'] as bool? ?? true,
        playlist: json['playlist'] as String?,
        data: Map<String, dynamic>.from(json['data'] as Map? ?? const {}),
        date: DateTime.fromMillisecondsSinceEpoch(json['date'] as int),
        refusals: json['refusals'] as int? ?? 0,
      );

  final PendingKind kind;

  /// Id of the track, album... or local id of a playlist to create
  final String target;

  /// Added, or removed
  final bool add;

  /// Playlist that a track is added to
  String? playlist;
  final Map<String, dynamic> data;
  final DateTime date;

  /// Times the server refused it
  int refusals;

  /// Listens are all kept. For the rest, only the latest wish counts.
  bool get _isUnique =>
      kind != PendingKind.listen && kind != PendingKind.scrobble;

  bool _replaces(PendingAction other) =>
      _isUnique &&
      kind == other.kind &&
      target == other.target &&
      playlist == other.playlist;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'target': target,
        'add': add,
        if (playlist != null) 'playlist': playlist,
        if (data.isNotEmpty) 'data': data,
        'date': date.millisecondsSinceEpoch,
        'refusals': refusals,
      };
}

/// Result of sending an action.
enum PendingResult {
  done,

  /// The server said no: tried a few times, then dropped
  refused,

  /// No network: kept, and nothing else is tried for now
  failed,
}

/// Actions made offline, kept across restarts and sent in order.
class PendingActions {
  PendingActions(this._file, this._send);

  final JsonFile _file;
  final Future<PendingResult> Function(PendingAction action) _send;
  final List<PendingAction> _actions = [];
  PendingAction? _sending;
  Future<void>? _flush;

  static const int _maxRefusals = 3;
  static const int _maxListens = 1000;

  int get length => _actions.length;

  /// Those the user would recognize: likes and playlists, not listens
  int get visibleLength => _actions.where((a) => a._isUnique).length;
  Iterable<PendingAction> get all => List.unmodifiable(_actions);

  Future<void> load() async {
    final Object? saved = await _file.read();
    if (saved is! List) return;
    for (final Object? json in saved) {
      try {
        _actions.add(PendingAction.fromJson(Map<String, dynamic>.from(json as Map)));
      } catch (e) {
        Logger.root.warning('Ignored a pending action: $e');
      }
    }
  }

  Future<void> add(PendingAction action) {
    final int previous = _actions.lastIndexWhere(action._replaces);
    // Too late to cancel the one being sent: this one goes after it
    if (previous >= 0 && _actions[previous] != _sending) {
      final PendingAction old = _actions.removeAt(previous);
      // Liked then unliked before anything was sent: nothing to do
      if (old.add != action.add) return save();
    }
    _actions.add(action);
    _trimListens();
    return save();
  }

  void _trimListens() {
    int extra = _actions.where((a) => !a._isUnique).length - _maxListens;
    _actions.removeWhere((a) => !a._isUnique && extra-- > 0);
  }

  PendingAction? find(PendingKind kind, String target) => _actions
      .where((a) => a.kind == kind && a.target == target)
      .firstOrNull;

  /// What the user wants for this item, if it was not sent yet.
  bool? wish(PendingKind kind, String target) => find(kind, target)?.add;

  Future<void> removeWhere(bool Function(PendingAction) test) {
    _actions.removeWhere(test);
    return save();
  }

  /// Sends everything, one after the other. Safe to call at any time.
  Future<void> flush() =>
      _flush ??= _run().whenComplete(() => _flush = null);

  Future<void> _run() async {
    // Others may be added, or canceled, while one is being sent
    final Set<PendingAction> tried = {};
    while (true) {
      final PendingAction? action =
          _actions.where((a) => !tried.contains(a)).firstOrNull;
      if (action == null) return;
      tried.add(action);
      PendingResult result;
      _sending = action;
      try {
        result = await _send(action);
      } catch (e) {
        Logger.root.info('Could not send ${action.kind.name}: $e');
        result = PendingResult.failed;
      } finally {
        _sending = null;
      }
      switch (result) {
        case PendingResult.done:
          _actions.remove(action);
        case PendingResult.refused:
          if (++action.refusals >= _maxRefusals) _actions.remove(action);
        case PendingResult.failed:
          await save();
          return;
      }
      await save();
    }
  }

  /// To call after changing the data of an action.
  Future<void> save() =>
      _file.write([for (final PendingAction a in _actions) a.toJson()]);
}
