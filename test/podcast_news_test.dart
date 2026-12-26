import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/episode_progress.dart';
import 'package:alchemy/api/podcast_news.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late EpisodeProgress progress;
  late List<Show> followed;
  DateTime now = DateTime(2026, 12, 23, 12);
  final List<String> asked = [];

  /// Days since each episode, by podcast
  late Map<String, List<int>> feeds;
  bool canCompare = true;
  bool hasDates = true;

  Future<FeedNews?> read(Show show, {String? etag, String? modified}) async {
    asked.add('${show.id} ${etag ?? 'all'}');
    final List<int>? days = feeds[show.id];
    if (days == null) throw const SocketException('gone');
    final String tag = days.join('-');
    if (etag == tag) return null;
    return FeedNews(
      show: show,
      etag: canCompare ? tag : null,
      episodes: [
        for (final int day in days)
          ShowEpisode(
            id: '${show.id}_$day',
            title: 'Day $day',
            date: hasDates
                ? DateTime(2026, 12, 23).subtract(Duration(days: day))
                : null,
          ),
      ],
    );
  }

  Future<PodcastNews> open() async {
    final PodcastNews news = PodcastNews(
      followed: () => followed,
      find: (show) async => show.name == 'Lost'
          ? null
          : Show(id: 'pod_9', name: show.name, feed: 'https://9'),
      read: read,
      progress: progress,
      now: () => now,
    );
    await news.open(JsonFile('${directory.path}/podcasts.json'));
    return news;
  }

  List<String?> ids(PodcastNews news) =>
      [for (final (e, _) in news.latest()) e.id];

  setUp(() {
    directory = Directory.systemTemp.createTempSync('news');
    progress = EpisodeProgress(path: () async => '${directory.path}/e.json');
    followed = [
      Show(id: 'pod_1', name: 'Daily', feed: 'https://1'),
      Show(id: 'pod_2', name: 'Weekly', feed: 'https://2'),
    ];
    feeds = {
      'pod_1': [0, 1, 2],
      'pod_2': [3, 10, 90],
      'pod_9': [5],
    };
    asked.clear();
    canCompare = hasDates = true;
    now = DateTime(2026, 12, 23, 12);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('the latest first, and not all of the same podcast', () async {
    PodcastNews news = await open();
    await news.refresh();
    expect(ids(news), ['pod_1_0', 'pod_1_1', 'pod_2_3', 'pod_2_10']);
    // Once opened, it is no longer new
    progress.save('pod_1_0', const Duration(minutes: 3), null);
    expect(ids(news), ['pod_1_1', 'pod_1_2', 'pod_2_3', 'pod_2_10']);

    news = await open();
    expect(ids(news).length, 4);
    // No longer followed
    followed.removeLast();
    expect(ids(news), ['pod_1_1', 'pod_1_2']);
  });

  test('a feed is not asked for all the time', () async {
    final PodcastNews news = await open();
    await news.refresh();
    now = now.add(const Duration(minutes: 5));
    await news.refresh();
    expect(asked, ['pod_1 all', 'pod_2 all']);
    now = now.add(const Duration(hours: 1));
    feeds['pod_1'] = [0, 1, 2, 4];
    await news.refresh();
    expect(asked.skip(2).toList(), ['pod_1 0-1-2', 'pod_2 3-10-90']);

    // Without a way to compare, less often
    canCompare = false;
    feeds['pod_1'] = [0];
    now = now.add(const Duration(hours: 1));
    await news.refresh();
    asked.clear();
    now = now.add(const Duration(hours: 1));
    await news.refresh();
    expect(asked, ['pod_2 3-10-90']);
  });

  test('one that fails does not hide the others, nor its last episodes',
      () async {
    final PodcastNews news = await open();
    await news.refresh();
    feeds.remove('pod_2');
    feeds['pod_1'] = [0];
    now = now.add(const Duration(hours: 1));
    await news.refresh();
    expect(ids(news), ['pod_1_0', 'pod_2_3', 'pod_2_10']);
  });

  test('podcasts of another service are found first', () async {
    followed = [
      Show(id: 'find_s_1', name: 'Imported'),
      Show(id: 'find_s_2', name: 'Lost'),
    ];
    final PodcastNews news = await open();
    final Future<void> running = news.refresh();
    // Another one is added meanwhile
    followed.add(Show(id: 'pod_1', name: 'Daily', feed: 'https://1'));
    await running;
    expect(ids(news), ['pod_1_0', 'pod_1_1', 'pod_9_5']);
  });

  test('without dates, new is what was not there before', () async {
    canCompare = hasDates = false;
    followed = [Show(id: 'MPSP1', name: 'Vidéo')];
    feeds['MPSP1'] = [1, 2];
    final PodcastNews news = await open();
    await news.refresh();
    expect(ids(news), isEmpty);
    feeds['MPSP1'] = [0, 1, 2];
    now = now.add(const Duration(hours: 5));
    await news.refresh();
    expect(ids(news), ['MPSP1_0']);
    now = now.add(const Duration(days: 2));
    await news.refresh();
    expect(news.latest().single.$1.date, DateTime(2026, 12, 23, 17));
  });
}
