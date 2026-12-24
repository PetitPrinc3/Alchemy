import 'dart:io';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../api/definitions.dart';
import '../../api/download.dart';
import '../../api/offline_library.dart';
import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../../utils/export_names.dart';
import '../components.dart';
import '../downloads_screen.dart';

/// Copies the downloads to the folder of the user.
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  double? _progress;
  String? _result;

  /// What is kept for the offline mode has no tags, in a format that few players
  /// read: the files of the user are downloaded as such.
  Future<void> _exportTracks() async {
    await downloadManager.exportTracks(await offlineLibrary.tracks());
    if (mounted) await push(context, const DownloadsScreen());
  }

  Future<void> _exportPodcasts() async {
    final List<ShowEpisode> episodes = await offlineLibrary.episodes();
    await _copy([
      for (final ShowEpisode episode in episodes)
        (
          episode.id ?? '',
          () => p.join(settings.downloadPath ?? '',
              '${sanitize(episode.title ?? '')}.mp3'),
        ),
    ]);
  }

  Future<void> _copy(List<(String, String Function())> files) async {
    if (_progress != null) return;
    setState(() {
      _progress = 0;
      _result = null;
    });
    final String source =
        p.join((await getExternalStorageDirectory())?.path ?? '', 'offline');
    int copied = 0;
    for (final (int i, (String id, String Function() nameOf))
        in files.indexed) {
      try {
        final File file = File(p.join(source, id));
        if (await file.exists()) {
          final String destination = nameOf();
          await Directory(p.dirname(destination)).create(recursive: true);
          await file.copy(destination);
          copied++;
        }
      } catch (e) {
        Logger.root.warning('Not exported: $id, $e');
      }
      if (!mounted) return;
      setState(() => _progress = (i + 1) / files.length);
    }
    setState(() {
      _progress = null;
      _result = '%s of %s files copied'
          .i18n
          .replaceFirst('%s', '$copied')
          .replaceFirst('%s', '${files.length}');
    });
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Export downloads'.i18n,
        children: [
          Group(
            note: '${'Download path'.i18n} : ${settings.downloadPath ?? ''}',
            children: [
              GroupRow(
                icon: LineIcons.double_note,
                title: 'Exports tracks'.i18n,
                isEnabled: _progress == null,
                onTap: _exportTracks,
              ),
              GroupRow(
                icon: LineIcons.podcast,
                title: 'Exports podcasts'.i18n,
                isEnabled: _progress == null,
                onTap: _exportPodcasts,
              ),
            ],
          ),
          if (_progress != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 24, 36, 0),
              child: LinearProgressIndicator(
                value: _progress,
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 24, 36, 0),
              child: Text(_result!, textAlign: TextAlign.center),
            ),
        ],
      );
}
