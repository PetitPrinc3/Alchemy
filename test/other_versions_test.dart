import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/other_versions.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, String title, String artist, int seconds,
        {bool explicit = false}) =>
    Track(
      id: id,
      title: title,
      artists: [Artist(name: artist)],
      duration: Duration(seconds: seconds),
      explicit: explicit,
    );

final Track _wanted = _track('refused', 'The Bitter End', 'Placebo', 191);

void main() {
  group('The same recording', () {
    List<String?> found({
      Track? wanted,
      List<Track> songs = const [],
      List<Track> videos = const [],
    }) =>
        [
          for (final Track t in sameRecordings(wanted ?? _wanted,
              songs: songs, videos: videos))
            t.id,
        ];

    test('The clip of the artist, when the song is refused', () {
      expect(
        found(songs: [
          _track('refused', 'The Bitter End', 'Placebo', 191),
          _track('live', 'The Bitter End (Live)', 'Placebo', 191),
          _track('other', 'This Picture', 'Placebo', 214),
        ], videos: [
          _track('clip', 'The Bitter End', 'Placebo', 191),
          _track('reading', 'Placebo - The Bitter End (Live Reading Festival 04)',
              'killerevolver', 192),
          _track('cover', 'Moon cover : Placebo - The bitter end',
              'Loïs Arnaldi', 190),
        ]),
        ['clip'],
      );
    });

    test('A song comes before a clip', () {
      expect(
        found(songs: [
          _track('best of', 'The Bitter End', 'Placebo', 192),
        ], videos: [
          _track('clip', 'Placebo - The Bitter End (Official Music Video)',
              'Placebo', 191),
        ]),
        ['best of', 'clip'],
      );
    });

    test('Not a video of somebody else, nor of another length', () {
      expect(
        found(videos: [
          _track('copy', 'Placebo - The Bitter End', 'somebody', 191),
          _track('long', 'The Bitter End', 'Placebo', 230),
          _track('unknown', 'The Bitter End', 'Placebo', 0),
        ]),
        isEmpty,
      );
    });

    test('Nothing that only looks like it', () {
      expect(
        found(songs: [
          _track('longer', 'The Bitter End', 'Placebo', 196),
          _track('part', 'The Bitter End Part 2', 'Placebo', 191),
          _track('unknown', 'The Bitter End', 'Placebo', 0),
          _track('mix', 'The Bitter End (Someone Remix)', 'Placebo', 191),
          _track('same', 'The Bitter End (2015 Remaster)', 'Placebo', 189),
        ]),
        ['same'],
      );
      // Without its length, nothing tells one recording from another
      expect(
        found(
          wanted: _track('refused', 'The Bitter End', 'Placebo', 0),
          songs: [_track('one', 'The Bitter End', 'Placebo', 191)],
        ),
        isEmpty,
      );
    });

    test('Not the version for the radios, with holes in it', () {
      expect(
        found(
          wanted: _track('refused', 'Rude', 'Ida', 200, explicit: true),
          songs: [
            _track('clean', 'Rude', 'Ida', 200),
            _track('whole', 'Rude', 'Ida', 200, explicit: true),
          ],
          videos: [
            _track('clean clip', 'Rude (Clean Version)', 'Ida', 200),
            _track('clip', 'Rude (Official Video)', 'Ida', 201),
          ],
        ),
        ['whole', 'clip'],
      );
    });
  });

  group('Finding one', () {
    late Directory folder;
    late Map<String, String?> refusals;
    late List<String> checked;
    late int searches;
    late bool isAllowed;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('versions');
      refusals = {'one': 'age', 'two': null, 'three': null};
      checked = [];
      searches = 0;
      isAllowed = true;
    });
    tearDown(() => folder.delete(recursive: true));

    Future<OtherVersions> create() async {
      final OtherVersions versions = OtherVersions(
        search: (wanted) async {
          searches++;
          return [
            for (final String id in ['refused', 'one', 'two', 'three'])
              _track(id, 'The Bitter End', 'Placebo', 191),
          ];
        },
        refusal: (video) async {
          checked.add(video);
          return refusals[video];
        },
        isAllowed: () => isAllowed,
      );
      await versions.open(JsonFile('${folder.path}/refused.json'));
      return versions;
    }

    Future<void> written() =>
        Future<void>.delayed(const Duration(milliseconds: 300));

    test('The first that is not refused, once for all', () async {
      final OtherVersions versions = await create();
      final List<Refused> told = [];
      versions.found.listen(told.add);
      expect(versions['refused'], isNull);
      final List<String?> found = await Future.wait([
        versions.find(_wanted, reason: 'age'),
        versions.find(_wanted, reason: 'age'),
      ]);
      expect(found, ['two', 'two']);
      expect(checked, ['one', 'two']);
      expect(searches, 1);
      expect(versions['refused'], 'two');
      await written();
      expect(told.length, 1);

      // Another day, with all that is shown of it
      final OtherVersions later = await create();
      expect(later['refused'], 'two');
      expect(await later.find(_wanted), 'two');
      expect(searches, 1);
      final Refused about = later.about('refused')!;
      expect(about.reason, 'age');
      expect(about.original.title, 'The Bitter End');
      expect(about.other!.duration, const Duration(seconds: 191));
      expect(about.isChosen, isFalse);
    });

    test('Another one when it is refused in turn', () async {
      final OtherVersions versions = await create();
      await versions.find(_wanted, reason: 'age');
      expect(await versions.find(_wanted, refused: 'two'), 'three');
      expect(versions['refused'], 'three');
      expect(versions.about('refused')!.reason, 'age');
      // Said late, about the former one
      expect(await versions.find(_wanted, refused: 'two'), 'three');
    });

    test('None: not looked for again, unless it is asked', () async {
      refusals = {'one': 'age', 'two': 'country', 'three': 'gone'};
      final OtherVersions versions = await create();
      expect(await versions.find(_wanted), isNull);
      expect(await versions.find(_wanted), isNull);
      expect(searches, 1);
      refusals['three'] = null;
      versions.retry();
      expect(await versions.find(_wanted), 'three');
    });

    test('A failure of the network says nothing about them', () async {
      refusals = {'one': 'network'};
      final OtherVersions versions = await create();
      Object? error;
      try {
        await versions.find(_wanted);
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      refusals = {'one': null};
      expect(await versions.find(_wanted), 'one');
    });

    test('Nothing is replaced if the user does not want it', () async {
      isAllowed = false;
      final OtherVersions versions = await create();
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      expect(searches, 0);
      // Listed in the settings, to open it in YouTube Music
      expect(versions.about('refused')!.reason, 'age');
      // Looked for as soon as the user changes their mind
      isAllowed = true;
      expect(await versions.find(_wanted, reason: 'age'), 'two');
      // And back: known, but not used
      isAllowed = false;
      expect(versions['refused'], isNull);
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      expect(versions.about('refused')!.other!.id, 'two');
    });

    test('The user has the last word', () async {
      final OtherVersions versions = await create();
      await versions.find(_wanted, reason: 'age');
      versions.decline(_wanted);
      expect(versions['refused'], isNull);
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      versions.retry();
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      expect(searches, 1);

      versions.choose(_wanted, _track('mine', 'The Bitter End', 'x', 200));
      expect(await versions.find(_wanted), 'mine');
      isAllowed = false;
      expect(versions['refused'], 'mine');
      await written();
      final OtherVersions later = await create();
      expect(later['refused'], 'mine');
      expect(later.about('refused')!.reason, 'age');

      isAllowed = true;
      versions.reset('refused');
      expect(await versions.find(_wanted), 'two');
      await written();
    });

    test('What the account was used for, or why it did not help', () async {
      final OtherVersions versions = await create();
      isAllowed = false;
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      expect(versions.about('refused')!.reason, 'age');
      versions.note(_wanted, 'signedOut');
      expect(versions.about('refused')!.reason, 'signedOut');
      expect(searches, 0);

      // The user signed in again
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      expect(versions.about('refused')!.reason, 'age');

      // What they decided is not forgotten
      versions.choose(_wanted, _track('mine', 'The Bitter End', 'Placebo', 191));
      versions.note(_wanted, 'unverified');
      expect(versions['refused'], 'mine');
      expect(versions.about('refused')!.isChosen, isTrue);
      versions.decline(_wanted);
      expect(await versions.find(_wanted, reason: 'age'), isNull);
      expect(versions.about('refused')!.isDeclined, isTrue);
      expect(versions.about('refused')!.reason, 'age');
    });
  });

  test('What another version can do', () {
    expect(['age', 'gone', 'country', 'paid'].every(OtherVersions.canHelp),
        isTrue);
    expect(['network', 'blocked', 'changed', null].any(OtherVersions.canHelp),
        isFalse);
  });
}
