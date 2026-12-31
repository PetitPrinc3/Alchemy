import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'cover_url.dart';

/// How careful the app is with a connection that is paid by the megabyte.
enum DataSaving {
  /// As on Wi-Fi: what could be played next is read before it is asked for
  off,

  /// Only what is almost sure to be used, and covers that are large enough
  balanced,

  /// The music in its lightest version, and nothing before it is asked for
  most,
}

/// How far to go with a track that could be played soon.
enum Ahead {
  nothing,

  /// Finds where its audio is. Most of the wait, for a tenth of the data
  address,

  /// Reads its first seconds too: it starts at once
  start,
}

/// What the network of the moment allows. The choice of the user is about mobile
/// data, their own or the one of a phone that shares it: Wi-Fi has no limit.
class DataUse {
  DataUse({required this.isMetered, required this.chosen});

  /// Asks Android, which also knows about shared connections
  final Future<bool> Function() isMetered;
  final DataSaving Function() chosen;

  bool _isMetered = false;

  /// For the network that was there the last time it was looked at.
  DataSaving get level => _isMetered ? chosen() : DataSaving.off;

  /// To call when the network changes, or before something heavy.
  Future<DataSaving> check() async {
    try {
      _isMetered = await isMetered();
    } catch (e) {
      Logger.root.info('Nobody knows if this network has a limit: $e');
    }
    return level;
  }

  /// The one that comes [next] is nearly always played. The others are only on
  /// the screen.
  Ahead ahead({bool isNext = false}) => switch (level) {
        DataSaving.off => Ahead.start,
        DataSaving.balanced => isNext ? Ahead.start : Ahead.address,
        DataSaving.most => isNext ? Ahead.address : Ahead.nothing,
      };

  // ---- Covers ----

  /// The sizes that are asked for, in pixels
  static const List<int> coverSizes = [140, 264, 500, 1000];
  static const int _kept = 600;

  /// By the address it would have without a limit
  final Map<String, String> _covers = {};

  /// Address of a cover, [size] pixels wide or less. The answer stays the same
  /// until the app is closed: the one that was already received is the lightest
  /// of all, and a cover does not blink when the network changes.
  String cover(String url, [int? size]) {
    final String wanted = size == null ? url : CoverUrl.sized(url, size);
    final String? known = _covers[wanted];
    if (known != null) return known;
    if (_covers.length >= _kept) _covers.remove(_covers.keys.first);
    return _covers[wanted] =
        level == DataSaving.off ? wanted : CoverUrl.sized(url, _lighter(size));
  }

  int _lighter(int? size) {
    // Large enough for the full screen: hardly less sharp, three times lighter
    final int most = min(size ?? coverSizes.last, 500);
    if (level != DataSaving.most || size == null || size > 500) return most;
    final int step = coverSizes.indexOf(most);
    return step <= 0 ? most : coverSizes[step - 1];
  }

  @visibleForTesting
  int get knownCovers => _covers.length;
}

/// What an hour of music takes, in megabytes, with the covers and what is read
/// for nothing. Rounded: it depends on the music.
int dataPerHour(DataSaving saving, {required bool isLow}) {
  final int music = isLow || saving == DataSaving.most ? 30 : 66;
  final int around = switch (saving) {
    DataSaving.off => 7,
    DataSaving.balanced => 2,
    DataSaving.most => 1,
  };
  return ((music + around) / 5).round() * 5;
}
