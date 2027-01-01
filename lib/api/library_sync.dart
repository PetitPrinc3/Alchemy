import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../utils/json_file.dart';
import 'episode_progress.dart';
import 'library_merge.dart';
import 'listening.dart';
import 'phone_library.dart';
import 'user_library.dart';
import 'web_dav.dart';

/// Many items went away since the last time, on this phone or elsewhere. It may
/// be a mistake: the user says.
typedef ManyRemovals = ({int count, bool isHere});

/// The same library on all the devices of the user, through a server of theirs.
///
/// There is one file for all of them. Each device keeps what it was the last
/// time, to know what was added and removed since, here and there. A device can
/// stay away for months: nothing has to be remembered for it.
class LibrarySync extends ChangeNotifier {
  LibrarySync({
    required this.library,
    required this.listening,
    required this.episodes,
    required this.scores,
    required this.saveScores,
    required http.Client client,
    required Future<String> Function() device,
    DateTime Function()? now,
  })  : _client = client,
        _device = device,
        _now = now ?? DateTime.now;

  final UserLibrary library;
  final Listening listening;
  final EpisodeProgress episodes;

  /// Of the blind tests
  final Map<String, int> Function() scores;
  final Future<void> Function(Map<String, int> scores) saveScores;
  final http.Client _client;
  final Future<String> Function() _device;
  final DateTime Function() _now;

  /// What this version writes. A file made by a later one is left alone.
  static const int _version = 1;
  static const String _libraryName = 'alchemy-library.json.gz';
  static const String _listeningName = 'alchemy-listening.json.gz';

  JsonFile? _file;
  JsonFile? _baseFile;
  WebDav? _server;

  /// This one among the devices
  String _id = _random();

  /// What was read or written the last time
  _Seen _library = _Seen();
  _Seen _listening = _Seen();
  int _erasures = 0;
  bool _mustErase = false;

  DateTime? last;
  ServerProblem? problem;
  ManyRemovals? removals;

  /// Written by a later version of the app
  bool isTooOld = false;

  bool get isOn => _server != null;

  /// It will not go on by itself.
  bool get needsUser =>
      removals != null || isTooOld || problem == ServerProblem.refused;
  bool get isBusy => _running != null;
  String get host => _server?.folder.host ?? '';
  String get user => _server?.user ?? '';

  static String _random() =>
      Random().nextInt(0x7fffffff).toRadixString(36).padLeft(6, '0');

  // ---- Life ----

  Future<void> open(JsonFile file, JsonFile base) async {
    _file = file;
    _baseFile = base;
    library.addListener(_onChange);
    if (await file.read() case final Map<String, dynamic> saved) {
      _id = saved['device'] as String? ?? _id;
      last = DateTime.tryParse('${saved['last']}');
      problem = ServerProblem.values.asNameMap()[saved['problem']];
      _library = _Seen.of(saved['library']);
      _listening = _Seen.of(saved['listening']);
      _erasures = saved['erasures'] as int? ?? 0;
      _mustErase = saved['mustErase'] == true;
      if (saved['folder'] case final String folder) {
        _server = WebDav(
          folder: Uri.parse(folder),
          user: saved['user'] as String? ?? '',
          password: saved['password'] as String? ?? '',
          client: _client,
        );
      }
      notifyListeners();
    }
  }

  Future<void> _save() async {
    notifyListeners();
    await _file?.write({
      'folder': _server?.folder.toString(),
      'user': _server?.user,
      'password': _server?.password,
      'device': _id,
      'last': last?.toIso8601String(),
      'problem': problem?.name,
      'library': _library,
      'listening': _listening,
      'erasures': _erasures,
      'mustErase': _mustErase,
    });
  }

  /// Throws a [ServerException] if it cannot be used.
  Future<void> connect(String address, String user, String password) async {
    _server = await WebDav.find(address, user.trim(), password, client: _client);
    _forgetBase();
    await _baseFile?.delete();
    await _save();
  }

  /// What is on the phone and on the server stays there.
  Future<void> disconnect() async {
    _pending?.cancel();
    _pending = null;
    _server = null;
    _forgetBase();
    await _baseFile?.delete();
    await _save();
  }

  void _forgetBase() {
    _library = _Seen();
    _listening = _Seen();
    _erasures = 0;
    _mustErase = false;
    last = null;
    problem = null;
    removals = null;
    isTooOld = false;
  }

  /// The history was erased here: it has to be everywhere.
  Future<void> eraseHistory() async {
    if (!isOn) return;
    _mustErase = true;
    await _save();
    syncSoon();
  }

  // ---- When ----

  Timer? _pending;
  bool _isApplying = false;
  DateTime? _tried;

  void _onChange() {
    if (!_isApplying) syncSoon();
  }

  /// Changes come in bursts.
  void syncSoon() {
    if (!isOn || removals != null) return;
    _pending?.cancel();
    _pending = Timer(const Duration(seconds: 20), sync);
  }

  /// The app leaves the screen: Android can stop it from now on.
  Future<void> onHidden() async {
    if (_pending != null) await sync();
  }

  /// To call when the app opens, or comes back.
  Future<void> syncIfDue() async {
    final DateTime? tried = _tried;
    if (!isOn ||
        removals != null ||
        tried != null && _now().difference(tried).abs().inMinutes < 5) {
      return;
    }
    await sync();
  }

  Future<bool>? _running;

  /// False if it could not, see [problem]. [isAsked] by the user: everything.
  Future<bool> sync({bool isAsked = false}) {
    if (!isOn) return Future.value(false);
    final Future<bool> running =
        _running ??= _sync(isAsked: isAsked).whenComplete(() {
      _running = null;
      notifyListeners();
    });
    notifyListeners();
    return running;
  }

  /// The user was asked about [removals]: they are wanted, or all that is
  /// missing comes back.
  Future<bool> settle({required bool isWanted}) async {
    if (removals == null) return false;
    removals = null;
    if (!isWanted) {
      // Nobody knows any more what was there: nothing is removed
      _library = _Seen();
      await _baseFile?.delete();
    }
    _acceptsRemovals = isWanted;
    return sync();
  }

  bool _acceptsRemovals = false;

  Future<bool> _sync({required bool isAsked}) async {
    _pending?.cancel();
    _pending = null;
    _tried = _now();
    isTooOld = false;
    final WebDav server = _server!;
    try {
      final bool isDone = await _retry(() => _syncLibrary(server));
      if (isDone && _server == server) {
        final DateTime? before = _listening.at;
        // Years of music weigh more, and change with each track
        if (isAsked ||
            _mustErase ||
            before == null ||
            _now().difference(before).abs().inHours >= 6) {
          await _retry(() => _syncListening(server));
        }
      }
      if (_server != server) return false;
      problem = null;
      if (isDone) last = _now();
    } on _TooOldException {
      isTooOld = true;
      problem = null;
    } catch (e, st) {
      if (_server != server) return false;
      problem = e is ServerException ? e.problem : ServerProblem.other;
      problem == ServerProblem.unreachable
          ? Logger.root.info('Library not synced: $e')
          : Logger.root.warning('Library not synced', e, st);
    } finally {
      _acceptsRemovals = false;
    }
    await _save();
    return problem == null && removals == null && !isTooOld;
  }

  /// Two devices can write at the same time: the second one starts again.
  Future<bool> _retry(Future<bool> Function() step) async {
    for (int i = 0;; i++) {
      try {
        return await step();
      } on ConflictException {
        if (i == 4) throw const ServerException(ServerProblem.other, 'busy');
        await Future<void>.delayed(
            Duration(milliseconds: 200 * i + Random().nextInt(300)));
      }
    }
  }

  // ---- The library ----

  Future<bool> _syncLibrary(WebDav server) async {
    final JsonFile? baseFile = _baseFile;
    if (baseFile == null) return false;
    ServerFile? file = await server.read(_libraryName, tag: _library.tag);
    late _Turn turn;
    for (int i = 0;; i++) {
      final int changes = library.changes;
      final String here = jsonEncode(library.toJson());
      // Thousands of tracks: away from the UI thread
      turn = await _mergeFiles(here, file, baseFile.path, _library);
      if (_server != server) return false;
      if (turn.isTooOld) throw const _TooOldException();
      if (turn.isBaseLost) {
        file = await server.read(_libraryName);
        continue;
      }
      // The user did something meanwhile
      if (changes == library.changes) break;
      if (i > 20) return false;
    }
    final MergedLibrary merged = turn.library!;

    if (!_acceptsRemovals) {
      final int here = merged.lostHere, elsewhere = merged.lostThere;
      if (here > 0 || elsewhere > 0) {
        removals = (count: max(here, elsewhere), isHere: elsewhere >= here);
        return false;
      }
    }

    // Nothing is waited for from here on: what plays writes where it is
    final Map<String, dynamic> mine =
        jsonDecode(jsonEncode(episodes.toJson())) as Map<String, dynamic>;
    final Map<String, dynamic> theirs = _map(turn.there?['episodes']);
    final Map<String, dynamic> episodesNow =
        mergeEpisodes(mine, theirs, _map(turn.base?['episodes']));
    final Map<String, int> best = {
      for (final MapEntry(:key, :value) in _map(turn.there?['scores']).entries)
        if (value is int) key: value,
    };
    final Map<String, int> scoresNow = mergeScores(scores(), best);

    final List<Future<void>> writes = [];
    _isApplying = true;
    if (merged.isNewHere) writes.add(library.replaceAll(merged.here));
    if (!isSameJson(episodesNow, mine)) {
      writes.add(episodes.replaceAll(episodesNow));
    }
    if (!isSameJson(scoresNow, scores())) writes.add(saveScores(scoresNow));
    _isApplying = false;
    await writes.wait;

    final Map<String, dynamic>? there = turn.there;
    final bool isNewThere = there == null ||
        merged.isNewThere ||
        !isSameJson(episodesNow, theirs) ||
        !isSameJson(scoresNow, best);
    final Map<String, dynamic> document = {
      ...isNewThere ? await _stamp(there, _library) : there,
      'episodes': episodesNow,
      'scores': scoresNow,
    };
    // The library was already written by the other thread
    final String text = '${jsonEncode(document).replaceFirst(RegExp(r'}$'), '')}'
        ',"library":${turn.sharedText}}';
    final String? tag = isNewThere
        ? await _write(server, _libraryName, text,
            over: file, known: there?['write'])
        : file!.tag;
    if (_server != server) return false;
    await baseFile.writeText(text);
    _library = _Seen.from(document, tag, _now());
    return true;
  }

  static Map<String, dynamic> _map(Object? json) =>
      json is Map<String, dynamic> ? json : const {};

  static Future<_Turn> _mergeFiles(
          String here, ServerFile? file, String basePath, _Seen seen) =>
      Isolate.run(() async {
        final Object? saved =
            seen.isKnown ? await JsonFile(basePath).read() : null;
        final Map<String, dynamic>? base =
            saved is Map<String, dynamic> && saved['write'] == seen.write
                ? saved
                : null;
        final bool isUnchanged = _isUnchanged(file, seen);
        if (isUnchanged && base == null) return const _Turn(isBaseLost: true);
        final Map<String, dynamic>? there = file == null
            ? null
            : isUnchanged
                ? base
                : _decode(file.bytes);
        if (_isFromLater(there)) return const _Turn(isTooOld: true);
        // An older file was put back, or two devices wrote at the same time:
        // what is missing was not removed
        final bool isNext =
            base != null && there != null && seen.leadsTo(there);
        final MergedLibrary merged = mergeLibraries(
          here: jsonDecode(here) as Map<String, dynamic>,
          there: there == null ? null : _map(there['library']),
          base: isNext ? _map(base['library']) : null,
        );
        Map<String, dynamic>? head(Map<String, dynamic>? document) =>
            document == null ? null : ({...document}..remove('library'));
        return _Turn(
          library: merged,
          sharedText: jsonEncode(merged.shared),
          there: head(there),
          base: isNext ? head(base) : null,
        );
      });

  // ---- What was listened to ----

  /// Each device counts on its own, and only up: nothing to know from the last
  /// time, except whether it was all erased.
  Future<bool> _syncListening(WebDav server) async {
    await listening.ready;
    final ServerFile? file =
        await server.read(_listeningName, tag: _listening.tag);
    final bool isUnchanged = _isUnchanged(file, _listening);
    final Map<String, dynamic>? known = file == null || isUnchanged
        ? null
        : await _unpack(file.bytes);
    if (_isFromLater(known)) throw const _TooOldException();
    Map<String, dynamic>? there = known;
    int erasures = there?['erasures'] as int? ?? _erasures;
    if (_mustErase) {
      erasures++;
      there = null;
    } else if (erasures > _erasures && _listening.isKnown) {
      await listening.clear();
    }
    if (there?['listening'] case final Map<String, dynamic> counts
        when !isUnchanged) {
      await listening.merge(counts);
    }
    if (_server != server) return false;

    final _Counts now =
        await _count(listening.toJson(), there?['listening']);
    final bool isNewThere = _mustErase ||
        (isUnchanged ? now.hash != _listening.hash : !now.isSame);
    final Map<String, dynamic> document = {
      ...isNewThere
          ? await _stamp(known, _listening)
          : there ?? _listening.head,
      'erasures': erasures,
      'listening': now.counts,
    };
    final String? tag = isNewThere
        ? await _write(server, _listeningName, jsonEncode(document),
            over: file, known: (known ?? _listening.head)['write'])
        : file!.tag;
    if (_server != server) return false;
    _erasures = erasures;
    _mustErase = false;
    _listening = _Seen.from(document, tag, _now(), hash: now.hash);
    return true;
  }

  /// Years of music: away from the UI thread.
  static Future<_Counts> _count(Map<String, dynamic> here, Object? there) =>
      Isolate.run(() => _countNow(here, there));

  static _Counts _countNow(Map<String, dynamic> here, Object? there) {
    final Object? known = there is Map ? there['tracks'] : null;
    int hash = 0;
    void add(String text) {
      // The one of Dart changes each time the app starts, and the order is not
      // always the same
      int one = 0x811c9dc5;
      for (int i = 0; i < text.length; i++) {
        one = ((one ^ text.codeUnitAt(i)) * 0x01000193) & 0xffffffff;
      }
      hash = (hash + one) & 0xffffffff;
    }

    void addAll(String name, Object? counts) {
      if (counts is! Map) return;
      for (final MapEntry(key: source, value: times) in counts.entries) {
        for (final MapEntry(key: time, value: heard) in (times as Map).entries) {
          add('$name|$source|$time|$heard');
        }
      }
    }

    final Map<String, dynamic> tracks = {};
    for (final MapEntry(:key, :value) in (here['tracks'] as Map).entries) {
      final Map<String, dynamic> track = Map.of(value as Map<String, dynamic>);
      add('$key|${track['l']}');
      addAll('$key', track['s']);
      // The id of a file only means something on its phone
      if (PhoneLibrary.owns(track['i'] as String?)) {
        track
          ..remove('i')
          ..remove('c');
      }
      // Two devices can know it under two names: the first one stays, or they
      // would write one over the other for ever
      if (known is Map && known[key] is Map) {
        final Map<dynamic, dynamic> other = known[key] as Map;
        for (final String about in const ['t', 'a', 'b', 'r', 'i', 'c']) {
          if (other[about] != null) track[about] = other[about];
        }
      }
      tracks['$key'] = track;
    }
    addAll('', here['months']);
    final Map<String, dynamic> counts = {...here, 'tracks': tracks};
    return (counts: counts, hash: hash, isSame: isSameJson(counts, there));
  }

  // ---- Files of the server ----

  static bool _isUnchanged(ServerFile? file, _Seen seen) =>
      file != null &&
      file.bytes.isEmpty &&
      file.tag != null &&
      file.tag == seen.tag;

  static bool _isFromLater(Map<String, dynamic>? document) =>
      document?['version'] is int && document!['version'] as int > _version;

  static Future<Map<String, dynamic>> _unpack(List<int> bytes) =>
      Isolate.run(() => _decode(bytes));

  /// Empty if it is damaged: every device has its own, and writes it again.
  static Map<String, dynamic> _decode(List<int> bytes) {
    try {
      // Some servers uncompress it on their own
      final bool isPacked =
          bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
      return _map(
          jsonDecode(utf8.decode(isPacked ? gzip.decode(bytes) : bytes)));
    } on FormatException {
      return const {};
    }
  }

  /// What the server would not let go, though nobody else had written it: some
  /// change their tags for no reason.
  Object? _refused;

  /// [over] is the file that was read, written under the name [known].
  Future<String?> _write(WebDav server, String name, String text,
      {required ServerFile? over, required Object? known}) async {
    final List<int> bytes = await _pack(text);
    try {
      return await server.write(name, bytes,
          over: known != null && known == _refused ? null : over?.tag,
          isNew: over == null);
    } on ConflictException {
      _refused = known;
      rethrow;
    }
  }

  static Future<List<int>> _pack(String text) =>
      Isolate.run(() => gzip.encode(utf8.encode(text)));

  /// Who wrote it, and what it comes from.
  Future<Map<String, dynamic>> _stamp(
      Map<String, dynamic>? there, _Seen seen) async {
    final Map<String, int> clock = _clockOf(there);
    seen.clock.forEach((device, count) =>
        clock[device] = max(count, clock[device] ?? 0));
    clock[_id] = (clock[_id] ?? 0) + 1;
    return {
      'kind': 'alchemy sync',
      'version': _version,
      'write': _random(),
      'clock': clock,
      'by': await _device(),
      'date': _now().toIso8601String(),
    };
  }
}

Map<String, int> _clockOf(Object? document) => {
      if (document is Map && document['clock'] is Map)
        for (final MapEntry(:key, :value) in (document['clock'] as Map).entries)
          if (value is int) '$key': value,
    };

/// The library of this phone and the files, put together.
class _Turn {
  const _Turn({
    this.library,
    this.sharedText = '',
    this.there,
    this.base,
    this.isBaseLost = false,
    this.isTooOld = false,
  });

  final MergedLibrary? library;

  /// For the server
  final String sharedText;

  /// The rest of the files. No base if it does not lead there.
  final Map<String, dynamic>? there;
  final Map<String, dynamic>? base;
  final bool isBaseLost;
  final bool isTooOld;
}

/// What was listened to, for the server.
typedef _Counts = ({Map<String, dynamic> counts, int hash, bool isSame});

class _TooOldException implements Exception {
  const _TooOldException();
}

/// Which file this device knows.
class _Seen {
  _Seen({
    this.write,
    this.clock = const {},
    this.tag,
    this.at,
    this.hash,
  });

  factory _Seen.of(Object? json) => json is! Map
      ? _Seen()
      : _Seen(
          write: json['write'] as String?,
          clock: _clockOf(json),
          tag: json['tag'] as String?,
          at: DateTime.tryParse('${json['at']}'),
          hash: json['hash'] as int?,
        );

  factory _Seen.from(Map<String, dynamic> document, String? tag, DateTime at,
          {int? hash}) =>
      _Seen(
        write: document['write'] as String?,
        clock: _clockOf(document),
        tag: tag,
        at: at,
        hash: hash,
      );

  /// Name of what was written, another one each time
  final String? write;

  /// How many times each device wrote it
  final Map<String, int> clock;
  final String? tag;
  final DateTime? at;
  final int? hash;

  bool get isKnown => write != null;
  Map<String, dynamic> get head => {'write': write, 'clock': clock};

  /// Whether [document] was made from this one, or is this one.
  bool leadsTo(Map<String, dynamic> document) {
    if (document['write'] == write) return true;
    final Map<String, int> there = _clockOf(document);
    return clock.entries.every((e) => (there[e.key] ?? 0) >= e.value) &&
        there.entries.any((e) => e.value > (clock[e.key] ?? 0));
  }

  Map<String, dynamic> toJson() => {
        'write': write,
        'clock': clock,
        'tag': tag,
        'at': at?.toIso8601String(),
        'hash': hash,
      };
}
