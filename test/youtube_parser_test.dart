import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:alchemy/api/youtube_parser.dart';
import 'package:alchemy/utils/json_view.dart';
import 'package:flutter_test/flutter_test.dart';

/// See test/data/README.md
JsonView page(String name) => JsonView(jsonDecode(utf8.decode(
    gzip.decode(File('test/data/$name.json.gz').readAsBytesSync()))));

void main() {
  test('songs of a search', () {
    final List<Object> found = YouTubeParser.results(page('search_songs'));
    expect(found.length, 20);
    expect(found.every((item) => item is Track), true);
    final Track first = found.first as Track;
    expect(first.id, 'VWySSadZhXs');
    expect(first.title, 'Tijd Loopt');
    expect(first.artistString, 'Fresku, MocroManiac');
    expect(first.album?.title, 'Juice');
    expect(first.album?.id, startsWith('MPREb_'));
    expect(first.duration, const Duration(minutes: 4, seconds: 2));
    expect(first.explicit, false);
    expect((found[1] as Track).explicit, true);
    expect(first.album?.image?.full, contains('=w1000-h1000'));
    expect(first.album?.image?.thumb, contains('=w180-h180'));
  });

  test('albums of a search', () {
    final List<Album> albums = YouTubeParser.results(page('search_albums'))
        .cast<Album>()
        .toList();
    expect(albums.length, 20);
    expect(albums.first.title, 'Feel The Vibe');
    expect(albums.first.artistString, 'Axwell');
    expect(albums.first.releaseDate, '2005');
  });

  test('an album, whose rows leave out what it tells once', () {
    final Album album = YouTubeParser.album(page('album'), 'MPREb_x')!;
    expect(album.title, '17');
    expect(album.type, AlbumType.ALBUM);
    expect(album.releaseDate, '2017');
    expect(album.tracks?.length, 11);
    final Track last = album.tracks!.last;
    expect(last.trackNumber, 11);
    expect(last.artistString, 'XXXTENTACION');
    expect(last.album?.id, 'MPREb_x');
    expect(last.album?.image?.full, album.image?.full);
  });

  test('an artist', () {
    final Artist artist = YouTubeParser.artist(page('artist'), 'UCx')!;
    expect(artist.name, isNotEmpty);
    expect(artist.fans, greaterThan(1000000));
    expect(artist.topTracks, isNotEmpty);
    expect(artist.albums, isNotEmpty);
    expect(artist.albums.every((a) => a.id!.startsWith('MPRE')), true);
  });

  test('a playlist', () {
    final Playlist playlist = YouTubeParser.playlist(page('playlist'), 'PLx')!;
    expect(playlist.id, 'PLx');
    expect(playlist.title, isNotEmpty);
    expect(playlist.tracks, isNotEmpty);
    expect(playlist.tracks!.first.id, 'b6E7oplnPZE');
  });

  test('new releases, moods and trends', () {
    final List<PageSection> sections =
        YouTubeParser.sections(page('explore'));
    final PageSection moods =
        sections.firstWhere((s) => s.items.first is Mood && s.more != null);
    expect((moods.items.first as Mood).title, 'Chill');
    expect((moods.items.first as Mood).target.params, isNotEmpty);
    expect(sections.any((s) => s.items.first is Album), true);
    expect(sections.any((s) => s.items.first is Track), true);
  });

  test('a page that changed gives nothing, rather than an error', () {
    final JsonView other = JsonView({
      'contents': {'somethingElse': [1, null, {}]},
    });
    expect(YouTubeParser.results(other), isEmpty);
    expect(YouTubeParser.sections(other), isEmpty);
    expect(YouTubeParser.album(other, 'MPREb_x'), null);
    expect(YouTubeParser.artist(other, 'UCx'), null);
    expect(YouTubeParser.playlist(other, 'PLx'), null);
    expect(YouTubeParser.moreTracks(other), isEmpty);
    expect(YouTubeParser.next(other), null);
  });
}
