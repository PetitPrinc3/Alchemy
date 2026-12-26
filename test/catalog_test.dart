import 'package:alchemy/api/catalog.dart';
import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:alchemy/api/podcasts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

Track track(String id, String title, {bool isClip = false}) => Track(
  id: id,
  title: title,
  artists: [Artist(id: 'UC1', name: 'Ida')],
  duration: const Duration(minutes: 3),
  image: ImageDetails(
    fullUrl: isClip
        ? 'https://i.ytimg.com/vi/$id/hqdefault.jpg'
        : 'https://lh3.googleusercontent.com/$id=w1000-h1000',
  ),
);

/// Only what these tests ask for.
class FakePages implements MusicPages {
  final List<String> queries = [];
  List<Object> all = [];
  List<Object> songs = [];
  List<Track> queue = [];

  @override
  Future<List<Object>> search(String query, {MusicFilter? filter}) async {
    queries.add('$query ${filter?.name}');
    return filter == null ? all : songs;
  }

  @override
  Future<List<Track>> radio(String trackId, {int limit = 50}) async => queue;

  @override
  Future<Playlist> playlist(String id, {int limit = 100}) async =>
      Playlist(id: id, tracks: queue);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late FakePages pages;
  late Catalog catalog;

  setUp(() {
    pages = FakePages();
    catalog = Catalog(
      music: pages,
      podcasts: Podcasts(http.Client(), country: () => 'FR'),
    );
  });

  List<String?> ids(Iterable<Track> tracks) => [for (final t in tracks) t.id];

  test('a search shows the song rather than its clip', () async {
    pages
      ..songs = [track('s1', 'Sel'), track('s2', 'Port')]
      ..all = [
        track('v1', 'Ida - Sel (Official Video)', isClip: true),
        track('v3', 'Ida - Sel (Live)', isClip: true),
        track('s2', 'Port'),
      ];
    final SearchResults results = await catalog.search('ida sel');
    expect((results.bestResult as Track).id, 's1');
    expect(ids(results.tracks!), ['s1', 's2', 'find_c_v3']);
  });

  test('the song of a clip', () async {
    pages.songs = [track('s2', 'Port'), track('s1', 'Sel')];
    final Track video = track('v1', 'Ida - Sel [Clip officiel]', isClip: true);
    expect((await catalog.songOf(video))?.id, 's1');
    expect(pages.queries, ['Ida Sel songs']);
    pages.songs = [track('s2', 'Port')];
    expect(await catalog.songOf(video), null);
  });

  test('radios are made of songs, playlists keep their clips', () async {
    pages.queue = [
      track('v1', 'Sel', isClip: true),
      for (int i = 0; i < 24; i++) track('s$i', 'Titre $i'),
      track('v2', 'Port', isClip: true),
    ];
    // What was asked for stays first, and what it is
    expect(ids(await catalog.radio('v1')).take(2).toList(), ['v1', 's0']);
    expect(ids(await catalog.radio('v1')).last, 'find_c_v2');
    pages.queue.add(track('s24', 'Titre 24'));
    expect(ids(await catalog.radio('v1')).length, 26);
    expect(ids(await catalog.radio('v1')).contains('find_c_v2'), false);
    final Playlist playlist = await catalog.playlist('PL1');
    expect(ids(playlist.tracks!).first, 'find_c_v1');
    expect(playlist.tracks!.length, 27);
  });
}
