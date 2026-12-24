import 'dart:convert';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/episode_alerts.dart';
import 'package:alchemy/api/podcasts.dart';
import 'package:alchemy/utils/rss_feed.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all of them, or only some', () {
    EpisodeAlerts alerts = const EpisodeAlerts();
    expect(alerts.isOn('a'), false);
    alerts = alerts.set('a', true).set('b', true).set('b', false);
    expect([for (final id in ['a', 'b', 'c']) alerts.isOn(id)],
        [true, false, false]);
    alerts = alerts.setAll(true);
    expect([for (final id in ['a', 'b', 'c']) alerts.isOn(id)],
        [true, true, true]);
    alerts = alerts.set('b', false).set('a', true);
    expect([for (final id in ['a', 'b', 'c']) alerts.isOn(id)],
        [true, false, true]);
    expect(alerts.isOn(null), false);

    final EpisodeAlerts read = EpisodeAlerts.fromJson(
        jsonDecode(jsonEncode(alerts.copyWith(hours: 6, onWifi: true)))
            as Map<String, dynamic>);
    expect((read.all, read.hours, read.onWifi, read.isOn('b'), read.isOn('c')),
        (true, 6, true, false, true));
  });

  test('asks Android for the chosen ones, after what was seen', () {
    final Map<String, Object?> request =
        const EpisodeAlerts(all: true, exceptions: {'pod_2'}).request(
      [
        Show(id: 'pod_1', name: 'One', feed: 'https://1'),
        Show(id: 'pod_2', name: 'Two', feed: 'https://2'),
        Show(id: 'pod_3', name: 'New', feed: 'https://3'),
        Show(id: 'find_s_1', name: 'Not found yet'),
      ],
      latestOf: (id) => [
        if (id == 'pod_1') ...[
          ShowEpisode(id: 'a', date: DateTime.fromMillisecondsSinceEpoch(5)),
          ShowEpisode(id: 'b', date: DateTime.fromMillisecondsSinceEpoch(9)),
          ShowEpisode(id: 'c'),
        ],
      ],
      agent: 'x',
    );
    expect(
        [for (final s in request['shows']! as List) (s['id'], s['last'])],
        [('pod_1', 9), ('pod_3', 0)]);
    jsonEncode(request);
  });

  // The same values as in `FeedReader.java`: the notification of an episode
  // plays the one that the app knows
  test('Android names and dates the episodes in the same way', () {
    expect(Podcasts.episodeId('pod_1', 'g5'), 'ep_68a40fdbcaa4614b1a6d');
    for (final (String text, int? date) in [
      ('Wed, 18 Dec 2026 05:00:00 +0100', 1797566400000),
      ('6 Dec 2026 22:30 GMT', 1796596200000),
      ('2026-12-09T06:00:00Z', 1796796000000),
      ('Mon, 01 Sept 2025 05:00:00 -0730', 1756729800000),
      ('nothing', null),
    ]) {
      expect(RssEpisode.parseDate(text)?.millisecondsSinceEpoch, date,
          reason: text);
    }
  });
}
