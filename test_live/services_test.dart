/// Asks the real services what the app asks them, to know what they changed:
///
///     flutter test test_live
///
/// Not part of `flutter test`: it needs a network, and fails with the services.
library;

import 'package:alchemy/api/deezer_import.dart';
import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/lyrics_finder.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:alchemy/api/podcasts.dart';
import 'package:alchemy/api/youtube_music.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final http.Client client = http.Client();
  final YouTubeMusic music = YouTubeMusic(client,
      language: () => 'fr', country: () => 'FR');
  final Podcasts podcasts = Podcasts(client, country: () => 'FR');

  // ignore: avoid_print
  void tell(String what) => print('    $what');
  String line(Track t) =>
      '${t.title} | ${t.artistString} | ${t.album?.title} | ${t.duration.inSeconds} s | ${t.id}';

  void check(String name, Future<void> Function() body) =>
      test(name, body, timeout: const Timeout(Duration(seconds: 60)));

  check('search: songs', () async {
    final List<Track> found =
        (await music.search('daft punk', filter: MusicFilter.songs))
            .cast<Track>();
    tell('${found.length} : ${line(found.first)}');
    expect(found.length, greaterThan(5));
    expect(found.first.duration, greaterThan(Duration.zero));
    expect(found.first.artists, isNotEmpty);
    expect(found.first.album?.id, startsWith('MPRE'));
    expect(found.first.image?.full, startsWith('https://'));
  });

  for (final MusicFilter filter in [
    MusicFilter.albums,
    MusicFilter.artists,
    MusicFilter.playlists,
  ]) {
    check('search: ${filter.name}', () async {
      final List<Object> found =
          await music.search('daft punk', filter: filter);
      tell('${found.length} ${found.firstOrNull.runtimeType}');
      expect(found.length, greaterThan(3));
    });
  }

  check('search: everything', () async {
    final List<Object> found = await music.search('daft punk');
    tell('${{for (final Object i in found) i.runtimeType}}');
    expect(found.whereType<Track>(), isNotEmpty);
    expect(found.whereType<Artist>(), isNotEmpty);
  });

  check('suggestions', () async {
    final List<String> found = await music.suggestions('daft p');
    tell(found.take(4).join(', '));
    expect(found, isNotEmpty);
  });

  check('album, then artist', () async {
    final Album first = (await music.search('discovery daft punk',
            filter: MusicFilter.albums))
        .first as Album;
    final Album album = await music.album(first.id!);
    tell('${album.title} | ${album.artistString} | ${album.releaseDate} | '
        '${album.tracks?.length} titres');
    expect(album.tracks, isNotEmpty);
    expect(album.tracks!.first.trackNumber, 1);

    final Artist artist = await music.artist(album.artists!.first.id!);
    final List<Album> all = await music.discography(artist.id!);
    final List<Track> songs = await music.songsOf(artist.id!);
    tell('${artist.name} | ${artist.fans} | ${artist.topTracks.length} titres, '
        '${artist.albums.length} albums | tous : ${songs.length} titres, '
        '${all.length} albums');
    expect(artist.topTracks, isNotEmpty);
    expect(all.length, greaterThanOrEqualTo(artist.albums.length));
    expect(songs.length, greaterThan(artist.topTracks.length));
  });

  check('playlist of more than one page', () async {
    final List<Playlist> found =
        (await music.search('rock', filter: MusicFilter.playlists))
            .whereType<Playlist>()
            .toList();
    final Playlist long =
        found.firstWhere((p) => (p.trackCount ?? 0) > 150, orElse: () => found.first);
    final Playlist page = await music.playlist(long.id!, limit: 200);
    tell('${page.title} : ${page.tracks?.length} sur ${page.trackCount}');
    expect(page.tracks, isNotEmpty);
    if ((long.trackCount ?? 0) > 150) {
      expect(page.tracks!.length, greaterThan(100));
    }
  });

  check('mix around a track', () async {
    final List<Track> tracks = await music.radio('dQw4w9WgXcQ');
    tell('${tracks.length} : ${line(tracks.first)}');
    expect(tracks.first.id, 'dQw4w9WgXcQ');
    expect(tracks.length, greaterThan(20));
  });

  check('home', () async {
    final List<PageSection> page =
        await music.sections(BrowseTarget.home, pages: 2);
    for (final PageSection s in page) {
      tell('${s.title} : ${s.items.length} ${s.items.first.runtimeType}');
    }
    expect(page, isNotEmpty);
  });

  check('new releases and trends', () async {
    final List<PageSection> page = await music.sections(BrowseTarget.explore);
    for (final PageSection s in page) {
      tell('${s.title} : ${s.items.length} ${s.items.first.runtimeType}'
          '${s.more == null ? '' : ', suite ${s.more!.id}'}');
    }
    expect(page.any((s) => s.items.first is Album), true);
  });

  check('moods', () async {
    final List<PageSection> page =
        await music.sections(BrowseTarget.moods, language: 'en');
    final List<Mood> moods =
        page.expand((s) => s.items).whereType<Mood>().toList();
    tell(moods.map((m) => m.title).join(', '));
    expect(moods.any((m) => m.title == 'Chill'), true);
    final List<PageSection> one = await music
        .sections(moods.firstWhere((m) => m.title == 'Chill').target);
    tell(one.map((s) => '${s.title} (${s.items.length})').join(', '));
    expect(one, isNotEmpty);
  });

  check('lyrics', () async {
    final Lyrics? lyrics = await LyricsFinder(client).find(Track(
      title: 'Never Gonna Give You Up',
      artists: [Artist(name: 'Rick Astley')],
      duration: const Duration(seconds: 214),
    ));
    tell('${lyrics?.syncedLyrics?.length} lignes');
    expect(lyrics?.syncedLyrics, isNotEmpty);
  });

  check('podcasts', () async {
    final List<Show> top = await podcasts.popular(limit: 10);
    tell(top.take(3).map((s) => s.name).join(', '));
    expect(top.length, 10);
    Show? found;
    for (final Show one in top) {
      try {
        found = await podcasts.show(one.id!).last;
        break;
      } on HiddenFeed {
        tell('${one.name} : flux masqué');
      }
    }
    final Show show = found!;
    tell('${show.name} : ${show.episodes?.length} épisodes, '
        '${show.episodes?.first.title}, ${show.episodes?.first.duration}');
    expect(show.episodes, isNotEmpty);
    expect(await podcasts.search('histoire'), isNotEmpty);
  });

  check('episodes of podcasts', () async {
    final List<ShowEpisode> found = await podcasts.searchEpisodes('histoire');
    expect(found, isNotEmpty);
    final ShowEpisode first = found.first;
    expect(first.title, isNotEmpty);
    expect(first.url, startsWith('http'));
    expect(first.show!.name, isNotEmpty);
    // The same one on the page of its podcast, or its position would be lost.
    // Not for all of them: some feeds only keep their last episodes
    int same = 0;
    for (final ShowEpisode episode in found.take(5)) {
      final Show page =
          await podcasts
              .show(episode.show!.id!, known: episode.show)
              .last;
      if (page.episodes!.any((e) => e.id == episode.id)) same++;
    }
    expect(same, greaterThan(0));
  });

  check('public playlist of Deezer', () async {
    final ForeignPlaylist? playlist =
        await readDeezerLink('https://www.deezer.com/en/playlist/1313621735');
    tell('${playlist?.title} : ${playlist?.tracks.length} sur '
        '${playlist?.total}, ${playlist?.tracks.first.title}');
    expect(playlist?.tracks, isNotEmpty);
    expect(playlist!.tracks.first.artists, isNotEmpty);
  });
}
