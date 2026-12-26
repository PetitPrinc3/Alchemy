import 'dart:convert';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/podcast_news.dart';
import 'package:alchemy/api/podcasts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  // The first episode first, as some do
  final String feed = '''
<?xml version="1.0"?><rss><channel><title>Grand Angle</title>
${[
    for (int day = 1; day <= 9; day++) '<item><title>Day $day</title>'
        '<guid>g$day</guid><pubDate>0$day Dec 2026 06:00:00 +0000</pubDate>'
        '<enclosure url="https://pod.example/$day.mp3" type="audio/mpeg"/>'
        '</item>',
  ].join('\n')}
</channel></rss>''';

  test('only the last episodes, and nothing when the feed did not change',
      () async {
    final List<Map<String, String>> asked = [];
    final Podcasts podcasts = Podcasts(
      MockClient((request) async {
        asked.add(request.headers);
        return request.headers['If-None-Match'] == '"v1"'
            ? http.Response('', 304)
            : http.Response(feed, 200, headers: {
                'etag': '"v1"',
                'last-modified': 'Wed, 09 Dec 2026 06:00:00 GMT',
              });
      }),
      country: () => 'FR',
    );
    final Show show = Show(id: 'pod_1', name: 'x', feed: 'https://pod.example');
    final FeedNews news = (await podcasts.news(show))!;
    expect([for (final ShowEpisode e in news.episodes) e.title],
        ['Day 9', 'Day 8', 'Day 7', 'Day 6', 'Day 5']);
    expect(news.episodes.first.date, DateTime.utc(2026, 12, 9, 6));
    expect(asked.single.containsKey('If-None-Match'), false);

    // The same episode has the same position on the page of the podcast
    final Show page = await podcasts.show('pod_1', known: show).last;
    expect(page.episodes!.any((e) => e.id == news.episodes.first.id), true);

    expect(
        await podcasts.news(show, etag: news.etag, modified: news.modified),
        null);
    expect(asked.last['If-Modified-Since'], 'Wed, 09 Dec 2026 06:00:00 GMT');
  });

  test('finds episodes, as their feed calls them', () async {
    late Uri asked;
    final Podcasts podcasts = Podcasts(
      MockClient((request) async {
        asked = request.url;
        Map<String, Object?> item(String guid, {String type = 'audio'}) => {
              'wrapperType': 'podcastEpisode',
              'kind': 'podcast-episode',
              'collectionId': 1,
              'collectionName': 'Grand Angle',
              'feedUrl': 'https://pod.example',
              'trackId': 1000,
              'trackName': 'Day 9',
              'episodeGuid': guid,
              'episodeUrl': 'https://pod.example/9.mp3',
              'episodeContentType': type,
              'trackTimeMillis': 2820000,
              'releaseDate': '2026-12-09T06:00:00Z',
              'description': '<p>Une <b>heure</b></p>',
              'contentAdvisoryRating': 'Explicit',
              'artworkUrl600': 'https://img.example/600x600bb.jpg',
            };
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'resultCount': 4,
            'results': [
              item('g9 '),
              item('v', type: 'video'),
              // Some only tell this much
              {
                'collectionId': 2,
                'episodeUrl': 'https://b.example/1.mp3',
                'trackName': 'Sans rien',
              },
              {'wrapperType': 'track', 'collectionName': 'A podcast'},
            ],
          })),
          200,
        );
      }),
      country: () => 'FR',
    );
    final List<ShowEpisode> found = await podcasts.searchEpisodes('été & mer');
    expect(asked.queryParameters, {
      'media': 'podcast',
      'entity': 'podcastEpisode',
      'term': 'été & mer',
      'country': 'FR',
      'limit': '25',
    });
    expect([for (final ShowEpisode e in found) e.title], ['Day 9', 'Sans rien']);
    final ShowEpisode first = found.first;
    // The position in it and its download are the ones of its page
    expect(first.id, Podcasts.episodeId('pod_1', 'g9'));
    expect(first.duration, const Duration(minutes: 47));
    expect(first.description, 'Une heure');
    expect(first.isExplicit, true);
    expect(first.show!.id, 'pod_1');
    expect(first.show!.name, 'Grand Angle');
    expect(first.show!.feed, 'https://pod.example');
    expect(first.date, DateTime.utc(2026, 12, 9, 6));
    // Survives the recent searches
    final ShowEpisode saved = ShowEpisode.fromJson(
        jsonDecode(jsonEncode(first)) as Map<String, dynamic>);
    expect(saved.show!.name, 'Grand Angle');
    expect(saved.url, first.url);
  });
}
