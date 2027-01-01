import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:alchemy_surfaces/copy_folder.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../service/equalizer.dart';
import '../settings.dart';
import 'auto_copy.dart';
import 'cache.dart';
import 'definitions.dart';
import 'download.dart';
import 'episode_progress.dart';
import 'library_csv.dart';
import 'listening.dart';
import 'offline_library.dart';
import 'user_library.dart';

/// The same file, made from time to time in a folder of the user.
final AutoCopy autoCopy = AutoCopy(
  folder: CopyFolder(),
  collect: Backup.collect,
  isWorthIt: () => !userLibrary.isEmpty || !listening.isEmpty,
  temporary: getTemporaryDirectory,
);

/// Everything that makes the app the one of its user, in one file: to change
/// phone, or to keep somewhere. It is nowhere else, and an uninstalled app takes
/// it all with it.
class Backup {
  const Backup._(this._json);

  final Map<String, dynamic> _json;

  static const String _kind = 'alchemy library';

  /// Throws a [FormatException] if this is something else.
  factory Backup.read(String text) {
    final Object? copy = jsonDecode(text);
    if (copy is! Map<String, dynamic> || copy['kind'] != _kind) {
      throw const FormatException('Not a library of Alchemy');
    }
    return Backup._(copy);
  }

  static bool isOne(String start) =>
      start.trimLeft().startsWith('{') && start.contains(_kind);

  // ---- What to leave behind ----

  /// Keys and sessions open accounts: a file goes from hand to hand. The others
  /// only make sense on the phone they come from.
  static const Set<String> notCopied = {
    'keys', 'lastFMUsername', 'lastFMPassword', 'spotifyClientId', //
    'spotifyClientSecret', 'spotifyCredentials',
    'downloadPath', 'displayMode', 'isWelcomed', 'forceOffline',
  };

  static Future<String> collect() async {
    final List<Playlist> playlists = await offlineLibrary.playlists();
    final List<Album> albums = await offlineLibrary.albums();
    final Set<String?> grouped = {
      for (final Playlist list in playlists) ...?list.tracks?.map((t) => t.id),
      for (final Album album in albums) ...?album.tracks?.map((t) => t.id),
    };
    final Map<String, Object?> all = {
      'kind': _kind,
      'version': 2,
      'date': '${DateTime.now()}',
      ...userLibrary.toJson(),
      'listening': listening.toJson(),
      'history': [
        for (final Track track in cache.history.reversed.take(300))
          UserLibrary.plainTrack(track),
      ],
      'episodes': episodeProgress.toJson(),
      'blindTestScores': cache.blindTestScores,
      'settings': {
        for (final MapEntry(:key, :value) in settings.toJson().entries)
          if (!notCopied.contains(key)) key: value,
      },
      'downloads': {
        'playlists': [
          for (final Playlist list in playlists)
            {'id': list.id, 'title': list.title},
        ],
        'albums': [
          for (final Album album in albums)
            {'id': album.id, 'title': album.title},
        ],
        'tracks': [
          for (final Track track in await offlineLibrary.tracks())
            if (!grouped.contains(track.id)) UserLibrary.plainTrack(track),
        ],
      },
    };
    return _write(all);
  }

  /// Years of listening: not on the UI thread, the music may be playing.
  static Future<String> _write(Map<String, Object?> all) =>
      Isolate.run(() => const JsonEncoder.withIndent(' ').convert(all));

  static Future<void> share() async => _share(
    'alchemy-library-$_today.json',
    'application/json',
    await collect(),
  );

  static String get _today => DateTime.now().toIso8601String().substring(0, 10);

  /// Lets the user choose where a file goes.
  static Future<void> _share(String name, String type, String text) async {
    final File file = File(p.join((await getTemporaryDirectory()).path, name));
    await file.writeAsString(text);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: type)]),
    );
  }

  // ---- For other apps ----

  /// The library in the way of the tools that move music around.
  static Future<void> shareCsv() async => _share(
    'alchemy-library-$_today.csv',
    'text/csv',
    libraryToCsv(userLibrary),
  );

  // ---- What a copy holds ----

  int _count(Object? list) => list is List ? list.length : 0;
  Map<dynamic, dynamic> _map(String key) => _json[key] as Map? ?? const {};

  DateTime? get date => DateTime.tryParse('${_json['date']}');
  int get favorites => _count(_json['tracks']);
  int get playlists =>
      _count(_json['ownPlaylists']) + _count(_json['playlists']);
  int get albums => _count(_json['albums']);
  int get artists => _count(_json['artists']);
  int get played => (_map('listening')['tracks'] as Map? ?? const {}).length;
  bool get hasSettings => _map('settings').isNotEmpty;
  int get downloads => [
    'playlists',
    'albums',
    'tracks',
  ].fold(0, (sum, key) => sum + _count(_map('downloads')[key]));

  /// Adds it to what is there: nothing is removed.
  Future<void> restore({
    bool withHistory = true,
    bool withSettings = true,
    bool withDownloads = false,
  }) async {
    await userLibrary.merge(_json);
    if (withHistory) await _restoreHistory();
    if (withSettings && hasSettings) {
      settings = Settings.fromJson({
        ...jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
        for (final MapEntry(:key, :value) in _map('settings').entries)
          if (!notCopied.contains(key)) '$key': value,
      });
      await settings.save();
      equalizer.choose(settings.equalizer);
    }
    if (withDownloads) await _downloadAgain();
  }

  Future<void> _restoreHistory() async {
    final Object? heard = _json['listening'];
    if (heard is Map<String, dynamic>) await listening.merge(heard);
    await episodeProgress.merge(_map('episodes'));
    _map('blindTestScores').forEach((list, score) {
      if (score is int && score > (cache.blindTestScores[list] ?? 0)) {
        cache.blindTestScores['$list'] = score;
      }
    });
    if (cache.history.isEmpty) {
      cache.history = [
        for (final Object? t
            in (_json['history'] as List? ?? const []).reversed)
          if (t is Map<String, dynamic>) Track.fromJson(t),
      ];
    }
    await cache.save();
  }

  Future<void> _downloadAgain() async {
    List<Map<String, dynamic>> items(String key) => [
      for (final Object? item in _map('downloads')[key] as List? ?? const [])
        if (item is Map<String, dynamic>) item,
    ];
    for (final Map<String, dynamic> list in items('playlists')) {
      await downloadManager.addOfflinePlaylist(
        Playlist(id: list['id'] as String?, title: list['title'] as String?),
      );
    }
    for (final Map<String, dynamic> album in items('albums')) {
      await downloadManager.addOfflineAlbum(
        Album(id: album['id'] as String?, title: album['title'] as String?),
      );
    }
    await downloadManager.addOfflineTracks([
      for (final Map<String, dynamic> t in items('tracks')) Track.fromJson(t),
    ]);
  }
}
