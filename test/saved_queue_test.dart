import 'dart:convert';

import 'package:alchemy/utils/mediaitem_converter.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MediaItem back(MediaItem item) => MediaItemConverter.mediaItemFromMap(
      jsonDecode(jsonEncode(MediaItemConverter.mediaItemToMap(item))));

  test('a track comes back as it was', () {
    final MediaItem item = back(const MediaItem(
      id: 'a',
      title: 'Halo',
      album: 'I Am',
      duration: Duration(seconds: 261),
      extras: {'thumb': 'https://a.b/c'},
    ));
    expect(item.id, 'a');
    expect(item.title, 'Halo');
    expect(item.duration, const Duration(seconds: 261));
    expect(item.extras?['thumb'], 'https://a.b/c');
  });

  test('a track of an unknown length does not lose the whole queue', () {
    final MediaItem item = back(const MediaItem(id: 'b', title: 'Live'));
    expect(item.id, 'b');
    expect(item.duration, null);
  });
}
