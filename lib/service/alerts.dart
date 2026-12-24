import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api/definitions.dart';
import '../api/download.dart';
import '../api/episode_alerts.dart';
import '../api/music_library.dart';
import '../api/user_library.dart';
import '../settings.dart';
import '../utils/project.dart';

final AlertCenter alerts = AlertCenter();

/// Keeps the Android side in line with the podcasts of the library: it is the
/// one that looks for new episodes while the app is closed.
class AlertCenter extends ChangeNotifier {
  EpisodeAlerts get choice => settings.episodeAlerts;

  Timer? _pending;
  String? _sent;
  bool _isStarted = false;

  /// Once the library is open: an empty one would stop everything.
  void start() {
    if (_isStarted) return;
    _isStarted = true;
    podcastNews.addListener(_schedule);
    userLibrary.addListener(_schedule);
    _schedule();
  }

  void _schedule() => _pending ??= Timer(const Duration(seconds: 1), () async {
    _pending = null;
    try {
      await _send();
    } catch (e) {
      // No screen: the next one does it
      Logger.root.info('New episodes not followed: $e');
    }
  });

  Future<void> _send() async {
    final String request = jsonEncode(
      choice.request(
        userLibrary.shows,
        latestOf: podcastNews.episodesOf,
        agent: userAgent,
      ),
    );
    if (request == _sent) return;
    await DownloadManager.platform.invokeMethod('setEpisodeAlerts', request);
    _sent = request;
  }

  /// False if Android does not let the app show anything.
  Future<bool> change(EpisodeAlerts value) async {
    settings.episodeAlerts = value;
    notifyListeners();
    await settings.save();
    _schedule();
    return isAllowed(ask: value.all || shows.isNotEmpty);
  }

  Future<bool> isAllowed({bool ask = false}) async {
    if (await Permission.notification.isGranted) return true;
    return ask && await Permission.notification.request().isGranted;
  }

  /// Podcasts of the library that the user hears about.
  List<Show> get shows => [
    for (final Show show in userLibrary.shows)
      if (choice.isOn(show.id)) show,
  ];

  /// Shows the last episode of a podcast as if it was new. False if there is
  /// none.
  Future<bool> showExample() async {
    await _send();
    return await DownloadManager.platform.invokeMethod<bool>(
          'showEpisodeExample',
        ) ??
        false;
  }
}
