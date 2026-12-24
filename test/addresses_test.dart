import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/lyrics_finder.dart';
import 'package:alchemy/api/music_links.dart';
import 'package:alchemy/utils/cover_url.dart';
import 'package:alchemy/utils/export_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('covers', () {
    const String google = 'https://lh3.googleusercontent.com/AbC-1';
    const String apple =
        'https://is1-ssl.mzstatic.com/image/thumb/a/b/mza_1.jpg';

    test('any size', () {
      expect(CoverUrl.sized('$google=w544-h544-l90-rj', 180),
          '$google=w180-h180-l90-rj');
      expect(CoverUrl.sized('$google=s576', 180), '$google=s180');
      expect(CoverUrl.sized('$apple/600x600bb.jpg', 180),
          '$apple/180x180bb.jpg');
      expect(CoverUrl.sized('https://cdn.example/cover.jpg', 180),
          'https://cdn.example/cover.jpg');
    });

    test('one name whatever the size', () {
      expect(CoverUrl.keyOf('$google=w544-h544-l90-rj'),
          CoverUrl.keyOf('$google=w180-h180-l90-rj'));
      expect(CoverUrl.keyOf('$apple/600x600bb.jpg'),
          CoverUrl.keyOf('$apple/180x180bb.jpg'));
      expect(CoverUrl.keyOf('https://i.ytimg.com/vi/dQw4w9WgXcQ/hq.jpg?a=1'),
          'vi_dQw4w9WgXcQ');
      expect(
          CoverUrl.keyOf('$google=s1') == CoverUrl.keyOf('${google}2=s1'), false);
    });
  });

  group('links', () {
    test('of YouTube', () {
      for (final (String link, LinkType type, String id) in [
        ('https://music.youtube.com/watch?v=dQw4w9WgXcQ&si=x', LinkType.TRACK, 'dQw4w9WgXcQ'),
        ('https://youtu.be/dQw4w9WgXcQ?t=3', LinkType.TRACK, 'dQw4w9WgXcQ'),
        ('https://www.youtube.com/shorts/dQw4w9WgXcQ', LinkType.TRACK, 'dQw4w9WgXcQ'),
        ('https://music.youtube.com/playlist?list=PLabc', LinkType.PLAYLIST, 'PLabc'),
        ('https://music.youtube.com/browse/MPREb_1', LinkType.ALBUM, 'MPREb_1'),
        ('https://music.youtube.com/browse/VLPLabc', LinkType.PLAYLIST, 'PLabc'),
        ('https://music.youtube.com/channel/UCabc', LinkType.ARTIST, 'UCabc'),
      ]) {
        final MusicLink? read = readYouTubeLink(link);
        expect(read?.type, type, reason: link);
        expect(read?.id, id, reason: link);
      }
      for (final String link in [
        'https://www.youtube.com/', 'https://youtube.com.evil.com/watch?v=1', //
        'https://www.deezer.com/fr/track/1', 'halo', '',
      ]) {
        expect(readYouTubeLink(link), null, reason: link);
      }
    });

    test('reads the links of Apple Podcasts', () {
      for (final (String link, String? id) in [
        ('https://podcasts.apple.com/fr/podcast/grand-angle/id123', 'pod_123'),
        (
          'https://podcasts.apple.com/fr/podcast/a-b/id123?i=1000456&l=en',
          'pod_123'
        ),
        ('https://podcasts.apple.com/podcast/id123', 'pod_123'),
        ('https://podcasts.apple.com/fr/browse', null),
        ('https://podcasts.apple.com.evil.com/podcast/id123', null),
        ('halo', null),
      ]) {
        expect(readPodcastLink(link)?.id, id, reason: link);
      }
      expect(readPodcastLink(linkTo(Show(id: 'pod_7')))?.id, 'pod_7');
    });

    test('what is shared can be opened again', () {
      for (final Object item in [
        Track(id: 'dQw4w9WgXcQ'),
        Album(id: 'MPREb_1'),
        Artist(id: 'UCabc'),
        Playlist(id: 'PLabc'),
      ]) {
        expect(linkTo(item), contains(readYouTubeLink(linkTo(item))!.id!));
      }
    });
  });

  group('exported files', () {
    final Track track = Track(
      id: 'dQw4w9WgXcQ',
      title: 'Halo / Night?',
      trackNumber: 3,
      artists: [Artist(name: 'Ida'), Artist(name: 'Olga')],
      album: Album(
          title: 'Best: of.', releaseDate: '2017', artists: [Artist(name: 'Ida')]),
    );

    test('folders and names', () {
      expect(const ExportNames(folder: '/music').pathOf(track),
          '/music/Ida/Best of/Ida - Halo  Night');
      expect(
        const ExportNames(
          folder: '/music',
          pattern: '%year%/%0trackNumber% %title% (%feats%)',
          hasArtistFolder: false,
          hasAlbumFolder: false,
          hasPlaylistFolder: true,
        ).pathOf(track, playlist: 'Road'),
        '/music/Road/2017/03 Halo  Night (Olga)',
      );
    });

    test('never without a name', () {
      expect(
        const ExportNames(folder: '/music', pattern: '%title%')
            .pathOf(Track(id: 'abc')),
        '/music/abc',
      );
    });
  });

  test('lyrics, line by line', () {
    final Lyrics lyrics = LyricsFinder.parse({
      'id': 1,
      'syncedLyrics': '[00:01.50] One\n[ar: Ida]\n[01:02.03]Two\n[01:05.00]',
      'plainLyrics': 'One\nTwo',
    })!;
    expect(lyrics.syncedLyrics!.map((l) => l.text).toList(), ['One', 'Two', '']);
    expect(lyrics.syncedLyrics![1].offset,
        const Duration(minutes: 1, seconds: 2, milliseconds: 30));
    expect(LyricsFinder.parse({'id': 1, 'instrumental': true}), null);
    expect(LyricsFinder.plainTitle('Halo (feat. Olga) [Live]'), 'Halo [Live]');
  });
}
