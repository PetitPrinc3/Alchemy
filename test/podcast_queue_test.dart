import 'dart:convert';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/utils/mediaitem_converter.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

Show _podcast(int count) => Show(
      id: 's1',
      name: 'Grand Angle',
      authors: 'Radio',
      description: 'About sounds. ' * 40,
      image: ImageDetails(fullUrl: 'https://example.com/cover.jpg'),
      episodes: [
        for (int i = 0; i < count; i++)
          ShowEpisode(
            id: 'e$i',
            title: 'Episode $i',
            description: 'What this one is about. ' * 100,
            url: 'https://example.com/$i.mp3',
            duration: const Duration(minutes: 40),
          ),
      ],
    );

int _weight(List<MediaItem> items) => jsonEncode(
        [for (final MediaItem i in items) MediaItemConverter.mediaItemToMap(i)])
    .length;

void main() {
  test('an episode does not carry the others', () {
    final Show show = _podcast(1000);
    final MediaItem item = show.episodes!.first.toMediaItem(show);
    expect((item.extras!['show'] as String).length < 1000, isTrue);
    // Its page can still be opened from the player
    final Show read = Show.fromJson(jsonDecode(item.extras!['show']));
    expect(read.id, 's1');
    expect(read.name, 'Grand Angle');
    expect(read.image?.thumb, show.image?.thumb);
  });

  test('a queue grows with its length, not with its square', () {
    final int hundred = _weight([
      for (final Show show in [_podcast(100)])
        for (final ShowEpisode e in show.episodes!) e.toMediaItem(show),
    ]);
    final int thousand = _weight([
      for (final Show show in [_podcast(1000)])
        for (final ShowEpisode e in show.episodes!) e.toMediaItem(show),
    ]);
    expect(thousand < hundred * 11, isTrue);
  });

  test('a queue saved by an older version gets lighter once read', () {
    final Show show = _podcast(200);
    final Map<String, dynamic> saved =
        MediaItemConverter.mediaItemToMap(show.episodes!.first.toMediaItem(show));
    saved['extras'] = {
      ...saved['extras'] as Map<String, dynamic>,
      'show': jsonEncode(show.toJson()),
    };
    final MediaItem item =
        MediaItemConverter.mediaItemFromMap(jsonDecode(jsonEncode(saved)));
    expect((item.extras!['show'] as String).length < 1000, isTrue);
    expect(Show.fromJson(jsonDecode(item.extras!['show'])).name, 'Grand Angle');
    expect(item.extras!['showUrl'], 'https://example.com/0.mp3');
  });
}
