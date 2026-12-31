import 'dart:convert';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/episode_alerts.dart';
import 'package:alchemy/api/music_links.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:alchemy/api/podcasts.dart';
import 'package:alchemy/api/youtube_podcasts.dart';
import 'package:alchemy/utils/json_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';

Map<String, Object?> podcast(String id, String title, String author) => {
  'type': 'podcast',
  'id': 'MPSP$id',
  'title': title,
  'author': author,
  'image': 'https://yt3.googleusercontent.com/$id=w226-h226',
};

Map<String, Object?> episode(
  String id,
  String title, {
  String? subtitle,
  String? length,
}) => {
  'type': 'episode',
  'id': id,
  'title': title,
  'author': 'Cybernation',
  'podcast': 'MPSPcyber',
  'image': 'https://i.ytimg.com/vi/$id/sddefault.jpg',
  'subtitle': subtitle,
  'length': length,
};

void main() {
  final DateTime now = DateTime(2026, 12, 24, 10);
  setUp(initializeDateFormatting);

  group('what YouTube writes', () {
    test('lengths', () {
      for (final (String text, int seconds) in [
        ('27 min', 27 * 60), ('10 min 11 sec', 611), ('1 h 2 min', 3720), //
        ('1 hr 2 min', 3720), ('1 Std. 5 Min.', 3900), ('45 s', 45),
      ]) {
        expect(readLength(text)?.inSeconds, seconds, reason: text);
      }
      for (final String? text in [null, '', '3 j', '4,3 k vues', 'bientôt']) {
        expect(readLength(text), null, reason: text);
      }
    });

    test('dates', () {
      for (final (String text, String language, DateTime? date) in [
        ('3d ago', 'en', DateTime(2026, 12, 21, 10)),
        ('il y a 3 j', 'fr', DateTime(2026, 12, 21, 10)),
        ('il y a 2 sem.', 'fr', DateTime(2026, 12, 10, 10)),
        ('vor 5 Std.', 'de', DateTime(2026, 12, 24, 5)),
        ('Dec 1', 'en', DateTime(2026, 12)),
        ('1 déc.', 'fr', DateTime(2026, 12)),
        ('30 déc.', 'fr', DateTime(2025, 12, 30)),
        ('12 oct. 2025', 'fr', DateTime(2025, 10, 12)),
        ('Oct 12, 2025', 'en', DateTime(2025, 10, 12)),
        ('4.3K views', 'en', null),
        ('', 'fr', null),
        ('Dec 1', 'xx', null),
      ]) {
        expect(readDate(text, now, language), date, reason: '$text ($language)');
      }
    });
  });

  // ---- YouTube, then the others ----

  late List<String> asked;
  late Map<String, Object?> Function(String page, Map<String, Object?> about)
  answer;
  late List<String> atApple;
  late Map<String, Object?> Function(Uri address) apple;
  late Podcasts podcasts;

  Object? answers(String page, Map<String, Object?> about, String? language) {
    asked.add('$page ${about['filter'] ?? about['id']}'
        '${about['limit'] == null ? '' : ' ${about['limit']}'}');
    return answer(page, about)['it'];
  }

  setUp(() {
    asked = [];
    atApple = [];
    answer = (_, _) => {'it': <Object>[]};
    apple = (_) => {'results': <Object>[]};
    podcasts = Podcasts(
      MockClient((request) async {
        atApple.add('${request.url.host}${request.url.path}');
        return http.Response.bytes(
            utf8.encode(jsonEncode(apple(request.url))), 200);
      }),
      country: () => 'FR',
      language: () => 'fr',
      youtube: YouTubePodcasts(
        (page, about, {language}) async =>
            JsonView(answers(page, about, language)),
        language: () => 'fr',
        now: () => now,
      ),
    );
  });

  final Map<String, Object?> cyber = podcast('cyber', 'Cybernation', 'France Inter');

  test('all that is said about an episode has its own page', () async {
    answer = (page, about) => {
      'it': {'id': about['id'], 'description': ' Début.\n\nFin. '},
    };
    expect(await podcasts.youtube!.notes('abc'), 'Début.\n\nFin.');
    expect(asked, ['episode abc']);
    answer = (_, _) => {'it': {'id': 'abc', 'description': null}};
    expect(await podcasts.youtube!.notes('abc'), null);
  });

  test('a search asks YouTube, and nobody else', () async {
    answer = (_, _) => {
      'it': [cyber, podcast('b', 'CyberNation Podcast', 'Cyb3rian')],
    };
    for (final String query in ['cybernation', 'cybernation france inter']) {
      final List<Show> found = await podcasts.search(query);
      expect([for (final Show s in found) '${s.id} ${s.authors}'],
          ['MPSPcyber France Inter', 'MPSPb Cyb3rian']);
    }
    expect(atApple, isEmpty);
    expect(asked, ['search podcasts', 'search podcasts']);
  });

  test('Apple when YouTube does not have it, or does not answer', () async {
    apple = (_) => {
      'results': [
        {'collectionId': 1, 'collectionName': 'Grand Angle', 'feedUrl': 'https://a'},
        {'collectionId': 2, 'collectionName': 'Caché'},
        {'collectionId': 3, 'collectionName': 'Autre', 'feedUrl': 'https://c'},
      ],
    };
    answer = (_, _) => {
      'it': [podcast('x', 'Autre', 'Olga')],
    };
    expect([for (final Show s in await podcasts.search('grand angle')) s.id],
        ['MPSPx', 'pod_1']);
    answer = (_, _) => throw const YouTubeException('changed');
    expect([for (final Show s in await podcasts.search('grand angle')) s.id],
        ['pod_1', 'pod_3']);
  });

  test('a page: the last episodes, then all of them', () async {
    answer = (page, about) => {
      'it': {
        ...cyber,
        'description': 'Hackeurs, espions…',
        'isWhole': about['limit'] != 1,
        'episodes': [
          episode('bbbbbbbbbbb', 'Épisode 2',
              subtitle: '4,3 k vues • il y a 3 j', length: '31 min'),
          if (about['limit'] != 1)
            episode('aaaaaaaaaaa', 'Épisode 1', subtitle: '1 déc.'),
        ],
      },
    };
    final List<Show> pages = await podcasts.show('MPSPcyber').toList();
    expect([for (final Show p in pages) p.episodes!.length], [1, 2]);
    final Show show = pages.last;
    expect(show.description, 'Hackeurs, espions…');
    final ShowEpisode last = show.episodes!.first;
    expect(last.id, 'ep_yt_bbbbbbbbbbb');
    expect(YouTubePodcasts.videoOf(last.url), 'bbbbbbbbbbb');
    expect(last.duration, const Duration(minutes: 31));
    expect(last.date, DateTime(2026, 12, 21, 10));
    expect(last.image?.full, show.image?.full);
    expect(show.episodes!.last.publishedDate, '1 déc.');
    expect(YouTubePodcasts.videoOf('https://pod.example/1.mp3'), null);

    // Known already: only the first ones are asked for again
    asked.clear();
    show.episodes!.add(ShowEpisode(id: 'ep_yt_old'));
    final List<Show> again =
        await podcasts.show('MPSPcyber', known: show).toList();
    expect([for (final ShowEpisode e in again.single.episodes!) e.id],
        ['ep_yt_bbbbbbbbbbb', 'ep_yt_aaaaaaaaaaa', 'ep_yt_old']);
    expect(asked, ['podcast MPSPcyber 1']);
  });

  test('a podcast that hides its feed is opened on YouTube', () async {
    apple = (_) => {
      'results': [
        {
          'collectionId': 5,
          'collectionName': 'Cybernation',
          'artistName': 'France Inter',
        },
      ],
    };
    answer = (page, _) => page == 'search'
        ? {
            'it': [podcast('fake', 'Cybernation', 'Somebody'), cyber],
          }
        : {
            'it': {...cyber, 'isWhole': true, 'episodes': [episode('a', '1')]},
          };
    final Show show = await podcasts.show('pod_5').last;
    expect(show.id, 'MPSPcyber');
    expect(show.episodes, hasLength(1));
  });

  test('popular ones, from the page of YouTube', () async {
    answer = (page, about) => {
      'it': page == 'chips'
          ? [
              {'type': 'link', 'title': 'Energize', 'params': 'e'},
              {'type': 'link', 'title': 'Podcasts', 'params': 'p'},
            ]
          : [
              {
                'title': 'À écouter',
                'items': [cyber, {'type': 'song', 'id': 'x'}, cyber],
              },
            ],
    };
    expect([for (final Show s in await podcasts.popular()) s.name],
        ['Cybernation']);
    expect(atApple, isEmpty);
  });

  test('the address of a feed, or of a page that tells it', () async {
    const String feed = '<?xml version="1.0"?><rss><channel>'
        '<title>Grand Angle</title><item><title>Un</title><guid>1</guid>'
        '<enclosure url="https://pod.example/1.mp3" type="audio/mpeg"/></item>'
        '</channel></rss>';
    final Podcasts podcasts = Podcasts(
      MockClient((request) async => switch (request.url.path) {
        '/feed' => http.Response(feed, 200),
        '/page' => http.Response(
            '<html><link rel="icon" href="/i"><link rel="alternate" '
            'type="application/rss+xml" href="/feed?a=1&amp;b=2"></html>',
            200),
        '/loop' => http.Response(
            '<link type="application/rss+xml" href="/loop">', 200),
        '/none' => http.Response('<html></html>', 200),
        _ => http.Response('', 404),
      }),
      country: () => 'FR',
    );
    final Show? show = await podcasts.at('https://pod.example/feed');
    expect(show?.name, 'Grand Angle');
    expect(show?.id, startsWith('pod_at_'));
    expect(show?.episodes?.single.url, 'https://pod.example/1.mp3');
    expect(linkTo(show!), 'https://pod.example/feed');
    expect((await podcasts.at('https://pod.example/page'))?.feed,
        'https://pod.example/feed?a=1&b=2');
    for (final String link in ['loop', 'none', 'gone']) {
      expect(await podcasts.at('https://pod.example/$link'), null);
    }
    expect(await podcasts.at('halo'), null);
  });

  test('its links, and its notifications', () {
    final Show show = Show(id: 'MPSPPLabc', name: 'Cybernation');
    expect(readYouTubeLink(linkTo(show))?.type, LinkType.SHOW);
    expect(readYouTubeLink(linkTo(show))?.id, 'MPSPPLabc');
    final Object? asked = const EpisodeAlerts(all: true).request(
      [show, Show(id: 'pod_1', feed: 'https://a'), Show(id: 'find_s_1')],
      latestOf: (id) => [ShowEpisode(id: 'ep_yt_1')],
      agent: 'a',
    )['shows'];
    expect(asked, [
      {
        'id': 'MPSPPLabc', 'name': 'Cybernation', 'image': '', 'last': 0, //
        'feed': 'https://www.youtube.com/playlist?list=PLabc',
        'seen': ['ep_yt_1'],
      },
      {'id': 'pod_1', 'name': '', 'image': '', 'last': 0, 'feed': 'https://a'},
    ]);
  });
}
