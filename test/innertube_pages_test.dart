import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/innertube_pages.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:alchemy/api/youtube_parser.dart';
import 'package:alchemy/utils/json_view.dart';
import 'package:alchemy_music/alchemy_music.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// See test/data/README.md
Object read(String name) => jsonDecode(utf8.decode(
    gzip.decode(File('test/data/$name.json.gz').readAsBytesSync()))) as Object;

void main() {
  late List<(String, Map<String, Object?>)> asked;
  late Object Function(String page, Map<String, Object?> about) answer;
  late InnerTubePages pages;

  setUp(() {
    asked = [];
    pages = InnerTubePages(
      language: () => 'fr',
      country: () => 'BE',
      request: (page, about) async {
        asked.add((page, about));
        return answer(page, about);
      },
    );
  });

  String tell(Track t) => '${t.id} ${t.title} | ${t.artistString} | '
      '${t.album?.title} | ${t.duration.inSeconds} | ${t.explicit}';

  test('both readers find the same songs', () async {
    answer = (_, _) => read('innertube/search_songs');
    final List<Object> found =
        await pages.search('fresku', filter: MusicFilter.songs);
    expect(asked.single.$1, 'search');
    expect(asked.single.$2, {
      'language': 'fr', 'country': 'BE', //
      'query': 'fresku', 'filter': 'songs',
    });
    expect(
      found.cast<Track>().map(tell).toList(),
      YouTubeParser.results(JsonView(read('search_songs')))
          .cast<Track>()
          .map(tell)
          .toList(),
    );
    final Track first = found.first as Track;
    expect(first.image?.full, contains('=w1000-h1000'));
    expect(first.image?.thumb, contains('=w180-h180'));
  });

  test('both readers find the same albums', () async {
    answer = (_, _) => read('innertube/search_albums');
    String tell(Album a) =>
        '${a.id} ${a.title} | ${a.artistString} | ${a.releaseDate}';
    expect(
      (await pages.search('axwell', filter: MusicFilter.albums))
          .cast<Album>()
          .map(tell)
          .toList(),
      YouTubeParser.results(JsonView(read('search_albums')))
          .cast<Album>()
          .map(tell)
          .toList(),
    );
  });

  test('both readers find the same album', () async {
    answer = (_, _) => read('innertube/album');
    final Album album = await pages.album('MPREb_x');
    final Album other =
        YouTubeParser.album(JsonView(read('album')), 'MPREb_x')!;
    expect(album.title, other.title);
    expect(album.artistString, other.artistString);
    expect(album.releaseDate, other.releaseDate);
    expect(album.type, other.type);
    expect(album.tracks!.map(tell).toList(), other.tracks!.map(tell).toList());
    expect(album.tracks!.last.trackNumber, other.tracks!.last.trackNumber);
    expect(album.tracks!.last.album?.image?.full, album.image?.full);
  });

  test('an artist', () async {
    answer = (_, _) => read('innertube/artist');
    final Artist artist = await pages.artist('UCx');
    final Artist other =
        YouTubeParser.artist(JsonView(read('artist')), 'UCx')!;
    expect(artist.name, other.name);
    expect(artist.fans, other.fans);
    expect(artist.biography?.full, other.biography?.full);
    expect(artist.topTracks.map((t) => t.id).toList(),
        other.topTracks.map((t) => t.id).toList());
    expect(artist.albums.map((a) => '${a.id} ${a.type}').toList(),
        other.albums.map((a) => '${a.id} ${a.type}').toList());
    expect(artist.relatedArtists?.length, other.relatedArtists?.length);
  });

  test('all the albums and all the songs of an artist', () async {
    answer = (page, about) => switch (page) {
          'artist' => read('innertube/artist'),
          'playlist' => read('innertube/playlist'),
          _ => [
              {
                'title': null,
                'items': [
                  {
                    'type': 'album', 'id': 'MPREb_${about['params']}', //
                    'title': 'More', 'artists': <Object>[], 'year': 1999,
                  },
                ],
              },
            ],
        };
    final List<Album> albums = await pages.discography('UCx');
    // Two pages: albums, then singles
    expect(asked.where((a) => a.$1 == 'sections').length, 2);
    expect(asked.last.$2['whole'], true);
    expect(albums.length, 22);
    expect(albums.last.releaseDate, '1999');
    expect(albums.last.artistString, isNotEmpty);

    asked.clear();
    final List<Track> songs = await pages.songsOf('UCx', limit: 100);
    expect(asked.last.$2['id'], startsWith('OLAK5uy_'));
    expect(songs.length, 100);
  });

  test('a playlist tells how many tracks it has', () async {
    answer = (_, _) => read('innertube/playlist');
    final Playlist playlist = await pages.playlist('PLx');
    expect(playlist.id, 'PLx');
    expect(playlist.tracks!.length, 100);
    expect(playlist.trackCount, 101);
    expect(playlist.user?.name, 'YouTube Music');
    expect(playlist.duration! > const Duration(hours: 5), true);
  });

  test('new releases, moods and trends', () async {
    answer = (_, _) => read('innertube/explore');
    final List<PageSection> sections =
        await pages.sections(BrowseTarget.explore, language: 'en');
    expect(asked.single.$2['language'], 'en');
    final PageSection moods =
        sections.firstWhere((s) => s.items.first is Mood && s.more != null);
    expect((moods.items.first as Mood).title, 'Chill');
    expect((moods.items.first as Mood).target.params, isNotEmpty);
    expect(sections.any((s) => s.items.first is Album), true);
    expect(sections.any((s) => s.items.first is Track), true);
    expect(sections.every((s) => s.items.isNotEmpty), true);
  });

  test('no network is not a page that changed', () async {
    Future<Object?> failureOf(MusicFailure failure) async {
      answer = (_, _) => throw MusicPageException(failure, '');
      try {
        await pages.album('MPREb_x');
        return null;
      } catch (e) {
        return e;
      }
    }

    expect(await failureOf(MusicFailure.network), isA<http.ClientException>());
    expect(await failureOf(MusicFailure.changed), isA<YouTubeException>());
    expect(await failureOf(MusicFailure.empty), isA<YouTubeException>());
  });
}
