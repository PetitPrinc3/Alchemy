import 'package:alchemy/utils/track_match.dart';
import 'package:alchemy/utils/video_title.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String first(String title, List<String> artists) {
    final MusicMatch song = songsOfVideo(title, artists: artists).first;
    return '${song.title} / ${song.artists.join(', ')}';
  }

  test('what is said of the video goes away', () {
    for (final String title in [
      'Sel', 'Sel (Official Video)', 'Ida - Sel (Clip officiel) [4K]', //
      'Ida – Sel | Official Music Video', 'IDA - Sel [Official HD Video]',
      'Sel (Official Audio)', 'Sel - Lyric Video', 'Sel (with Lyrics)',
      'Ida - Sel Official Music Video', 'Ida "Sel" M/V', 'Sel // Ida',
      'Ida ft. Olga - Sel (Videoclip oficial)', 'Sel (Visualizer)', 'Sel MV',
      'Sel - Ida (Official Video)', 'Ida | Sel | Clip officiel',
    ]) {
      expect(first(title, ['Ida']), 'Sel / Ida', reason: title);
    }
  });

  test('what is said of the song stays', () {
    expect(first('Ida - Sel (Official Live Video)', ['Ida']), 'Sel (Live) / Ida');
    expect(first('Sel (feat. Olga) [Official Video]', ['Ida']),
        'Sel (feat. Olga) / Ida');
    expect(first('Sel (Olga Remix)', ['Ida']), 'Sel (Olga Remix) / Ida');
    expect(first('Sel - Live at Home', ['Ida']), 'Sel - Live at Home / Ida');
    expect(first('Music Video', ['Ida']), 'Music Video / Ida');
    expect(first('Radio Video', ['Ida']), 'Radio Video / Ida');
    expect(first('Clip', ['Ida']), 'Clip / Ida');
  });

  test('a video put there by somebody else', () {
    final List<MusicMatch> songs = songsOfVideo(
      'Ida - Sel (Lyrics)',
      artists: ['Paroles Partout'],
      duration: const Duration(minutes: 3),
    );
    expect([for (final MusicMatch s in songs) '${s.title} / ${s.artists.single}'],
        ['Sel / Ida', 'Ida - Sel / Paroles Partout']);
    expect(songs.first.duration, const Duration(minutes: 3));
  });

  test('finds the song among results', () {
    const List<MusicMatch> found = [
      MusicMatch(id: 'live', title: 'Sel (Live)', artists: ['Ida']),
      MusicMatch(id: 'other', title: 'Sel', artists: ['Olga']),
      MusicMatch(
        id: 'song',
        title: 'Sel',
        artists: ['Ida'],
        duration: Duration(minutes: 3),
      ),
    ];
    String? idOf(String title, [int seconds = 220]) => bestMatch(
      songsOfVideo(title, artists: ['Ida'], duration: Duration(seconds: seconds))
          .first,
      found,
    )?.id;
    expect(idOf('Ida - Sel (Official Video)'), 'song');
    expect(idOf('Ida - Sel (Official Live Video)'), 'live');
    expect(idOf('Ida - Port (Official Video)'), null);
    expect(idOf('Ida - Sel (Acoustic)'), null);
  });
}
