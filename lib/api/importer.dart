import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../exports/foreign_library.dart';
import 'definitions.dart';
import 'download.dart';
import 'library_finder.dart';
import 'listening.dart';
import 'user_library.dart';
import 'waiting.dart';

final Importer importer = Importer();

/// Brings a library from another service. It is there at once: each track is
/// looked for when it is needed, see [Waiting]. Unless the user wants to download
/// everything, which takes all of them.
class Importer extends ChangeNotifier {
  /// Asked for by the user, before they start
  bool download = false;

  /// What was imported last, or null
  ForeignLibrary? library;

  /// The playlists made
  List<String> _playlists = const [];
  List<Playlist> get playlists => [
    for (final String id in _playlists) ?userLibrary.playlist(id),
  ];

  /// Being added to the library
  bool isAdding = false;

  /// While all of them are looked for, or null
  int? done;
  int total = 0;
  bool _isStopped = false;

  bool get isBusy => isAdding || done != null;

  Future<void> start(ForeignLibrary from) async {
    if (isBusy) return;
    library = from;
    isAdding = true;
    notifyListeners();
    // A failure must not leave the import running for ever
    try {
      _playlists = await userLibrary.addForeign(from);
      if (from.listens case final Listens listens when !listens.isEmpty) {
        await listening.addForeign(from.service, listens);
      }
    } catch (e, st) {
      Logger.root.severe('Import stopped', e, st);
    }
    isAdding = false;
    notifyListeners();
    if (download) unawaited(findAll(thenDownload: true));
  }

  /// Looks for everything now. Works on its own once started: the app can do
  /// something else meanwhile. What is left when it stops is found later.
  Future<void> findAll({bool thenDownload = false}) async {
    if (done != null) return;
    final List<Track> tracks = [
      ...userLibrary.lovedTracks,
      for (final Playlist list in userLibrary.playlists) ...?list.tracks,
    ].where((t) => Waiting.owns(t.id) && !waiting.isMissing(t.id)).toList();
    final Map<String?, Track> once = {for (final Track t in tracks) t.id: t};
    done = 0;
    total = once.length;
    _isStopped = false;
    notifyListeners();
    try {
      await waiting.findAll(
        once.values.toList(),
        onProgress: (count) {
          done = count;
          notifyListeners();
        },
        isStopped: () => _isStopped,
      );
      if (thenDownload && !_isStopped) {
        for (final Playlist list in playlists) {
          await downloadManager.addOfflinePlaylist(list);
        }
      }
    } catch (e) {
      Logger.root.info('Not everything was looked for: $e');
    }
    await userLibrary.flush();
    done = null;
    notifyListeners();
  }

  void stop() => _isStopped = true;
}
