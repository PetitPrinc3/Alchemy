import '../exports/csv_reader.dart';
import 'definitions.dart';
import 'phone_library.dart';
import 'user_library.dart';
import 'waiting.dart';

/// The library in the way of the tools that move music around. Alchemy reads it
/// too.
String libraryToCsv(UserLibrary library) {
  String linkOf(Track track) =>
      Waiting.owns(track.id) || PhoneLibrary.owns(track.id)
      ? ''
      : 'https://music.youtube.com/watch?v=${track.id}';
  List<String?> row(Track track, String? playlist) => [
    track.title,
    track.artistString,
    track.album?.title,
    playlist,
    playlist == null ? 'Favorite' : 'Playlist',
    linkOf(track),
  ];
  return writeCsv([
    const [
      'Track name',
      'Artist name',
      'Album',
      'Playlist name',
      'Type',
      'URL',
    ],
    // From the oldest to the latest, like the files of Deezer
    for (final Track track in library.lovedTracks.reversed) row(track, null),
    for (final Playlist list in library.playlists)
      for (final Track track in list.tracks ?? const []) row(track, list.title),
    for (final Album album in library.albums)
      [album.title, album.artistString, album.title, null, 'Album', ''],
    for (final Artist artist in library.artists)
      [artist.name, artist.name, null, null, 'Artist', ''],
  ]);
}
