import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/playlist_cover.dart';
import 'package:flutter_test/flutter_test.dart';

String _url(String name, [int size = 544]) =>
    'https://lh3.googleusercontent.com/$name=w$size-h$size-l90-rj';

Track _track(String? cover, {String id = 'x'}) => Track(
    id: id,
    image: cover == null ? null : ImageDetails(fullUrl: cover));

List<String> _partsOf(ImageDetails? image) =>
    [for (final part in image?.parts ?? const <ImageDetails>[]) part.fullUrl!];

void main() {
  test('Four covers, those that come most often first', () {
    final ImageDetails? image = coverOf([
      _track(_url('a')),
      _track(_url('b')),
      _track(_url('c')),
      _track(_url('c')),
      _track(_url('d')),
      _track(_url('e')),
      _track(_url('e')),
    ]);
    expect(_partsOf(image), [_url('c'), _url('e'), _url('a'), _url('b')]);
    // A car, or a notification, shows a single picture
    expect(image!.full, _url('c'));
  });

  test('One cover when there are not four', () {
    final ImageDetails? image = coverOf([
      _track(_url('a')),
      _track(_url('b')),
      _track(_url('b')),
      _track(null),
      _track(_url('c')),
    ]);
    expect(image!.parts, isNull);
    expect(image.full, _url('b'));
    expect(coverOf([_track(null)]), isNull);
    expect(coverOf(const []), isNull);
  });

  test('The same picture at two sizes comes once', () {
    final ImageDetails? image = coverOf([
      _track(_url('a')),
      _track(_url('a', 120)),
      _track(_url('b')),
      _track(_url('c')),
    ]);
    expect(image!.parts, isNull);
  });

  test('A frame of a video comes after the covers', () {
    const String video = 'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg';
    final ImageDetails? image = coverOf([
      _track(video),
      _track(video),
      for (final String name in ['a', 'b', 'c']) _track(_url(name)),
    ]);
    expect(_partsOf(image), [_url('a'), _url('b'), _url('c'), video]);
    expect(
      _partsOf(coverOf([
        _track(video),
        for (final String name in ['a', 'b', 'c', 'd']) _track(_url(name)),
      ])),
      isNot(contains(video)),
    );
  });

  test('Tracks that were found give their cover', () {
    final ImageDetails? image = coverOf(
      [for (final String id in ['a', 'b', 'c', 'd']) _track(null, id: id)],
      now: (track) => _track(_url(track.id!)),
    );
    expect(_partsOf(image), hasLength(4));
  });

  test('It is not saved with the picture', () {
    final ImageDetails? image =
        coverOf([for (final String n in ['a', 'b', 'c', 'd']) _track(_url(n))]);
    expect(image!.toJson().containsKey('parts'), isFalse);
  });
}
