import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:logging/logging.dart';

/// A JSON file that survives the app being killed while it is written.
///
/// The new content goes to a temporary file which then replaces the previous
/// one, kept as a backup. Settings hold the account: a truncated file used to
/// log the user out, and logging in again is impossible without a network.
class JsonFile {
  JsonFile(this.path);

  final String path;

  File get _backup => File('$path.bak');

  /// Decoded content, or null if there is none. Falls back to the backup.
  Future<Object?> read() async {
    for (final File file in [File(path), _backup]) {
      try {
        if (!await file.exists()) continue;
        final String content = await file.readAsString();
        if (content.isEmpty) continue;
        // A few thousand favorites weigh megabytes: not on the UI thread
        return content.length > 200000
            ? await Isolate.run(() => jsonDecode(content))
            : jsonDecode(content);
      } catch (e) {
        Logger.root.warning('Unreadable file ${file.path}: $e');
      }
    }
    return null;
  }

  Future<void> _writes = Future.value();

  /// Writes are queued: two calls never mix their content.
  Future<void> write(Object? json) =>
      // Encoded now: the caller may change its object before its turn comes
      writeText(jsonEncode(json));

  Future<void> writeText(String content) =>
      _writes = _writes.then((_) => _write(content));

  Future<void> _write(String content) async {
    try {
      final File file = File(path);
      await file.parent.create(recursive: true);
      final File temporary = File('$path.tmp');
      await temporary.writeAsString(content, flush: true);
      if (await file.exists()) await file.rename(_backup.path);
      await temporary.rename(path);
    } catch (e, st) {
      Logger.root.severe('Could not write $path', e, st);
    }
  }

  Future<void> delete() => _writes = _writes.then((_) async {
        for (final File file in [File(path), _backup]) {
          try {
            if (await file.exists()) await file.delete();
          } catch (e) {
            Logger.root.warning('Could not delete ${file.path}: $e');
          }
        }
      });
}
