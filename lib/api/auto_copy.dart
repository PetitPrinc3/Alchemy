import 'dart:io';

import 'package:alchemy_surfaces/copy_folder.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../utils/json_file.dart';

enum CopyProblem {
  /// The folder has to be chosen again
  folderGone,

  /// It may work the next time
  notWritten,
}

/// Copies of the library, made by themselves in a folder of the user. Without
/// them it is only in the app, and goes away with it.
///
/// Nothing changes while the app is closed: they are made when it is open.
class AutoCopy extends ChangeNotifier {
  AutoCopy({
    required this.folder,
    required this.collect,
    required this.isWorthIt,
    required this.temporary,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final CopyFolder folder;

  /// What goes in a copy
  final Future<String> Function() collect;

  /// False for an empty library: its copies would take the place of better ones
  final bool Function() isWorthIt;

  /// Where a copy is written before it goes to its folder
  final Future<Directory> Function() temporary;
  final DateTime Function() _now;

  static const int kept = 5;
  static const int _defaultDays = 7;

  JsonFile? _file;
  String? _address;

  /// Name of the folder, or null if none was chosen
  String? place;

  /// Days between two copies, or 0 for none
  int days = _defaultDays;
  DateTime? last;
  CopyProblem? problem;

  bool get isOn => _address != null && days > 0;
  bool get isBusy => _making != null;

  Future<void> open(JsonFile file) async {
    _file = file;
    if (await file.read() case final Map<String, dynamic> saved) {
      _address = saved['address'] as String?;
      place = saved['place'] as String?;
      days = saved['days'] as int? ?? _defaultDays;
      last = DateTime.tryParse('${saved['last']}');
      problem = CopyProblem.values.asNameMap()[saved['problem']];
      notifyListeners();
    }
  }

  Future<void> _save() async {
    notifyListeners();
    await _file?.write({
      'address': _address,
      'place': place,
      'days': days,
      'last': last?.toIso8601String(),
      'problem': problem?.name,
    });
  }

  /// Lets the user choose the folder. False if they leave.
  Future<bool> choose() async {
    final FolderItem? chosen = await folder.choose();
    if (chosen == null) return false;
    _address = chosen.address;
    place = chosen.name;
    if (days == 0) days = _defaultDays;
    last = null;
    problem = null;
    await _save();
    return true;
  }

  Future<void> setDays(int value) async {
    days = value;
    await _save();
  }

  // ---- Making them ----

  /// In days of the calendar: opened at nine then at eight, it is another day.
  bool get isDue {
    final DateTime? last = this.last;
    if (!isOn) return false;
    if (last == null) return true;
    final DateTime now = _now();
    return DateTime.utc(now.year, now.month, now.day)
            .difference(DateTime.utc(last.year, last.month, last.day))
            .inDays
            .abs() >=
        days;
  }

  DateTime? _tried;

  /// To call when the app opens, or comes back. Returns true if there is something
  /// new to tell the user: it does not work any more.
  Future<bool> makeIfDue() async {
    final DateTime? tried = _tried;
    if (!isDue ||
        tried != null && _now().difference(tried).inHours.abs() < 1) {
      return false;
    }
    _tried = _now();
    final CopyProblem? before = problem;
    await make();
    return problem != null && problem != before;
  }

  Future<bool>? _making;

  /// Makes one now. False if it could not, see [problem].
  Future<bool> make() {
    final Future<bool> making = _making ??= _make().whenComplete(() {
      _making = null;
      notifyListeners();
    });
    notifyListeners();
    return making;
  }

  Future<bool> _make() async {
    final String? address = _address;
    if (address == null || !isWorthIt()) return false;
    File? file;
    try {
      final String phone = _plain(await folder.phone());
      final String name = '$_prefix$phone-${_stamp(_now())}.json';
      file = File(p.join((await temporary()).path, name));
      await file.writeAsString(await collect(), flush: true);
      await folder.write(address, file.path, name);
      last = _now();
      problem = null;
      await _tidy(address, phone);
    } catch (e, st) {
      Logger.root.warning('Copy not made', e, st);
      problem = CopyFolder.isGone(e)
          ? CopyProblem.folderGone
          : CopyProblem.notWritten;
    } finally {
      if (file != null && await file.exists()) await file.delete();
    }
    await _save();
    return problem == null;
  }

  static const String _prefix = 'alchemy-copy-';

  static String _plain(String phone) =>
      RegExp('[A-Za-z0-9]+').allMatches(phone).map((m) => m[0]).join('-');

  static String _stamp(DateTime date) =>
      date.toIso8601String().substring(0, 16).replaceAll(':', '').replaceFirst('T', '-');

  /// The oldest ones go. Not those of another phone, which can share the folder,
  /// and not the largest one: the library may just have been lost.
  Future<void> _tidy(String address, String phone) async {
    try {
      final RegExp mine = RegExp('^$_prefix${RegExp.escape(phone)}'
          r'-\d{4}-\d{2}-\d{2}-\d{4}.*\.json$');
      final List<FolderItem> copies = [
        for (final FolderItem file in await folder.list(address))
          if (mine.hasMatch(file.name)) file,
      ]..sort((a, b) => b.name.compareTo(a.name));
      if (copies.length <= kept) return;
      final FolderItem largest =
          copies.reduce((a, b) => b.size > a.size ? b : a);
      for (final FolderItem old in copies.skip(kept)) {
        if (old != largest) await folder.delete(old.address);
      }
    } catch (e) {
      Logger.root.info('Old copies are still there: $e');
    }
  }

  // ---- Reading them ----

  static final RegExp _dated =
      RegExp(r'(\d{4}-\d{2}-\d{2})(?:-(\d{2})(\d{2}))?[^/]*\.json$');

  /// When a copy was made, by its name: Android can date its files from the day
  /// they came to the phone.
  static DateTime? dateOf(String name) {
    final RegExpMatch? found = _dated.firstMatch(name);
    return found == null
        ? null
        : DateTime.tryParse(
            '${found[1]} ${found[2] ?? '00'}:${found[3] ?? '00'}');
  }

  /// All that is in the folder, latest first. Those made by hand too.
  Future<List<FolderItem>> copies() async {
    final String? address = _address;
    if (address == null) return const [];
    return [
      for (final FolderItem file in await folder.list(address))
        if (file.name.startsWith('alchemy-') && dateOf(file.name) != null) file,
    ]..sort((a, b) => dateOf(b.name)!.compareTo(dateOf(a.name)!));
  }

  /// Gives a copy as a file that the app can read, to delete afterwards.
  Future<File> take(FolderItem copy) async {
    final File file = File(p.join((await temporary()).path, copy.name));
    await folder.read(copy.address, file.path);
    return file;
  }
}
