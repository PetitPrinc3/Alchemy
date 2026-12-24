import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../api/cache.dart';
import '../api/download.dart';
import '../api/http_client.dart';
import '../api/updates.dart';
import '../settings.dart';
import '../utils/connectivity.dart';

final AppUpdater updater = AppUpdater();

/// Why a new version was not installed.
enum UpdateProblem {
  /// Not a whole application
  broken,

  /// Another application, or this one built for tests
  other,
}

/// New versions of the app: looks for them, and hands them to Android.
class AppUpdater {
  AppUpdates get _source => AppUpdates(httpClient);

  String? _installed;
  Future<String> installed() async =>
      _installed ??= (await PackageInfo.fromPlatform()).version;

  /// A version newer than this one, if one was found.
  Future<String?> known() async {
    final String? latest = cache.latestVersion;
    return latest != null && compareVersions(latest, await installed()) > 0
        ? latest
        : null;
  }

  Future<AppRelease> latest() async {
    final AndroidDeviceInfo device = await DeviceInfoPlugin().androidInfo;
    final AppRelease release = await _source.latest(device.supportedAbis);
    cache
      ..lastUpdateCheck = DateTime.now().millisecondsSinceEpoch
      ..latestVersion = release.version;
    await cache.save();
    return release;
  }

  /// Once a day at most, and tells about each version once.
  Future<void> checkDaily() async {
    if (!settings.checkUpdates) return;
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now - (cache.lastUpdateCheck ?? 0) < Duration.millisecondsPerDay) {
      return;
    }
    if (!await isConnected()) return;
    try {
      final String? before = cache.latestVersion;
      final AppRelease release = await latest();
      if (release.version == before || !release.isAfter(await installed())) {
        return;
      }
      await DownloadManager.platform.invokeMethod(
        'tellUpdate',
        release.version,
      );
    } catch (e) {
      Logger.root.info('New versions not looked for: $e');
    }
  }

  /// Downloads [apk], then lets Android ask the user. Null once it does.
  Future<UpdateProblem?> install(
    AppFile apk, {
    void Function(double progress)? onProgress,
  }) async {
    final Directory cache = await getTemporaryDirectory();
    // The place that `res/xml/update_files.xml` lets Android read
    final File file = File(p.join(cache.path, 'updates', 'alchemy.apk'));
    await _source.download(apk, file, onProgress: onProgress);
    final String? problem = await DownloadManager.platform.invokeMethod<String>(
      'installUpdate',
      file.path,
    );
    if (problem == null) return null;
    await file.delete();
    return UpdateProblem.values.byName(problem);
  }
}
