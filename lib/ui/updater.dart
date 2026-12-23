import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:markdown_widget/markdown_widget.dart';
import 'package:open_filex/open_filex.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:alchemy/fonts/line_icons.dart';
import 'package:alchemy/settings.dart';

import '../api/cache.dart';
import '../api/download.dart';
import '../translations.i18n.dart';
import '../ui/components.dart';
import '../ui/elements.dart';
import '../ui/theme.dart';
import '../utils/connectivity.dart';
import '../utils/version.dart';

class UpdaterScreen extends StatefulWidget {
  const UpdaterScreen({super.key});

  @override
  _UpdaterScreenState createState() => _UpdaterScreenState();
}

class _UpdaterScreenState extends State<UpdaterScreen> {
  bool _loading = true;
  bool _error = false;
  DeezerLatest? _latestRelease;
  Version _currentVersion = Version.parse('0.0.0');
  String? _arch;
  double _progress = 0.0;
  bool _buttonEnabled = true;

  Future<bool> _hasInstallPackagesPermission() async {
    if (await Permission.requestInstallPackages.isDenied) {
      final status = await Permission.requestInstallPackages.request();
      if (status.isGranted) {
        return true;
      } else {
        return false;
      }
    }
    return true;
  }

  Future _load() async {
    // Load current version
    PackageInfo info = await PackageInfo.fromPlatform();
    String versionString = info.version;

    // Parse the version string
    if (mounted) {
      setState(() {
        _currentVersion =
            Version.tryParse(versionString) ?? Version.parse('0.0.0');
      });
    }

    //Get architecture
    _arch = await DownloadManager.platform.invokeMethod('arch');

    //Load from website
    try {
      DeezerLatest latestRelease = await DeezerLatest.fetch();
      if (mounted) {
        setState(() {
          _latestRelease = latestRelease;
          _loading = false;
        });
      }
    } catch (e, st) {
      Logger.root.severe('Failed to load latest release', e, st);
      if (mounted) {
        setState(() {
          _error = true;
          _loading = false;
        });
      }
    }
  }

  DeezerDownload? get _versionDownload {
    return _latestRelease?.downloads.firstWhereOrNull(
      (d) => d.architectures
          .any((arch) => arch.toLowerCase() == _arch?.toLowerCase()),
    );
  }

  Future _download() async {
    if (!await _hasInstallPackagesPermission()) {
      Fluttertoast.showToast(
          msg: 'Permission denied, download canceled!'.i18n,
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM);
      if (mounted) {
        setState(() {
          _progress = 0.0;
          _buttonEnabled = true;
        });
      }
      return;
    }

    try {
      String? url = _versionDownload?.directUrl;
      if (url == null) {
        throw Exception('No compatible download available');
      }
      //Start request
      http.Client client = http.Client();
      http.StreamedResponse res =
          await client.send(http.Request('GET', Uri.parse(url)));
      int? size = res.contentLength;
      //Open file
      String path =
          p.join((await getExternalStorageDirectory())!.path, 'update.apk');
      File file = File(path);
      IOSink fileSink = file.openWrite();
      //Write to the file, updating the progress
      int received = 0;
      int shownPercent = -1;
      await res.stream.map((chunk) {
        received += chunk.length;
        final int percent = (size == null) ? 0 : received * 100 ~/ size;
        if (mounted && percent != shownPercent) {
          shownPercent = percent;
          setState(() => _progress = percent / 100);
        }
        return chunk;
      }).pipe(fileSink); // Closes the file when done
      client.close();

      OpenFilex.open(path);

      if (mounted) {
        setState(() {
          _buttonEnabled = true;
          _progress = 0.0;
        });
      }
    } catch (e) {
      Logger.root.severe('Failed to download latest release file', e);
      Fluttertoast.showToast(
          msg: 'Download failed!'.i18n,
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM);
      if (mounted) {
        setState(() {
          _progress = 0.0;
          _buttonEnabled = true;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final DeezerLatest? latest = _latestRelease;
    final bool isOutdated = latest != null && latest.version > _currentVersion;
    return AlchemyPage(
      title: 'Updates'.i18n,
      children: [
        if (_loading)
          const LoadingRows()
        else if (_error || latest == null)
          StatusView.unavailable(onRetry: () {
            setState(() {
              _loading = true;
              _error = false;
            });
            _load();
          })
        else ...[
          StatusView(
            icon: isOutdated ? LineIcons.rocket : LineIcons.check,
            title: isOutdated
                ? 'New update available!'.i18n
                : 'You are running the latest version!'.i18n,
            message: isOutdated
                ? '$_currentVersion → ${latest.version}'
                : '$_currentVersion',
            action: isOutdated && _versionDownload != null && _buttonEnabled
                ? 'Download and install'.i18n
                : null,
            onAction: () {
              setState(() => _buttonEnabled = false);
              _download();
            },
          ),
          if (!_buttonEnabled)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 48),
              child: LinearProgressIndicator(
                value: _progress == 0 ? null : _progress,
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          if (isOutdated && _versionDownload == null)
            Text(
              // Releases usually come as source code only
              latest.downloads.isEmpty
                  ? 'No APK for this version: build it from the source code.'
                      .i18n
                  : '${'Unsupported platform!'.i18n} $_arch',
              textAlign: TextAlign.center,
            ),
          if (latest.changelog.isNotEmpty) ...[
            SectionTitle("What's new".i18n),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: pageMargin),
              child: MarkdownWidget(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                config: AlchemyPalette.of(context).brightness == Brightness.dark
                    ? MarkdownConfig.darkConfig
                    : MarkdownConfig.defaultConfig,
                data: latest.changelog,
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class DeezerLatest {
  final String versionString;
  final Version version;
  final String changelog;
  final List<DeezerDownload> downloads;

  static const Map<String, List<String>> abiMap = {
    'arm64-v8a': ['arm64', 'aarch64'],
    'armeabi-v7a': ['arm32', 'armhf', 'armv8l'],
    'x86_64': ['x86_64'],
  };

  DeezerLatest({
    required this.versionString,
    required this.changelog,
    required this.downloads,
  }) : version = Version.tryParse(versionString) ?? Version.parse('0.0.0');

  static Future<DeezerLatest> fetch() async {
    http.Response res = await http.get(
      Uri.parse(
          'https://api.github.com/repos/PetitPrinc3/Alchemy/releases/latest'),
      headers: {'Accept': 'application/vnd.github.v3+json'},
    );

    if (res.statusCode != 200) {
      throw Exception(
          'Failed to load latest version from Github API: ${res.statusCode}');
    }

    Map<String, dynamic> data = jsonDecode(res.body);

    List<DeezerDownload> downloads = (data['assets'] as List)
        .map((asset) {
          String abi = abiMap.keys.firstWhere(
            (key) => asset['name'].contains(key),
            orElse: () => 'unknown',
          );
          return DeezerDownload(
            abi: abi,
            directUrl: asset['browser_download_url'],
          );
        })
        .where((download) => download.abi != 'unknown')
        .toList();

    return DeezerLatest(
      versionString: data['tag_name'],
      changelog: data['body'] ?? '',
      downloads: downloads,
    );
  }

  static Future<void> checkUpdate() async {
    final now = DateTime.now().millisecondsSinceEpoch;

    // Check every 24 hours
    if (now - (cache.lastUpdateCheck ?? 0) <=
        const Duration(hours: 24).inMilliseconds) {
      return;
    }
    if (!await isConnected()) return;

    try {
      final latestVersion = await fetch();
      // Only once it worked: otherwise a day offline would skip it
      cache.lastUpdateCheck = now;
      await cache.save();

      //Load current version
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion =
          Version.tryParse(packageInfo.version) ?? Version.parse('0.0.0');

      if (latestVersion.version <= currentVersion) return;

      //Get architecture
      String arch = await DownloadManager.platform.invokeMethod('arch');
      Logger.root
          .info('Checking for updates to version $currentVersion on $arch');

      if (!latestVersion.downloads.any((download) => download.architectures.any(
          (architecture) =>
              architecture.toLowerCase() == arch.toLowerCase()))) {
        Logger.root.warning('No assets found for architecture $arch');
        return;
      }

      //Show notification
      FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
          FlutterLocalNotificationsPlugin();
      const AndroidInitializationSettings androidInitializationSettings =
          AndroidInitializationSettings('drawable/ic_logo');
      const InitializationSettings initializationSettings =
          InitializationSettings(
              android: androidInitializationSettings, iOS: null);
      await flutterLocalNotificationsPlugin.initialize(initializationSettings);

      AndroidNotificationDetails androidNotificationDetails =
          AndroidNotificationDetails(
        'alchemy.updates',
        'Updates'.i18n,
        channelDescription: 'New versions of Alchemy'.i18n,
        color: settings.primaryColor,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );

      NotificationDetails notificationDetails =
          NotificationDetails(android: androidNotificationDetails, iOS: null);

      await flutterLocalNotificationsPlugin.show(
          0,
          'New update available!'.i18n,
          'Update to latest version in the settings.'.i18n,
          notificationDetails);
    } catch (e) {
      Logger.root.severe('Error checking for updates', e);
    }
  }
}

class DeezerDownload {
  final String abi;
  final String directUrl;
  final List<String> architectures;

  DeezerDownload({required this.abi, required this.directUrl})
      : architectures = DeezerLatest.abiMap[abi] ?? [abi];
}
