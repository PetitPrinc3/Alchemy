import 'dart:io';

import 'package:alchemy_surfaces/copy_folder.dart';
import 'package:http/io_client.dart';

import '../api/cache.dart';
import '../api/episode_progress.dart';
import '../api/http_client.dart';
import '../api/library_sync.dart';
import '../api/listening.dart';
import '../api/user_library.dart';

/// The library on all the devices of the user, through their own server.
///
/// Not with the client of the rest: a server that is only at home does not
/// answer elsewhere, which says nothing of the network.
final LibrarySync librarySync = LibrarySync(
  library: userLibrary,
  listening: listening,
  episodes: episodeProgress,
  scores: () => cache.blindTestScores,
  saveScores: (scores) async {
    cache.blindTestScores = scores;
    await cache.save();
  },
  client: PatientClient(
    IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 10)),
    const Duration(seconds: 60),
  ),
  device: CopyFolder().phone,
);
