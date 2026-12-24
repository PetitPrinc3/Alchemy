import 'package:alchemy/api/track_finder.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

MusicMatch song(String title, String artists,
        {String? id, String? isrc, int? seconds}) =>
    MusicMatch(
      id: id ?? title,
      title: title,
      artists: artists.split('; '),
      isrc: isrc,
      duration: seconds == null ? null : Duration(seconds: seconds),
    );

void main() {
  bool same(MusicMatch a, MusicMatch b) => scoreMatch(a, b) != null;

  test('ignores guests, remasters and punctuation', () {
    for (final (String a, String b) in [
      ('Feel This Moment (feat. Christina Aguilera)', 'Feel This Moment'),
      ('Bohemian Rhapsody - Remastered 2011', 'Bohemian Rhapsody'),
      ('Bohemian Rhapsody - Remastered 2011',
          'Bohemian Rhapsody (2011 Remaster)'),
      ("Don't Stop 'Til You Get Enough", 'Don’t Stop ’Til You Get Enough'),
      ('Déjà Vu', 'Deja vu'),
      ('Rock and Roll', 'Rock & Roll'),
      ('Strobe - Original Mix', 'Strobe'),
      ('Halo - Single Version', 'Halo'),
      ('Song ft. Someone', 'Song'),
      ('What Was I Made For? [From The Motion Picture "Barbie"]',
          'What Was I Made For?'),
      ('÷', '÷'),
    ]) {
      expect(same(song(a, 'X'), song(b, 'X')), true, reason: '$a / $b');
    }
  });

  test('keeps other recordings apart, whatever their length', () {
    for (final (String a, String b) in [
      ('Halo', 'Halo - Live at Wembley'),
      ('Halo', 'Halo (Instrumental)'),
      ('Halo', 'Halo (Someone Remix)'),
      ('Halo (Someone Remix)', 'Halo (Other Remix)'),
      ("Love Story (Taylor's Version)", 'Love Story'),
      ('Halo - Live in Paris', 'Halo - Live in London'),
      ('Halo', 'Hello'),
      ('÷', '×'),
    ]) {
      expect(same(song(a, 'X', seconds: 200), song(b, 'X', seconds: 200)),
          false,
          reason: '$a / $b');
    }
    expect(same(song('Halo - Live', 'X'), song('Halo (Live at Wembley)', 'X')),
        true);
  });

  test('lets the length decide when the titles are only close', () {
    final MusicMatch wanted = song('Song - Radio Edit', 'X', seconds: 200);
    expect(same(wanted, song('Song', 'X', seconds: 201)), true);
    expect(same(wanted, song('Song', 'X', seconds: 320)), false);
    expect(same(song('Song', 'X'), song('Song of Fire', 'X')), false);
  });

  test('wants an artist in common', () {
    expect(same(song('Halo', 'Beyoncé'), song('Halo', 'Beyonce')), true);
    expect(same(song('Halo', 'Beyoncé'), song('Halo', 'Foxes')), false);
    expect(same(song('Help!', 'The Beatles'), song('Help', 'Beatles')), true);
    expect(same(song('A', 'X; Y'), song('A', 'Y; X')), true);
    // "Tyler, The Creator" is cut in two on the pages of Spotify
    expect(same(song('A', 'Tyler; The Creator'), song('A', 'Tyler, The Creator')),
        true);
  });

  test('trusts the ISRC first, then the closest one', () {
    final List<MusicMatch> found = [
      song('Halo', 'Beyoncé', id: 'first', isrc: 'USSM10804752', seconds: 200),
      song('ヘイロー', 'ビヨンセ', id: 'isrc', isrc: 'US-SM1-08-04556', seconds: 10),
      song('Halo', 'Beyoncé', id: 'close', isrc: 'USSM10804753', seconds: 261),
    ];
    expect(
        bestMatch(
                song('Halo', 'Beyoncé', isrc: 'ussm10804556', seconds: 261),
                found)
            ?.id,
        'isrc');
    expect(bestMatch(song('Halo', 'Beyoncé', seconds: 261), found)?.id, 'close');
    expect(bestMatch(song('Halo', 'Beyoncé'), found)?.id, 'first');
    expect(bestMatch(song('Other', 'Beyoncé'), found), null);
  });

  test('prefers the same edition of an album', () {
    final List<MusicMatch> found = [
      song('1989', 'Taylor Swift', id: 'plain'),
      song('1989 (Deluxe Edition)', 'Taylor Swift', id: 'deluxe'),
      song("1989 (Taylor's Version)", 'Taylor Swift', id: 'new'),
    ];
    String? of(String title) =>
        bestMatch(song(title, 'Taylor Swift'), found)?.id;
    expect(of('1989'), 'plain');
    expect(of('1989 (Deluxe Edition)'), 'deluxe');
    expect(of("1989 (Taylor's Version)"), 'new');
    expect(of('1989 (Deluxe)'), 'plain');
  });

  test('searches again, less precisely, until something matches', () async {
    final List<String> asked = [];
    final TrackFinder finder = TrackFinder(
      tracks: (query) async {
        asked.add(query);
        return asked.length < 2 ? [] : [song('Halo', 'Beyoncé', id: '42')];
      },
      albums: (query) async => [],
    );
    expect(await finder.findTrack(song('Halo - Radio Edit', 'Beyoncé')), null);
    expect(asked,
        ['Beyoncé Halo radio edit', 'Beyoncé Halo', 'Halo']);
    asked.clear();
    expect((await finder.findTrack(song('Halo (Remastered)', 'Beyoncé')))?.id, '42');
    expect(asked, ['Beyoncé Halo', 'Halo']);
    expect(await finder.findAlbum(song('Halo', 'Beyoncé')), null);
  });
}
