import 'dart:io';

import 'package:alchemy/api/auto_copy.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy_surfaces/copy_folder.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A folder in memory. Its files are their own addresses.
class _Folder extends CopyFolder {
  final Map<String, String> files = {};
  String model = 'A142';
  String? broken;
  bool isLeft = false;

  void _check() {
    if (broken case final String code) throw PlatformException(code: code);
  }

  @override
  Future<FolderItem?> choose() async =>
      isLeft ? null : (address: 'content://tree', name: 'Copies', size: 0);

  @override
  Future<String> phone() async => model;

  @override
  Future<void> write(String folder, String path, String name) async {
    _check();
    files[name] = await File(path).readAsString();
  }

  @override
  Future<List<FolderItem>> list(String folder) async {
    _check();
    return [
      for (final MapEntry(:key, :value) in files.entries)
        (address: key, name: key, size: value.length),
    ];
  }

  @override
  Future<void> read(String file, String path) => File(path).writeAsString(files[file]!);

  @override
  Future<void> delete(String file) async => files.remove(file);
}

void main() {
  late Directory directory;
  late _Folder folder;
  late DateTime now;
  late String library;

  AutoCopy make() => AutoCopy(
        folder: folder,
        collect: () async => library,
        isWorthIt: () => library.isNotEmpty,
        temporary: () async => directory,
        now: () => now,
      );
  JsonFile state() => JsonFile('${directory.path}/state/copies.json');

  /// Opens the app, as it is each time.
  Future<AutoCopy> open() async {
    final AutoCopy copies = make();
    await copies.open(state());
    return copies;
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('copies');
    folder = _Folder();
    now = DateTime(2026, 12, 31, 9, 14);
    library = 'library';
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('nothing before a folder is chosen, or if the user leaves', () async {
    final AutoCopy copies = await open();
    expect(copies.isOn, false);
    expect(await copies.makeIfDue(), false);
    folder.isLeft = true;
    expect(await copies.choose(), false);
    expect(copies.place, null);
    expect(folder.files, isEmpty);
  });

  test('a copy each week, whatever the hour', () async {
    AutoCopy copies = await open();
    expect(await copies.choose(), true);
    expect(await copies.make(), true);
    expect(folder.files, {'alchemy-copy-A142-2026-12-31-0914.json': 'library'});
    expect(directory.listSync().whereType<File>(), isEmpty);

    for (final (DateTime date, int count) in [
      (DateTime(2026, 12, 31, 23), 1),
      (DateTime(2027, 1, 6, 23), 1),
      // Seven days later on the calendar, a bit less by the clock
      (DateTime(2027, 1, 7, 8), 2),
      (DateTime(2027, 1, 7, 20), 2),
    ]) {
      now = date;
      copies = await open();
      expect(copies.place, 'Copies');
      await copies.makeIfDue();
      expect(folder.files.length, count, reason: '$date');
    }
    expect(copies.last, DateTime(2027, 1, 7, 8));
    await copies.setDays(0);
    now = DateTime(2028);
    copies = await open();
    expect(copies.isOn, false);
    await copies.makeIfDue();
    expect(folder.files.length, 2);
  });

  test('five are kept, those of other phones and other files too', () async {
    final AutoCopy copies = await open();
    await copies.choose();
    folder.files.addAll({
      'alchemy-copy-A142-Pro-2020-01-01-0000.json': 'x',
      'alchemy-library-2020-01-01.json': 'x',
      'photo.jpg': 'x',
    });
    for (int i = 0; i < 9; i++) {
      now = now.add(const Duration(days: 7));
      expect(await copies.make(), true);
    }
    final List<String> mine = [
      for (final String name in folder.files.keys)
        if (name.startsWith('alchemy-copy-A142-20')) name,
    ];
    expect(mine.length, 5);
    expect(mine.last, contains('2027-03-04'));
    expect(folder.files.length, 8);
    // All of them can be read, latest first
    final List<FolderItem> all = await copies.copies();
    expect(all.length, 7);
    expect(all.first.name, mine.last);
    expect(AutoCopy.dateOf(all.first.name), DateTime(2027, 3, 4, 9, 14));
    expect(AutoCopy.dateOf(all.last.name), DateTime(2020));
    expect(await (await copies.take(all.first)).readAsString(), 'library');
  });

  test('a library that was lost does not push the good copy out', () async {
    final AutoCopy copies = await open();
    await copies.choose();
    library = 'years of listening' * 50;
    await copies.make();
    final String good = folder.files.keys.single;
    library = 'almost nothing';
    for (int i = 0; i < 12; i++) {
      now = now.add(const Duration(days: 1));
      await copies.make();
    }
    expect(folder.files.length, 6);
    expect(folder.files.keys, contains(good));
    // Nor does an empty one take a place
    library = '';
    now = now.add(const Duration(days: 30));
    expect(await copies.make(), false);
    expect(copies.problem, null);
    expect(folder.files.length, 6);
  });

  test('a folder that is gone is told once, then works again', () async {
    AutoCopy copies = await open();
    await copies.choose();
    await copies.make();
    final DateTime? last = copies.last;
    folder.broken = 'GONE';
    now = now.add(const Duration(days: 8));
    expect(await copies.makeIfDue(), true);
    expect(copies.problem, CopyProblem.folderGone);
    expect(copies.last, last);
    // Opened again: known already
    copies = await open();
    expect(copies.problem, CopyProblem.folderGone);
    expect(await copies.makeIfDue(), false);
    // Not each time the user comes back to the app
    folder.broken = null;
    expect(await copies.makeIfDue(), false);
    expect(folder.files.length, 1);
    now = now.add(const Duration(hours: 2));
    await copies.makeIfDue();
    expect(copies.problem, null);
    expect(folder.files.length, 2);
  });

  test('two copies asked for at once are one', () async {
    final AutoCopy copies = await open();
    await copies.choose();
    folder.model = 'Pixel 8 (Pro)';
    final Future<bool> first = copies.make();
    expect(copies.isBusy, true);
    expect(await Future.wait([first, copies.make()]), [true, true]);
    expect(copies.isBusy, false);
    expect(folder.files.keys.single, 'alchemy-copy-Pixel-8-Pro-2026-12-31-0914.json');
    await copies.make();
  });
}
