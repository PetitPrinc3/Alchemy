import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'elements.dart';
import 'menu.dart';

class ApplicationLogViewer extends StatelessWidget {
  const ApplicationLogViewer({super.key});

  @override
  Widget build(BuildContext context) => _LogViewer(
        title: 'Application Log'.i18n,
        file: 'refreezer.log',
        error: '[log] SEVERE:',
        warning: '[log] WARNING:',
      );
}

class DownloadLogViewer extends StatelessWidget {
  const DownloadLogViewer({super.key});

  @override
  Widget build(BuildContext context) => _LogViewer(
        title: 'Download Log'.i18n,
        file: 'download.log',
        error: 'E:',
        warning: 'W:',
      );
}

class _LogViewer extends StatefulWidget {
  final String title;
  final String file;

  /// Start of the lines to put forward
  final String error;
  final String warning;
  const _LogViewer({
    required this.title,
    required this.file,
    required this.error,
    required this.warning,
  });

  @override
  State<_LogViewer> createState() => _LogViewerState();
}

class _LogViewerState extends State<_LogViewer> {
  List<String>? _lines;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<String> lines = const [];
    try {
      final Directory? folder = await getExternalStorageDirectory();
      final File file = File(p.join(folder?.path ?? '', widget.file));
      if (await file.exists()) {
        lines = (await file.readAsString())
            .replaceAll('\r', '')
            .split('\n')
            .where((line) => line.isNotEmpty)
            .toList();
      }
    } catch (_) {
      // Shown as empty
    }
    if (mounted) setState(() => _lines = lines);
  }

  Color? _color(BuildContext context, String line) {
    if (line.startsWith(widget.error)) {
      return Theme.of(context).colorScheme.error;
    }
    if (line.startsWith(widget.warning)) return Colors.orange;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final List<String>? lines = _lines;
    return Scaffold(
      appBar: FreezerAppBar(
        widget.title,
        actions: [
          if (lines?.isNotEmpty ?? false)
            IconButton(
              icon: Icon(LineIcons.copy, semanticLabel: 'Copy'.i18n),
              onPressed: () => copyToClipboard(lines!.join('\n')),
            ),
        ],
      ),
      body: lines == null
          ? const SizedBox.shrink()
          : lines.isEmpty
              ? StatusView(
                  icon: LineIcons.check,
                  title: 'The log is empty'.i18n,
                )
              : ListView.builder(
                  // The latest lines are the ones that matter
                  reverse: true,
                  padding: const EdgeInsets.all(pageMargin),
                  itemCount: lines.length + 1,
                  itemBuilder: (context, i) {
                    if (i == 0) return const MiniBarSpace();
                    final String line = lines[lines.length - i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: SelectableText(
                        line,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: _color(context, line),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
