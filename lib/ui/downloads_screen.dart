import 'dart:async';

import 'package:flutter/material.dart';

import '../api/definitions.dart';
import '../api/download.dart';
import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'elements.dart';
import 'log_screen.dart';
import 'theme.dart';
import 'tiles.dart';

/// Queue of the download service: what runs, waits, failed or is done.
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  List<Download>? _downloads;
  StreamSubscription<dynamic>? _events;

  @override
  void initState() {
    super.initState();
    _load();
    _events = downloadManager.serviceEvents.stream.listen(_onEvent);
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final List<Download> downloads = await downloadManager.getDownloads();
    if (mounted) setState(() => _downloads = downloads);
  }

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    if (event['action'] == 'onStateChange') {
      // One more is finished, or everything was paused
      _load();
    } else if (event['action'] == 'onProgress' && mounted) {
      setState(() {
        for (final dynamic update in event['data'] as List<dynamic>) {
          _downloads
              ?.where((d) => d.id == update['id'])
              .firstOrNull
              ?.updateFromJson(update as Map<dynamic, dynamic>);
        }
      });
    }
  }

  List<Download> _in(Set<DownloadState> states) =>
      _downloads?.where((d) => states.contains(d.state)).toList() ?? const [];

  Future<void> _remove(Set<DownloadState> states) async {
    for (final DownloadState state in states) {
      await downloadManager.removeDownloads(state);
    }
    await _load();
  }

  Future<void> _retry() async {
    await downloadManager.retryDownloads();
    await downloadManager.start();
    await _load();
  }

  static const Set<DownloadState> _failedStates = {
    DownloadState.ERROR,
    DownloadState.DEEZER_ERROR,
  };

  @override
  Widget build(BuildContext context) {
    final List<Download> active =
        _in({DownloadState.DOWNLOADING, DownloadState.POST});
    final List<Download> waiting = _in({DownloadState.NONE});
    final List<Download> failed = _in(_failedStates);
    final List<Download> done = _in({DownloadState.DONE});
    final bool isEmpty = _downloads != null && _downloads!.isEmpty;
    return AlchemyPage(
      title: 'In progress'.i18n,
      actions: [
        if (active.isNotEmpty || waiting.isNotEmpty)
          IconButton(
            icon: Icon(
              downloadManager.running ? LineIcons.pause : LineIcons.play,
              semanticLabel:
                  downloadManager.running ? 'Pause'.i18n : 'Start'.i18n,
            ),
            onPressed: () async {
              downloadManager.running
                  ? await downloadManager.stop()
                  : await downloadManager.start();
              if (mounted) setState(() {});
            },
          ),
      ],
      onRefresh: _load,
      children: [
        if (_downloads == null) const LoadingRows(),
        if (isEmpty)
          StatusView(
            icon: LineIcons.download,
            title: 'Nothing in progress'.i18n,
            message: 'What you download shows up here while it arrives.'.i18n,
          ),
        if (network.isOffline && waiting.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
            child: Text(
              'Waiting for a connection.'.i18n,
              style:
                  TextStyle(color: AlchemyPalette.of(context).secondaryText),
            ),
          ),
        ..._section('Downloading...'.i18n, active),
        ..._section(
          'Failed'.i18n,
          failed,
          actions: [
            (LineIcons.refresh, 'Try again'.i18n, _retry),
            (LineIcons.trash, 'Clear'.i18n, () => _remove(_failedStates)),
          ],
        ),
        ..._section(
          'Queue'.i18n,
          waiting,
          actions: [
            (
              LineIcons.trash,
              'Clear'.i18n,
              () => _remove({DownloadState.NONE}),
            ),
          ],
        ),
        ..._section(
          'Done'.i18n,
          done,
          actions: [
            (
              LineIcons.trash,
              'Clear the list'.i18n,
              () => _remove({DownloadState.DONE}),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _section(
    String title,
    List<Download> downloads, {
    List<(IconData, String, Future<void> Function())> actions = const [],
  }) {
    if (downloads.isEmpty) return const [];
    return [
      SectionTitle(
        '$title (${downloads.length})',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (IconData icon, String label, onPressed) in actions)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: label,
                icon: Icon(
                  icon,
                  size: 19,
                  color: AlchemyPalette.of(context).secondaryText,
                ),
                onPressed: onPressed,
              ),
          ],
        ),
      ),
      // The service may hold thousands of them
      for (final Download download in downloads.take(200))
        DownloadTile(
          download,
          key: ValueKey(download.id),
          updateCallback: _load,
        ),
    ];
  }
}

class DownloadTile extends StatelessWidget {
  final Download download;
  final VoidCallback updateCallback;
  const DownloadTile(this.download, {super.key, required this.updateCallback});

  bool get _isActive =>
      download.state == DownloadState.DOWNLOADING ||
      download.state == DownloadState.POST;

  String get _subtitle => switch (download.state) {
        DownloadState.DOWNLOADING =>
          '${formatSize(download.received ?? 0)} / ${formatSize(download.filesize ?? 0)}',
        DownloadState.POST => 'Post processing...'.i18n,
        DownloadState.DEEZER_ERROR => 'Not available on Deezer'.i18n,
        DownloadState.ERROR => 'Failed'.i18n,
        _ => (download.private ?? false) ? 'Offline'.i18n : 'External'.i18n,
      };

  Future<void> _remove(BuildContext context) async {
    final bool isSure = await confirm(
      context,
      title: 'Delete'.i18n,
      message: 'Are you sure you want to delete this download?'.i18n,
      action: 'Delete'.i18n,
    );
    if (!isSure) return;
    await downloadManager.removeDownload(download.id!);
    updateCallback();
  }

  @override
  Widget build(BuildContext context) {
    final bool hasFailed = download.state == DownloadState.ERROR ||
        download.state == DownloadState.DEEZER_ERROR;
    return MediaRow(
      image: ImageDetails(fullUrl: download.image),
      title: download.title ?? '',
      subtitle: _subtitle,
      onTap: hasFailed ? () => push(context, const DownloadLogViewer()) : null,
      onHold: _isActive ? null : () => _remove(context),
      trailing: SizedBox.square(
        dimension: 48,
        child: Center(
          child: switch (download.state) {
            DownloadState.DOWNLOADING || DownloadState.POST => SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                  value: download.state == DownloadState.POST ||
                          download.progress == 0
                      ? null
                      : download.progress.clamp(0, 1),
                  strokeWidth: 2.5,
                  backgroundColor: AlchemyPalette.of(context).raised,
                ),
              ),
            DownloadState.DONE => Icon(
                LineIcons.check,
                size: 20,
                color: Theme.of(context).primaryColor,
              ),
            DownloadState.ERROR || DownloadState.DEEZER_ERROR => Icon(
                LineIcons.warning,
                size: 20,
                color: Theme.of(context).colorScheme.error,
              ),
            _ => Icon(
                LineIcons.clock,
                size: 20,
                color: AlchemyPalette.of(context).secondaryText,
              ),
          },
        ),
      ),
    );
  }
}
