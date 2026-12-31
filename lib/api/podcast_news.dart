import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../utils/json_file.dart';
import 'definitions.dart';
import 'episode_progress.dart';
import 'waiting.dart';

/// What the feed of a podcast has to say today.
class FeedNews {
  const FeedNews({
    required this.show,
    required this.episodes,
    this.etag,
    this.modified,
  });

  final Show show;

  /// The last ones, latest first
  final List<ShowEpisode> episodes;

  /// Given back to the server the next time: it only answers if it changed
  final String? etag;
  final String? modified;

  bool get canBeCompared => etag != null || modified != null;
}

/// The last episodes of the podcasts that the user follows, for the home screen.
///
/// Feeds weigh megabytes: they are asked for now and then, and only what the
/// home screen shows of them is kept.
class PodcastNews extends ChangeNotifier {
  PodcastNews({
    required this.followed,
    required this.find,
    required this.read,
    required this.progress,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final List<Show> Function() followed;

  /// A podcast that comes from another service has no feed yet. Null if there is
  /// none.
  final Future<Show?> Function(Show show) find;

  /// Null when nothing changed since the last time.
  final Future<FeedNews?> Function(Show show, {String? etag, String? modified})
  read;
  final EpisodeProgress progress;
  final DateTime Function() _now;

  JsonFile? _file;
  final Map<String, (FeedNews news, DateTime checked)> _feeds = {};

  Future<void> open(JsonFile file) async {
    _file = file;
    final Object? saved = await file.read();
    if (saved is! Map) return;
    for (final MapEntry(key: id, :value) in saved.entries) {
      try {
        final Show show = Show.fromJson(value['show'] as Map<String, dynamic>);
        _feeds['$id'] = (
          FeedNews(
            show: show,
            episodes: [
              for (final Object? e in value['episodes'] as List)
                ShowEpisode.fromJson(e as Map<String, dynamic>),
            ],
            etag: value['etag'] as String?,
            modified: value['modified'] as String?,
          ),
          DateTime.fromMillisecondsSinceEpoch(value['checked'] as int),
        );
      } catch (e) {
        Logger.root.info('News of $id not read: $e');
      }
    }
    notifyListeners();
  }

  Future<void> _save() async => _file?.write({
    for (final MapEntry(key: id, value: (news, checked)) in _feeds.entries)
      id: {
        'show': jsonDecode(news.show.toLightJson()),
        'episodes': news.episodes,
        'etag': news.etag,
        'modified': news.modified,
        'checked': checked.millisecondsSinceEpoch,
      },
  });

  // ---- What there is to show ----

  static const Duration _recent = Duration(days: 30);

  /// Not opened yet, latest first. Never more than two of the same podcast: a
  /// daily one would leave no room for the others.
  List<(ShowEpisode, Show)> latest({int count = 12}) {
    final DateTime oldest = _now().subtract(_recent);
    final List<(ShowEpisode, Show)> episodes = [
      for (final Show show in followed())
        if (_feeds[_idOf(show)] case (final FeedNews news, _))
          for (final ShowEpisode episode
              in news.episodes
                  .where(
                    (e) =>
                        (e.date?.isAfter(oldest) ?? false) &&
                        progress.of(e.id) == null,
                  )
                  .take(2))
            (episode, news.show),
    ]..sort((a, b) => b.$1.date!.compareTo(a.$1.date!));
    return episodes.take(count).toList();
  }

  /// Those known of a podcast, to go on after one of them.
  List<ShowEpisode> episodesOf(String? showId) =>
      _feeds[showId]?.$1.episodes ?? const [];

  final Map<String, String> _found = {};
  String? _idOf(Show show) => _found[show.id] ?? show.id;

  // ---- The feeds ----

  static const Duration _often = Duration(minutes: 30);

  /// Without a way to compare, the whole feed comes each time
  static const Duration _rarely = Duration(hours: 4);
  static const int _atOnce = 3;
  static const int _most = 60;

  Future<void>? _refreshing;

  /// Safe to call at any time: a feed read a moment ago is not asked for again.
  /// [isFrugal] to wait longer than a moment.
  Future<void> refresh({bool isFrugal = false}) =>
      _refreshing ??= _refresh(isFrugal ? 6 : 1)
          .whenComplete(() => _refreshing = null);

  Future<void> _refresh(int patience) async {
    final Set<String?> ids = {
      for (final Show show in followed()) _idOf(show),
    };
    _feeds.removeWhere((id, _) => !ids.contains(id));
    final Set<String?> asked = {};
    while (asked.length < _most) {
      // Read again each time: another one may be followed meanwhile
      final List<Show> due = followed()
          .where((show) => !asked.contains(show.id) && _isDue(show, patience))
          .take(_atOnce)
          .toList();
      if (due.isEmpty) break;
      asked.addAll(due.map((show) => show.id));
      final List<bool> changes = await Future.wait(due.map(_check));
      if (changes.contains(true)) notifyListeners();
    }
    if (asked.isNotEmpty) await _save();
  }

  bool _isDue(Show show, int patience) {
    final (FeedNews, DateTime)? feed = _feeds[_idOf(show)];
    return feed == null ||
        _now().difference(feed.$2) >
            (feed.$1.canBeCompared ? _often : _rarely) * patience;
  }

  /// YouTube does not always say when an episode came: it is as old as the first
  /// time it was seen here. Those of a podcast that was just followed are not
  /// new.
  void _date(List<ShowEpisode> episodes, FeedNews? known) {
    if (known == null) return;
    final Map<String?, DateTime?> dates = {
      for (final ShowEpisode e in known.episodes) e.id: e.date,
    };
    for (final ShowEpisode episode in episodes) {
      episode.date ??= dates.containsKey(episode.id)
          ? dates[episode.id]
          : _now();
    }
  }

  /// Whether there is something new.
  Future<bool> _check(Show show) async {
    try {
      if (Waiting.owns(show.id)) {
        final Show? found = await find(show);
        if (found?.id == null) return false;
        _found[show.id!] = found!.id!;
        show = found;
      }
      final String id = show.id!;
      final FeedNews? known = _feeds[id]?.$1;
      final FeedNews? news = await read(
        show,
        etag: known?.etag,
        modified: known?.modified,
      );
      final FeedNews? latest = news ?? known;
      if (latest == null) return false;
      if (news != null) _date(news.episodes, known);
      _feeds[id] = (latest, _now());
      return news != null;
    } catch (e) {
      Logger.root.info('No news of ${show.name}: $e');
      return false;
    }
  }
}
