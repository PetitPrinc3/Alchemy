import 'dart:convert';

import 'package:alchemy/exports/spotify_page.dart';
import 'package:flutter_test/flutter_test.dart';

String page(Map<String, dynamic> entity) => '''
<!DOCTYPE html><html><head><title>Spotify</title></head><body><div id="__next">
</div><script id="__NEXT_DATA__" type="application/json">${jsonEncode({
      'props': {
        'pageProps': {
          'state': {
            'data': {'entity': entity}
          }
        }
      }
    })}</script></body></html>''';

void main() {
  test('reads every kind of link', () {
    for (final (String link, String? uri) in [
      ('https://open.spotify.com/track/4PTG3Z6?si=a1', 'spotify:track:4PTG3Z6'),
      ('https://open.spotify.com/intl-fr/album/4aawyAB', 'spotify:album:4aawyAB'),
      ('https://open.spotify.com/user/me/playlist/37i9/', 'spotify:playlist:37i9'),
      ('https://open.spotify.com/embed/track/4PTG', 'spotify:track:4PTG'),
      (' spotify:track:4PTG ', 'spotify:track:4PTG'),
      ('https://open.spotify.com/', null),
      ('https://www.deezer.com/fr/track/3135556', null),
      ('https://open.spotify.com.evil.com/track/1', null),
      ('halo', null),
      ('', null),
    ]) {
      expect(spotifyUriOf(link), uri, reason: link);
    }
  });

  test('reads a track', () {
    final SpotifyPage track = SpotifyPage.parse(page({
      'type': 'track',
      'name': 'Never Gonna Give You Up',
      'title': 'Never Gonna Give You Up',
      'artists': [
        {'name': 'Rick Astley', 'uri': 'spotify:artist:0gxy'}
      ],
      'duration': 213573,
    }));
    expect(track.main.title, 'Never Gonna Give You Up');
    expect(track.main.artists, ['Rick Astley']);
    expect(track.main.duration, const Duration(milliseconds: 213573));
    expect(track.tracks, isEmpty);
  });

  test('reads a playlist, without its podcasts', () {
    final SpotifyPage playlist = SpotifyPage.parse(page({
      'type': 'playlist',
      'name': 'Été <3 & "co"',
      'subtitle': 'Someone',
      'trackList': [
        {
          'uri': 'spotify:track:1',
          'title': 'Global Warming (feat. Sensato)',
          'subtitle': 'Pitbull,\u00a0Sensato',
          'duration': 85400,
        },
        {'uri': 'spotify:episode:2', 'title': 'Talk', 'subtitle': 'Radio'},
      ],
    }));
    expect(playlist.main.title, 'Été <3 & "co"');
    expect(playlist.tracks.single.artists, ['Pitbull', 'Sensato']);
    expect(playlist.tracks.single.title, 'Global Warming (feat. Sensato)');
  });

  test('says so when the page is not what it was', () {
    for (final String html in [
      '',
      '<html><body>Not found</body></html>',
      '<script id="__NEXT_DATA__">{"props":{"pageProps":{"status":404}}}</script>',
    ]) {
      expect(() => SpotifyPage.parse(html), throwsA(isA<FormatException>()));
    }
  });
}
