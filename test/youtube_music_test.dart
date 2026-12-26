import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:alchemy/api/podcasts.dart';
import 'package:alchemy/api/youtube_music.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<int> _page(String name) =>
    gzip.decode(File('test/data/$name.json.gz').readAsBytesSync());

void main() {
  late List<Map<String, dynamic>> asked;
  late http.Response Function(http.Request request) answer;
  late YouTubeMusic music;

  setUp(() {
    asked = [];
    music = YouTubeMusic(
      MockClient((request) async {
        asked.add({
          'path': request.url.path,
          'visitor': request.headers['X-Goog-Visitor-Id'],
          ...jsonDecode(request.body) as Map<String, dynamic>,
        });
        return answer(request);
      }),
      language: () => 'fr',
      country: () => 'BE',
    );
  });

  test('asks in the language and for the country of the user', () async {
    answer = (_) => http.Response.bytes(_page('search_songs'), 200);
    final List<Object> found =
        await music.search('fresku', filter: MusicFilter.songs);
    expect(found.length, 20);
    final Map<String, dynamic> client = asked.single['context']['client'];
    expect(asked.single['path'], '/youtubei/v1/search');
    expect(asked.single['query'], 'fresku');
    expect(asked.single['params'], isNotEmpty);
    expect(client['clientName'], 'WEB_REMIX');
    expect(client['hl'], 'fr');
    expect(client['gl'], 'BE');
  });

  test('keeps the visitor that the first answer gives', () async {
    answer = (_) => http.Response(
        jsonEncode({'responseContext': {'visitorData': 'v1'}}), 200);
    await music.search('a');
    await music.search('b');
    expect(asked.map((a) => a['visitor']).toList(), [null, 'v1']);
  });

  test('a refusal is an error, not an empty page', () async {
    answer = (_) => http.Response('', 403);
    Object? error;
    try {
      await music.search('a');
    } catch (e) {
      error = e;
    }
    expect(error, isA<YouTubeException>());
  });

  test('a page without its content is an error', () async {
    answer = (_) => http.Response('{}', 200);
    for (final Future<Object> Function() ask in [
      () => music.album('MPREb_1'),
      () => music.artist('UC1'),
      () => music.playlist('PL1'),
    ]) {
      Object? error;
      try {
        await ask();
      } catch (e) {
        error = e;
      }
      expect(error, isA<YouTubeException>());
    }
  });

  test('a playlist asks for no more than what is wanted', () async {
    answer = (_) => http.Response.bytes(_page('playlist'), 200);
    final Playlist playlist = await music.playlist('PLx');
    expect(asked.first['browseId'], 'VLPLx');
    // The same page again and again does not go on forever
    expect(asked.length < 3, true);
    expect(playlist.trackCount, 19);
    expect(playlist.duration! > const Duration(minutes: 60), true);
  });

  test('podcasts: found on the directory, read from their feed', () async {
    final List<String> hosts = [];
    final Podcasts podcasts = Podcasts(
      MockClient((request) async {
        hosts.add(request.url.host);
        return request.url.host == 'itunes.apple.com'
            ? http.Response(
                jsonEncode({
                  'results': [
                    {
                      'collectionId': 7,
                      'collectionName': 'Ondes',
                      'artistName': 'Anouk',
                      'feedUrl': 'https://pod.example/feed',
                      'artworkUrl600':
                          'https://is1-ssl.mzstatic.com/image/thumb/a/600x600bb.jpg',
                    },
                    {'collectionId': 8, 'collectionName': 'No feed'},
                  ]
                }),
                200)
            : http.Response(
                '<rss><channel><title>Ondes</title><item><title>One</title>'
                '<guid>1</guid><enclosure url="https://pod.example/1.mp3"/>'
                '</item></channel></rss>',
                200);
      }),
      country: () => 'FR',
    );
    final Show found = (await podcasts.search('ondes')).single;
    expect(found.id, 'pod_7');
    expect(found.image?.thumb, endsWith('/180x180bb.jpg'));
    final Show show = await podcasts.show('pod_7', known: found).last;
    expect(show.episodes!.single.title, 'One');
    expect(show.episodes!.single.id, startsWith('ep_'));
    expect(show.episodes!.single.url, 'https://pod.example/1.mp3');
    // The feed was known: no need to look for it again
    expect(hosts, ['itunes.apple.com', 'pod.example']);
    await podcasts.show('pod_7').last;
    expect(hosts.length, 4);
  });
}
