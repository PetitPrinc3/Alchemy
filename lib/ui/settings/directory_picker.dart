import 'dart:io';

import 'package:external_path/external_path.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../fonts/line_icons.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../elements.dart';
import '../theme.dart';

/// Chooses a folder. Closes with its path.
class DirectoryPicker extends StatefulWidget {
  final String initialPath;
  const DirectoryPicker(this.initialPath, {super.key});

  @override
  State<DirectoryPicker> createState() => _DirectoryPickerState();
}

class _DirectoryPickerState extends State<DirectoryPicker> {
  late String _path = widget.initialPath;
  List<Directory>? _folders;
  List<String> _roots = const [];

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _roots = await ExternalPath.getExternalStorageDirectories();
    if (await _open(_path) || _roots.any((r) => r == _path)) return;
    // The saved folder is gone, with a removed card for instance
    for (final String root in [
      ..._roots,
      (await getApplicationDocumentsDirectory()).path,
    ]) {
      if (await _open(root)) return;
    }
  }

  /// Stays in the current folder if [path] cannot be read.
  Future<bool> _open(String path) async {
    try {
      final List<Directory> folders = [
        await for (final FileSystemEntity entry in Directory(path).list())
          if (entry is Directory && !p.basename(entry.path).startsWith('.'))
            entry,
      ]..sort((a, b) =>
          a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      if (mounted) {
        setState(() {
          _path = path;
          _folders = folders;
        });
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _chooseStorage() async {
    final String? root = await chooseOne<String>(
      context,
      title: 'Select storage'.i18n,
      selected: _roots.where((r) => p.isWithin(r, _path)).firstOrNull,
      choices: [
        for (final String root in _roots)
          Choice(root, root, icon: LineIcons.download),
      ],
    );
    if (root != null) await _open(root);
  }

  @override
  Widget build(BuildContext context) {
    final List<Directory>? folders = _folders;
    final bool isRoot = _roots.contains(_path) || p.dirname(_path) == _path;
    return Scaffold(
      appBar: FreezerAppBar(
        'Choose a folder'.i18n,
        actions: [
          if (_roots.length > 1)
            IconButton(
              tooltip: 'Select storage'.i18n,
              icon: const Icon(LineIcons.arrows_start_end),
              onPressed: _chooseStorage,
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: PillButton(
              'Choose'.i18n,
              onPressed: () => Navigator.of(context).pop(_path),
            ),
          ),
        ],
      ),
      body: folders == null
          ? ListView(children: const [LoadingRows()])
          : ListView.builder(
              itemCount: folders.length + 3,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding:
                        const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 10),
                    child: Text(
                      _path,
                      style: TextStyle(
                        color: AlchemyPalette.of(context).secondaryText,
                      ),
                    ),
                  );
                }
                if (i == 1) {
                  return isRoot
                      ? const SizedBox.shrink()
                      : GroupRow(
                          icon: LineIcons.arrow_top,
                          title: 'Go up'.i18n,
                          onTap: () => _open(p.dirname(_path)),
                        );
                }
                if (i == folders.length + 2) return const MiniBarSpace();
                final Directory folder = folders[i - 2];
                return GroupRow(
                  leading: Icon(
                    LineIcons.folder,
                    color: Theme.of(context).primaryColor,
                  ),
                  title: p.basename(folder.path),
                  onTap: () => _open(folder.path),
                );
              },
            ),
    );
  }
}
