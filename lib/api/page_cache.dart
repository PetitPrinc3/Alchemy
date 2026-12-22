import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/json_file.dart';

final PageCache pageCache = PageCache();

/// Pages as they were last seen online, to open them without a network.
///
/// One small file each: reading an album must not mean parsing everything.
class PageCache {
  PageCache({this.maxPages = 600, Future<Directory> Function()? directory})
      : _findDirectory = directory;

  final int maxPages;
  final Future<Directory> Function()? _findDirectory;
  Future<Directory>? _directory;

  // Same object for the same page: its writes wait for each other
  final Map<String, JsonFile> _files = {};

  Future<Directory> _open() async {
    final Directory folder = await _findDirectory?.call() ??
        Directory(
            p.join((await getApplicationDocumentsDirectory()).path, 'pages'));
    await folder.create(recursive: true);
    return folder;
  }

  Future<JsonFile> _file(String key) async {
    final Directory folder = await (_directory ??= _open());
    // Keys are "album_123": never let one leave the folder
    final String name = key.replaceAll(RegExp(r'[^\w-]'), '_');
    return _files[name] ??= JsonFile(p.join(folder.path, '$name.json'));
  }

  Future<Object?> read(String key) async => (await _file(key)).read();

  Future<void> write(String key, Object? json) async =>
      (await _file(key)).write(json);

  Future<void> delete(String key) async => (await _file(key)).delete();

  /// Forgets the pages that were not seen for the longest time.
  Future<void> trim() async {
    try {
      final Directory folder = await (_directory ??= _open());
      final List<(File, DateTime)> pages = [];
      await for (final FileSystemEntity file in folder.list()) {
        if (file is File && file.path.endsWith('.json')) {
          pages.add((file, (await file.stat()).modified));
        }
      }
      if (pages.length <= maxPages) return;
      pages.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (File file, _) in pages.skip(maxPages)) {
        await file.delete();
        final File backup = File('${file.path}.bak');
        if (await backup.exists()) await backup.delete();
      }
    } catch (e) {
      Logger.root.warning('Could not trim the page cache: $e');
    }
  }

  Future<void> clear() async {
    try {
      final Directory folder = await (_directory ??= _open());
      _files.clear();
      _directory = null;
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (e) {
      Logger.root.warning('Could not clear the page cache: $e');
    }
  }
}
