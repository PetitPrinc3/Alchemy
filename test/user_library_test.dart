import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/phone_library.dart';
import 'package:alchemy/api/user_library.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy_surfaces/phone_music.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;

  Future<UserLibrary> open() async {
    final UserLibrary library = UserLibrary();
    await library.open(JsonFile('${directory.path}/library.json'));
    return library;
  }

  Track track(String id, {String title = 'Halo', String artist = 'Ida'}) =>
      Track(
        id: id,
        title: title,
        duration: const Duration(seconds: 200),
        artists: [Artist(id: 'UC1', name: artist)],
        album: Album(id: 'MPREb_1', title: 'Halo'),
      );

  setUp(() => directory = Directory.systemTemp.createTempSync('library'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('favorites survive a restart, from the oldest to the latest', () async {
    UserLibrary library = await open();
    await library.setLoved(LibraryKind.tracks, track('a'), true);
    await library.setLoved(LibraryKind.tracks, track('b'), true);
    await library.setLoved(
        LibraryKind.albums, Album(id: 'MPREb_1', title: 'Halo'), true);
    await library.setLoved(
        LibraryKind.shows, Show(id: 'pod_1', name: 'P', feed: 'https://f'), true);
    library = await open();
    expect(library.favorites.tracks!.map((t) => t.id).toList(), ['a', 'b']);
    expect(library.lovedTracks.map((t) => t.id).toList(), ['b', 'a']);
    expect(library.favorites.tracks!.first.artistString, 'Ida');
    expect(library.favorites.duration, const Duration(seconds: 400));
    expect(library.isLoved(LibraryKind.albums, 'MPREb_1'), true);
    expect(library.isLoved(LibraryKind.tracks, 'MPREb_1'), false);
    expect(library.shows.single.feed, 'https://f');
    await library.setLoved(LibraryKind.tracks, track('b'), false);
    expect((await open()).count(LibraryKind.tracks), 1);
  });

  test('playlists', () async {
    UserLibrary library = await open();
    final String road = await library.createPlaylist('Road', [track('a')]);
    final String sea = await library.createPlaylist('Sea', const []);
    expect(road == sea, false);
    expect(UserLibrary.owns(road), true);
    await library.addToPlaylist(road, [track('b'), track('c')]);
    await library.addToPlaylist(road, [track('a')]); // Goes to the end
    await library.renamePlaylist(road, 'Long road');
    library = await open();
    expect(library.playlists.map((p) => p.title).toList(), ['Sea', 'Long road']);
    expect(library.playlist(road)!.tracks!.map((t) => t.id).toList(),
        ['b', 'c', 'a']);
    await library.removeFromPlaylist(road, 'c');
    expect(library.playlist(road)!.trackCount, 2);
    await library.deletePlaylist(road);
    expect((await open()).playlist(road), null);
  });

  test('a copy is added to what is there', () async {
    final UserLibrary old = await open();
    await old.setLoved(LibraryKind.tracks, track('a'), true);
    final String list = await old.createPlaylist('Road', [track('a')]);
    final Map<String, dynamic> copy = old.toJson();

    directory.listSync().forEach((f) => f.deleteSync());
    final UserLibrary library = await open();
    await library.setLoved(LibraryKind.tracks, track('b'), true);
    await library.merge(copy);
    await library.merge(copy); // Twice changes nothing
    expect(library.lovedTracks.map((t) => t.id).toList(), ['b', 'a']);
    expect(library.playlists.single.id, list);
  });

  test('a file of the phone is followed when it moves', () async {
    PhoneMusicFile file(String path) => PhoneMusicFile(
          id: 1,
          path: path,
          title: 'First',
          artist: 'Ida',
          album: 'Halo',
          duration: const Duration(seconds: 200),
        );
    Future<PhoneLibrary> scan(List<PhoneMusicFile> files) async {
      final PhoneLibrary phone = PhoneLibrary();
      await phone.open(JsonFile('${directory.path}/phone.json'),
          scan: () async => files);
      await phone.refresh(isAllowed: true);
      return phone;
    }

    final Track before = (await scan([file('/a/one.mp3')])).tracks.single;
    final UserLibrary library = await open();
    await library.setLoved(LibraryKind.tracks, before, true);
    final String list = await library.createPlaylist('Road', [before]);

    final PhoneLibrary moved = await scan([file('/b/two.mp3')]);
    final Track after = moved.tracks.single;
    expect(after.id == before.id, false);
    await library.followFiles(moved);
    expect(library.isLoved(LibraryKind.tracks, after.id), true);
    expect(library.playlist(list)!.tracks!.single.id, after.id);

    // Gone: it stays there, under its name
    await library.followFiles(await scan([file('/b/other.mp3')]..clear()));
    expect(library.playlist(list)!.tracks!.single.title, 'First');
  });
}
