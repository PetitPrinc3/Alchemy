import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../api/updates.dart';
import '../../fonts/line_icons.dart';
import '../../service/updates.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../elements.dart';
import '../menu.dart';

class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  AppRelease? _release;
  String _installed = '';
  bool _hasFailed = false;

  /// While it downloads
  double? _progress;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _hasFailed = false);
    try {
      _installed = await updater.installed();
      final AppRelease release = await updater.latest();
      if (mounted) setState(() => _release = release);
    } catch (e) {
      Logger.root.info('Last version unknown: $e');
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  Future<void> _install(AppFile apk) async {
    if (!await Permission.requestInstallPackages.request().isGranted) {
      toast('Permission denied, download canceled!'.i18n);
      return;
    }
    if (!mounted) return;
    setState(() => _progress = 0);
    try {
      int shown = 0;
      final UpdateProblem? problem = await updater.install(
        apk,
        onProgress: (progress) {
          final int percent = (progress * 100).floor();
          if (percent == shown || !mounted) return;
          shown = percent;
          setState(() => _progress = progress);
        },
      );
      if (problem != null) {
        toast(
          problem == UpdateProblem.other
              ? 'This file is another application: a version built for tests cannot be updated.'
                    .i18n
              : 'Download failed!'.i18n,
        );
      }
    } catch (e) {
      Logger.root.warning('Update not downloaded: $e');
      toast('Download failed!'.i18n);
    }
    if (mounted) setState(() => _progress = null);
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: 'Updates'.i18n,
    onRefresh: _load,
    children: [
      if (_hasFailed)
        StatusView.unavailable(onRetry: _load)
      else if (_release case final AppRelease release)
        ..._releaseRows(release)
      else
        const LoadingRows(count: 3),
      Group(
        note:
            'GitHub, where the code of Alchemy is, sees your IP address.'.i18n,
        children: [
          SwitchRow(
            icon: LineIcons.bell,
            title: 'Look for updates every day'.i18n,
            value: settings.checkUpdates,
            onChanged: (value) {
              setState(() => settings.checkUpdates = value);
              settings.save();
            },
          ),
        ],
      ),
    ],
  );

  List<Widget> _releaseRows(AppRelease release) {
    final bool isNew = release.isAfter(_installed);
    final AppFile? apk = release.apk;
    return [
      StatusView(
        icon: isNew ? LineIcons.rocket : LineIcons.check,
        title: isNew
            ? 'New update available!'.i18n
            : 'You are running the latest version!'.i18n,
        message: [
          isNew ? '$_installed → ${release.version}' : _installed,
          // Most versions only come as source code
          if (isNew && apk == null)
            'No APK for this version: build it from the source code.'.i18n,
        ].join('\n'),
        action: !isNew || _progress != null
            ? null
            : apk == null
            ? 'See on GitHub'.i18n
            : 'Download and install'.i18n,
        onAction: () =>
            apk == null ? launchUrlString(release.page) : _install(apk),
      ),
      if (_progress case final double progress)
        Padding(
          padding: const EdgeInsets.fromLTRB(48, 0, 48, 20),
          child: LinearProgressIndicator(
            value: progress == 0 ? null : progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      if (isNew && release.notes.trim().isNotEmpty) ...[
        SectionTitle("What's new".i18n),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: pageMargin),
          child: MarkdownWidget(
            data: release.notes,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            config: settings.isDark
                ? MarkdownConfig.darkConfig
                : MarkdownConfig.defaultConfig,
          ),
        ),
      ],
    ];
  }
}
