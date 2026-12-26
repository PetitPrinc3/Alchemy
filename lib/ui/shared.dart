import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../exports/foreign_library.dart';
import '../translations.i18n.dart';
import 'links.dart';
import 'menu.dart';
import 'migration_screen.dart';
import 'spotify_screens.dart';

/// How `ShareActivity.java` tells what another app shared.
const String sharedScreen = 'shared:';
const String _file = '${sharedScreen}file:';
const String _text = '${sharedScreen}text:';

final RegExp _address = RegExp(r'https?://[^\s<>"]+');

/// The page of what was shared, or null when it opened by itself, or when there
/// is nothing in it for Alchemy: the user is told.
Future<Widget?> pageOfShared(String screen) async {
  if (screen.startsWith(_file)) {
    final String path = screen.substring(_file.length);
    // Only what was just copied there
    final String folder = p.join((await getTemporaryDirectory()).path, 'shared');
    if (!p.isWithin(folder, path) || !File(path).existsSync()) return null;
    return readLibraryFiles([XFile(path, name: p.basename(path))]);
  }
  final String? link = _address
      .firstMatch(screen.startsWith(_text) ? screen.substring(_text.length) : '')
      ?[0];
  try {
    if (link != null) {
      toast('Opening…'.i18n);
      final (Service, ForeignPlaylist)? found = await readPlaylistLink(link);
      if (found case (final Service service, final ForeignPlaylist playlist)
          when playlist.tracks.isNotEmpty) {
        return ReviewScreen(
            ForeignLibrary(service: service, playlists: [playlist]));
      }
      if (await openLink(link)) return null;
    }
  } catch (e) {
    Logger.root.info('Not opened: $link, $e');
  }
  toast('Invalid/Unsupported URL'.i18n);
  return null;
}
