import 'dart:math';

import 'phone_library.dart';
import 'waiting.dart';

typedef _Json = Map<String, dynamic>;

/// The library of this phone and the one of the server, put together.
class MergedLibrary {
  const MergedLibrary({
    required this.here,
    required this.shared,
    required this.isNewHere,
    required this.isNewThere,
    required this.lostHere,
    required this.lostThere,
  });

  /// For this phone, in the shape of its file
  final Map<String, dynamic> here;

  /// For the server: without the files of the phone, that nobody else has
  final Map<String, dynamic> shared;
  final bool isNewHere;
  final bool isNewThere;

  /// How many items go away because the other side removed them, if that is a
  /// large part of the library: something may be wrong. Zero otherwise.
  final int lostHere;
  final int lostThere;
}

/// Puts two libraries together, from what both were the last time: [base].
/// What is missing on one side since then was removed there; without a base,
/// nobody can tell, and nothing is removed.
///
/// Takes a while: not for the UI thread.
MergedLibrary mergeLibraries({
  required Map<String, dynamic> here,
  required Map<String, dynamic>? there,
  required Map<String, dynamic>? base,
}) =>
    _Merge({...here}, there ?? const {}, base ?? const {}).run();

/// Same content, whatever the order of the keys.
bool isSameJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.entries.every((e) =>
            (e.value != null || b.containsKey(e.key)) &&
            isSameJson(e.value, b[e.key]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!isSameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

class _Merge {
  _Merge(this.here, this.there, this.base);

  final _Json here;
  final _Json there;
  final _Json base;

  static const String _own = 'ownPlaylists';
  static const List<String> _kinds = [
    'tracks', 'albums', 'artists', 'playlists', 'shows', //
  ];

  final _Count _lostHere = _Count();
  final _Count _lostThere = _Count();

  MergedLibrary run() {
    final _Json before = _clean(here);
    _unifyImports();
    final _Json merged = {
      for (final String kind in _kinds) kind: _mergeKind(kind),
      _own: _mergePlaylists(),
    };
    final _Json shared = _withoutFiles(merged);
    return MergedLibrary(
      here: merged,
      shared: shared,
      isNewHere: !isSameJson(merged, before),
      isNewThere: !isSameJson(shared, _clean(there)),
      lostHere: _lostHere.alarm,
      lostThere: _lostThere.alarm,
    );
  }

  static List<_Json> _list(Object? list) => [
        for (final Object? item in list as List? ?? const [])
          if (item is Map<String, dynamic>) item,
      ];

  static _Json _clean(_Json library) => {
        for (final String kind in [..._kinds, _own])
          kind: _list(library[kind]),
      };

  static bool _isFile(_Json item) => PhoneLibrary.owns('${item['id']}');

  static _Json _withoutFiles(_Json library) => {
        for (final String kind in _kinds)
          kind: [
            for (final _Json item in _list(library[kind]))
              if (!_isFile(item)) item,
          ],
        _own: [
          for (final _Json list in _list(library[_own]))
            {
              ...list,
              'tracks': [
                for (final _Json track in _list(list['tracks']))
                  if (!_isFile(track)) track,
              ],
            },
        ],
      };

  // ---- Items ----

  /// An item that was imported changes its id once it is found, on each phone in
  /// its turn: it goes on with all the names it had.
  final Map<String, _Names> _names = {};

  _Names _namesOf(String kind) => _names[kind] ??= _Names([
        for (final _Json library in [here, there, base]) ...[
          ..._list(library[kind]),
          if (kind == 'tracks')
            for (final _Json list in _list(library[_own]))
              ..._list(list['tracks']),
        ],
      ]);

  List<_Json> _mergeKind(String kind) => _mergeItems(
      kind, _list(here[kind]), _list(there[kind]), _list(base[kind]));

  List<_Json> _mergeItems(
      String kind, List<_Json> here, List<_Json> there, List<_Json> base) {
    final _Names names = _namesOf(kind);
    Map<String, _Json> index(List<_Json> items) {
      final Map<String, _Json> all = {};
      for (final _Json item in items) {
        all.putIfAbsent(names.of(item), () => item);
      }
      return all;
    }

    final Map<String, _Json> h = index(here), t = index(there), b = index(base);
    return [
      for (final String key in _order(h, t, b)) _pick(h[key], t[key], b[key]),
    ];
  }

  /// What stays, and in which order: the one that changed since the last time.
  /// What is new on one side stays next to what it follows there.
  Iterable<String> _order(Map<String, Object> here, Map<String, Object> there,
      Map<String, Object> base,
      {bool Function(String key)? isChanged}) {
    _lostHere.known += base.length;
    _lostThere.known += base.length;
    final Set<String> kept = {};
    for (final String key in {...here.keys, ...there.keys}) {
      final bool isHere = here.containsKey(key);
      if (isHere && there.containsKey(key) ||
          !base.containsKey(key) ||
          (isChanged?.call(key) ?? false)) {
        kept.add(key);
      } else {
        (isHere ? _lostHere : _lostThere).lost++;
      }
    }

    List<String> common(Map<String, Object> side) => [
          for (final String key in side.keys)
            if (here.containsKey(key) &&
                there.containsKey(key) &&
                base.containsKey(key))
              key,
        ];
    final bool isMovedHere =
        base.isNotEmpty && !isSameJson(common(here), common(base));
    final Map<String, Object> first = isMovedHere ? here : there;
    final Map<String, Object> second = isMovedHere ? there : here;

    final Map<String?, List<String>> after = {};
    String? last;
    for (final String key in second.keys) {
      if (first.containsKey(key)) {
        // One that goes away has nothing after it
        if (kept.contains(key)) last = key;
      } else if (kept.contains(key)) {
        (after[last] ??= []).add(key);
      }
    }
    return [
      ...?after[null],
      for (final String key in first.keys)
        if (kept.contains(key)) ...[key, ...?after[key]],
    ];
  }

  /// The side that changed since the last time. If both did, or if nobody knows,
  /// the one that was found, then the one of the server.
  static _Json _pick(_Json? here, _Json? there, _Json? base) {
    if (here == null || there == null) return (here ?? there)!;
    if (isSameJson(here, there)) return there;
    if (base != null && isSameJson(here, base)) return there;
    if (base != null && isSameJson(there, base)) return here;
    final bool isWaiting = Waiting.owns('${there['id']}');
    return isWaiting && !Waiting.owns('${here['id']}')
        ? _withNamesOf(here, there)
        : _withNamesOf(there, here);
  }

  /// To still recognize it when the same file is imported again.
  static _Json _withNamesOf(_Json kept, _Json other) {
    final Set<String> known = _Names.wantedNames(kept).toSet();
    final List<String> more = [
      for (final String name in _Names.wantedNames(other))
        if (!known.contains(name)) name,
    ];
    if (more.isEmpty) return kept;
    final Object? from = kept['from'];
    return {
      ...kept,
      'from': from ?? more.first,
      if (more.length > (from == null ? 1 : 0))
        'also': [...?kept['also'] as List?, ...more.skip(from == null ? 1 : 0)],
    };
  }

  // ---- Playlists of the user ----

  /// The same file was imported on two phones before they knew each other: the
  /// playlists of this one take the names that the server knows.
  void _unifyImports() {
    final Map<String, _Json> server = {
      for (final _Json list in _list(there[_own])) '${list['id']}': list,
    };
    final Set<String> mine = {
      for (final _Json library in [here, base])
        for (final _Json list in _list(library[_own])) '${list['id']}',
    };
    final Map<String, String> bySource = {
      for (final MapEntry(key: id, value: list) in server.entries)
        if (list['source'] != null && !mine.contains(id))
          '${list['source']}|${list['title']}': id,
    };
    final Set<String> known = {
      for (final _Json list in _list(base[_own])) '${list['id']}',
    };
    here[_own] = [
      for (final _Json list in _list(here[_own]))
        if (server.containsKey(list['id']) || known.contains(list['id']))
          list
        else if (bySource.remove('${list['source']}|${list['title']}')
            case final String id)
          {...list, 'id': id, 'created': server[id]!['created']}
        else
          list,
    ];
  }

  List<_Json> _mergePlaylists() {
    Map<String, _Json> index(_Json library) => {
          for (final _Json list in _list(library[_own])) '${list['id']}': list,
        };
    final Map<String, _Json> h = index(here), t = index(there), b = index(base);

    /// Removed on one side, but not the same any more on the other.
    bool isChanged(String id) {
      final _Json now = (h[id] ?? t[id])!, before = b[id]!;
      final _Names names = _namesOf('tracks');
      Set<String> keys(_Json list) => {
            for (final _Json track in _list(list['tracks']))
              if (!_isFile(track)) names.of(track),
          };
      final Set<String> a = keys(now), z = keys(before);
      return now['title'] != before['title'] ||
          a.length != z.length ||
          !a.containsAll(z);
    }

    return [
      for (final String id in _order(h, t, b, isChanged: isChanged))
        _mergePlaylist(h[id], t[id], b[id]),
    ];
  }

  _Json _mergePlaylist(_Json? here, _Json? there, _Json? base) {
    if (here == null || there == null) {
      // The same way through as the others: a track is only there once
      final _Json only = (here ?? there)!;
      final List<_Json> tracks = _list(only['tracks']);
      return {...only, 'tracks': _mergeItems('tracks', tracks, tracks, tracks)};
    }
    final bool isRenamed = base != null && here['title'] != base['title'];
    return {
      ...there,
      'title': isRenamed ? here['title'] : there['title'],
      'tracks': _mergeItems('tracks', _list(here['tracks']),
          _list(there['tracks']), _list(base?['tracks'])),
    };
  }
}

class _Count {
  int known = 0;
  int lost = 0;

  /// One fifth of a library, or all of a small one.
  int get alarm =>
      lost >= 30 && lost * 5 >= known || lost >= 5 && lost == known ? lost : 0;
}

/// Finds which items are the same one, by the names they had.
class _Names {
  _Names(Iterable<Map<String, dynamic>> items) {
    for (final Map<String, dynamic> item in items) {
      final String root = _root('${item['id']}');
      for (final String name in wantedNames(item)) {
        final String other = _root(name);
        if (other != root) _parents[other] = root;
      }
    }
  }

  final Map<String, String> _parents = {};

  String _root(String name) {
    String root = name;
    while (_parents[root] != null) {
      root = _parents[root]!;
    }
    while (_parents[name] != null) {
      final String next = _parents[name]!;
      _parents[name] = root;
      name = next;
      if (name == root) break;
    }
    return root;
  }

  String of(Map<String, dynamic> item) => _root('${item['id']}');

  /// The ids it had while it was looked for.
  static Iterable<String> wantedNames(Map<String, dynamic> item) => [
        if (Waiting.owns('${item['id']}')) '${item['id']}',
        if (item['from'] case final String from) from,
        for (final Object? also in item['also'] as List? ?? const []) '$also',
      ];
}

// ---- The rest ----

/// Where the episodes were left. The last time each one was listened to counts,
/// unless it was forgotten on one side since [base].
Map<String, dynamic> mergeEpisodes(Map<String, dynamic> here,
    Map<String, dynamic> there, Map<String, dynamic> base) {
  int at(Object? episode) =>
      episode is List && episode.length > 2 ? episode[2] as int : 0;
  final Map<String, dynamic> merged = {};
  for (final String id in {...there.keys, ...here.keys}) {
    final Object? h = here[id], t = there[id], b = base[id];
    if (h != null && t != null) {
      merged[id] = at(h) > at(t) ? h : t;
    } else if (b == null || at(h ?? t) > at(b)) {
      merged[id] = h ?? t;
    }
  }
  return merged;
}

/// The best ones.
Map<String, int> mergeScores(Map<String, int> here, Map<String, int> there) => {
      ...there,
      for (final MapEntry(key: list, value: score) in here.entries)
        list: max(score, there[list] ?? 0),
    };
