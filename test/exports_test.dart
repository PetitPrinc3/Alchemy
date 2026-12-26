import 'dart:convert';
import 'dart:typed_data';

import 'package:alchemy/exports/csv_reader.dart';
import 'package:alchemy/exports/export_reader.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_writer.dart';

(String, Uint8List) file(String name, String text) =>
    (name, Uint8List.fromList(utf8.encode(text)));

List<String> titles(Iterable<MusicMatch> tracks) => [
  for (final t in tracks) '${t.artists.join(' + ')}: ${t.title}',
];

const String spotifyLibrary = '''
{"tracks":[{"artist":"Ida Ström","album":"Marée","track":"Soleil froid","uri":"spotify:track:1"}],
"albums":[{"artist":"Olga Verne","album":"Marée haute","uri":"spotify:album:1"}],
"shows":[{"name":"Le Quai","publisher":"Radio Nord","uri":"spotify:show:1"}],
"episodes":[],"bannedTracks":[],"artists":[{"name":"Hublot & Cie","uri":"spotify:artist:1"}],
"bannedArtists":[],"other":[]}''';

const String spotifyPlaylists = '''
{"playlists":[{"name":"Route","lastModifiedDate":"2026-07-31","collaborators":[],"items":[
{"track":{"trackName":"Halo","artistName":"Ida Ström","albumName":"Marée","trackUri":"spotify:track:2"},
"episode":null,"localTrack":null,"addedDate":"2026-07-30"},
{"track":null,"episode":{"episodeName":"1","showName":"Le Quai"},"localTrack":null}],
"description":null,"numberOfFollowers":0},{"name":"Vide","items":[]}]}''';

const String spotifyYear = '''
[{"endTime":"2026-01-02 10:00","artistName":"Ida Ström","trackName":"Halo","msPlayed":200000}]''';

const String spotifyLife = '''
[{"ts":"2019-05-01T10:00:00Z","ms_played":200000,"conn_country":"BE","ip_addr":"1.2.3.4",
"master_metadata_track_name":"Halo - 2011 Remaster","master_metadata_album_artist_name":"Ida Ström",
"master_metadata_album_album_name":"Marée","spotify_track_uri":"spotify:track:2","episode_name":null},
{"ts":"2026-01-02T10:00:00Z","ms_played":200000,"master_metadata_track_name":"Halo",
"master_metadata_album_artist_name":"Ida Ström","master_metadata_album_album_name":"Marée"},
{"ts":"2026-01-02T10:05:00Z","ms_played":4000,"master_metadata_track_name":"Sel",
"master_metadata_album_artist_name":"Anouk","master_metadata_album_album_name":"Sel"},
{"ts":"2026-01-03T10:00:00Z","ms_played":900000,"master_metadata_track_name":null,
"episode_name":"1","episode_show_name":"Le Quai"}]''';

void main() {
  test('CSV', () {
    expect(csvRows('\uFEFFa;"b ""c"" ;\r\nd";\r\n\r\n;;\r\n1;2;3').toList(), [
      ['a', 'b "c" ;\r\nd', ''],
      ['1', '2', '3'],
    ]);
    expect(csvRows('a,"b').toList(), [
      ['a', 'b'],
    ]);
    const List<List<String>> rows = [
      ['a,b', 'c "d"'],
      ['é\nè', ''],
    ];
    expect(csvRows(writeCsv(rows)).toList(), rows);
  });

  test('the same recording has one key', () {
    expect(
      trackKey('Halo - 2011 Remaster', 'The Ida Ström'),
      trackKey('Halo', 'Ida Strom'),
    );
    expect(trackKey('Halo (feat. Olga)', 'Ida'), trackKey('Halo', 'Ida'));
    expect(trackKey('Halo (Live)', 'Ida'), isNot(trackKey('Halo', 'Ida')));
    expect(trackKey('Halo', 'Olga'), isNot(trackKey('Halo', 'Ida')));
  });

  test('Spotify, both archives', () {
    final ForeignLibrary library = readExports([
      (
        'my_spotify_data.zip',
        writeZip({
          'Spotify Account Data/YourLibrary.json': spotifyLibrary,
          'Spotify Account Data/Playlist1.json': spotifyPlaylists,
          'Spotify Account Data/StreamingHistory_music_0.json': spotifyYear,
          'Spotify Account Data/Payments.json': '{"card":"1234"}',
        }),
      ),
      (
        'my_spotify_data (1).zip',
        writeZip({
          'Spotify Extended Streaming History/Streaming_History_Audio_2019-2026_0.json':
              spotifyLife,
        }, isDeflated: true),
      ),
    ]);
    expect(library.service, Service.spotify);
    expect(titles(library.tracks), ['Ida Ström: Soleil froid']);
    expect(library.tracks.single.album, 'Marée');
    expect(titles(library.albums), ['Olga Verne: Marée haute']);
    expect(library.artists, ['Hublot & Cie']);
    expect(titles(library.shows), ['Radio Nord: Le Quai']);
    expect(library.playlists.single.title, 'Route');
    expect(titles(library.playlists.single.tracks), ['Ida Ström: Halo']);
    // The last year is in both archives: counted once
    final Listens listens = library.listens!;
    expect(listens.plays, 2);
    expect(listens.seconds, 404);
    expect(listens.tracks.length, 2);
    final HeardTrack halo = listens.tracks[trackKey('Halo', 'Ida Ström')]!;
    expect(halo.byYear, {2019: Heard(1, 200), 2026: Heard(1, 200)});
    expect(halo.last!.year, 2026);
    // Four seconds are a skip
    expect(listens.tracks[trackKey('Sel', 'Anouk')]!.byYear[2026], Heard(0, 4));
    expect(listens.months.keys, ['2019-05', '2026-01']);
  });

  test('Spotify, only the last year', () {
    final ForeignLibrary library = readExports([
      file('StreamingHistory0.json', spotifyYear),
    ]);
    expect(library.listens!.plays, 1);
    expect(library.tracks, isEmpty);
  });

  test('Apple Music, from its archive', () {
    final Uint8List inner = writeZip({
      'Apple_Media_Services/Apple Music Activity/Apple Music Library Tracks.json.zip':
          writeZip({
            'Apple Music Library Tracks.json': '''
[{"Content Type":"Song","Track Identifier":11,"Title":"Halo","Artist":"Ida Ström","Album":"Marée","Track Duration":190119,"Playlist Only Track":false,"Favorite Status - Track":true},
{"Content Type":"Song","Track Identifier":12,"Title":"Sel","Artist":"Anouk","Album":"Sel","Playlist Only Track":false},
{"Content Type":"Song","Track Identifier":13,"Title":"Port","Album Artist":"Olga","Playlist Only Track":true},
{"Content Type":"Music Video","Track Identifier":14,"Title":"Clip"}]''',
          }),
      'Apple_Media_Services/Apple Music Activity/Apple Music Library Playlists.json.zip':
          writeZip({
            'Apple Music Library Playlists.json': '''
[{"Container Type":"Playlist","Title":"Route","Playlist Item Identifiers":[13,11,99]},
{"Container Type":"Folder","Title":"Dossier"}]''',
          }),
      'Apple_Media_Services/Apple Music Activity/Apple Music - Favorites.csv':
          '''
Favorite Type,Item Reference,Item Description,Created,Last Modified,Preference
SONG,1,Anouk - Vague,2025,2025,LIKE
SONG,2,Anouk - Bruit,2025,2025,DISLIKE
ALBUM,3,Olga Verne - Marée haute,2025,2025,LIKE
ARTIST,4,Hublot & Cie,2025,2025,LIKE''',
      'Apple_Media_Services/Apple Music Activity/Apple Music - Play History Daily Tracks.csv':
          '''
Country,Track Identifier,Media type,Date Played,Hours,Play Duration Milliseconds,End Reason Type,Source Type,Play Count,Skip Count,Ignore For Recommendations,Track Reference,Track Description
FR,1,AUDIO,20250311,"10, 11",360000,NATURAL_END_OF_TRACK,IPHONE,2,0,,1,Ida Ström - Halo''',
      'Apple_Media_Services/Stores Activity/Purchases.csv': 'Title,Artist\nx,y',
    });
    final ForeignLibrary library = readExports([
      (
        'Apple Media Services information.zip',
        writeZip({
          'Apple Media Services information/Apple_Media_Services.zip': inner,
        }),
      ),
    ]);
    expect(library.service, Service.apple);
    expect(titles(library.tracks), ['Ida Ström: Halo', 'Anouk: Vague']);
    expect(library.tracks.first.duration!.inSeconds, 190);
    expect(titles(library.albums), ['Olga Verne: Marée haute']);
    expect(library.artists, ['Hublot & Cie']);
    expect(
      [for (final p in library.playlists) p.title],
      ['Apple Music', 'Route'],
    );
    expect(titles(library.playlists.last.tracks), [
      'Olga: Port',
      'Ida Ström: Halo',
    ]);
    expect(library.listens!.tracks.values.single.byYear, {2025: Heard(2, 360)});
  });

  test('Apple Music, from the library of a computer', () {
    final ForeignLibrary library = readExports([
      file(
        'Library.xml',
        '''
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>Major Version</key><integer>1</integer><key>Tracks</key><dict>
<key>101</key><dict><key>Track ID</key><integer>101</integer><key>Total Time</key><integer>200000</integer>
<key>Play Count</key><integer>7</integer><key>Play Date UTC</key><date>2026-02-01T10:00:00Z</date>
<key>Loved</key><true/><key>Name</key><string>Halo &#38; Sel</string><key>Artist</key><string>Ida &amp; Olga</string></dict>
<key>102</key><dict><key>Track ID</key><integer>102</integer><key>Name</key><string>Port</string></dict>
</dict><key>Playlists</key><array>
<dict><key>Name</key><string>Library</string><key>Master</key><true/><key>Playlist Items</key><array>
<dict><key>Track ID</key><integer>101</integer></dict></array></dict>
<dict><key>Name</key><string>Route</string><key>Playlist ID</key><integer>5</integer><key>All Items</key><true/>
<key>Playlist Items</key><array><dict><key>Track ID</key><integer>102</integer></dict>
<dict><key>Track ID</key><integer>101</integer></dict></array></dict></array></dict></plist>''',
      ),
    ]);
    expect(library.service, Service.apple);
    expect(titles(library.tracks), ['Ida & Olga: Halo & Sel']);
    expect(library.playlists.last.title, 'Route');
    expect(titles(library.playlists.last.tracks), [
      ': Port',
      'Ida & Olga: Halo & Sel',
    ]);
    expect(library.listens!.plays, 7);
  });

  test('YouTube Music', () {
    final ForeignLibrary library = readExports([
      (
        'takeout-20261223.zip',
        writeZip({
          'Takeout/YouTube et YouTube Music/musique/music library songs.csv':
              '''
Video ID,Song Title,Album Title,Artist Name 1,Artist Name 2
aaaaaaaaaaa,Halo,Marée,Ida Ström,Olga''',
          'Takeout/YouTube et YouTube Music/playlists/Route-videos.csv': '''
Video ID,Playlist Video Creation Timestamp
aaaaaaaaaaa,2026-01-01T10:00:00+00:00
bbbbbbbbbbb,2026-01-01T10:00:00+00:00''',
          'Takeout/YouTube et YouTube Music/playlists/Vídeos da playlist Traduite.csv':
              '''
ID de la vidéo,Horodatage
bbbbbbbbbbb,2026-01-01T10:00:00+00:00''',
          'Takeout/YouTube et YouTube Music/playlists/Watch later-videos.csv':
              'Video ID,Playlist Video Creation Timestamp\nccccccccccc,2026-01-01',
          'Takeout/YouTube et YouTube Music/playlists/playlists.csv':
              'Playlist ID,Playlist Title (Original),Playlist Visibility\nPL1,Route,Private',
          'Takeout/YouTube et YouTube Music/historique/watch-history.json': '''
[{"header":"YouTube Music","title":"Vous avez regardé Halo","titleUrl":"https://music.youtube.com/watch?v\\u003daaaaaaaaaaa","subtitles":[{"name":"Ida Ström - Topic"}],"time":"2026-01-01T10:00:00.123Z"},
{"header":"YouTube","title":"Vous avez regardé Un chat","titleUrl":"https://www.youtube.com/watch?v\\u003dddddddddddd","time":"2026-01-01T10:00:00.123Z"},
{"header":"YouTube Music","title":"Vous avez regardé Tempête","titleUrl":"https://music.youtube.com/watch?v\\u003dbbbbbbbbbbb","subtitles":[{"name":"Anouk - Topic"}],"time":"2026-01-02T10:00:00.123Z"},
{"header":"YouTube Music","title":"Vous avez regardé Sel","titleUrl":"https://music.youtube.com/watch?v\\u003deeeeeeeeeee","subtitles":[{"name":"Anouk - Topic"}],"time":"2026-01-02T10:00:00.123Z"}]''',
        }),
      ),
    ]);
    expect(library.service, Service.youtube);
    expect(titles(library.tracks), ['Ida Ström + Olga: Halo']);
    expect(library.tracks.single.id, 'aaaaaaaaaaa');
    expect([for (final p in library.playlists) p.title], ['Route', 'Traduite']);
    // Its title comes from the history
    expect(titles(library.playlists.first.tracks), [
      'Ida Ström + Olga: Halo',
      'Anouk: Tempête',
    ]);
    expect(library.listens!.plays, 3);
  });

  test('CSV of the tools that move music', () {
    final ForeignLibrary exportify = readExports([
      file(
        'route_66.csv',
        '''
"Track URI","Track Name","Artist URI(s)","Artist Name(s)","Album URI","Album Name","Album Artist URI(s)","Album Artist Name(s)","Track Duration (ms)","ISRC","Added At"
"spotify:track:1","Halo","spotify:artist:1","Ida Ström, Olga","spotify:album:1","Marée","x","Ida Ström","200500","FRZ119900123","2026-01-01"
"spotify:track:2","Septembre","spotify:artist:2","Earth, Wind & Fire","spotify:album:2","Best","x","y","100000","",""''',
      ),
    ]);
    expect(exportify.playlists.single.title, 'route 66');
    expect(titles(exportify.playlists.single.tracks), [
      'Ida Ström + Olga: Halo',
      'Earth, Wind & Fire: Septembre',
    ]);
    expect(
      exportify.playlists.single.tracks.first.duration!.inMilliseconds,
      200500,
    );
    expect(exportify.playlists.single.tracks.first.isrc, 'FRZ119900123');

    final ForeignLibrary tuneMyMusic = readExports([
      file('My Music Library.csv', '''
Track name,Artist name,Album,Playlist name,Type,ISRC,Spotify - id
Halo,Ida Ström,Marée,Route,Playlist,FRZ119900123,1
Sel,Anouk,Sel,,Favorite,,2
Marée haute,Olga Verne,,,Album,,3'''),
    ]);
    expect(tuneMyMusic.playlists.single.title, 'Route');
    expect(titles(tuneMyMusic.tracks), ['Anouk: Sel']);
    expect(titles(tuneMyMusic.albums), ['Olga Verne: Marée haute']);
  });

  test('everything that Exportify gives, in any language', () {
    const String heads =
        '"URI du titre","Nom du titre","URI(s) de l\'artiste","Nom(s) de l\'artiste",'
        '"URI de l\'album","Nom de l\'album","URI(s) de l\'artiste de l\'album",'
        '"Nom(s) de l\'artiste de l\'album","Date de sortie de l\'album",'
        '"URL de l\'image de l\'album","Numéro de disque","Numéro du titre",'
        '"Durée du titre (ms)","URL de prévisualisation du titre","Explicite",'
        '"Popularité","ISRC","Ajouté par","Ajouté le"';
    String row(String title, String artists, {String kind = 'track'}) =>
        '"spotify:$kind:1","$title","spotify:artist:1","$artists",'
        '"spotify:album:1","Marée","spotify:artist:1","Ida","2020","https://i",'
        '"1","2","200500","","false","50","FRZ119900123","","2026-01-01"';
    final ForeignLibrary library = readExports([
      (
        'spotify_playlists.zip',
        writeZip({
          'liked.csv': '$heads\n${row('Halo', r'Tyler\, The Creator, Olga')}\n',
          'route_66.csv': '$heads\n${row('Sel', 'Ida, Olga')}\n'
              '${row('Une heure', 'Radio', kind: 'episode')}\n',
          'vide.csv': heads,
          'saved_albums.csv':
              '"URI de l\'album","Nom de l\'album","a","b","c","d","e","f","g",'
              '"h","i","j"\n"spotify:album:1","Marée haute","spotify:artist:1",'
              '"Olga Verne","album","2020","9","","","1","","2026"\n',
        }),
      ),
    ]);
    expect(library.service, Service.spotify);
    expect(titles(library.tracks), ['Tyler, The Creator + Olga: Halo']);
    expect(library.tracks.single.isrc, 'FRZ119900123');
    expect(library.tracks.single.duration?.inMilliseconds, 200500);
    expect(titles(library.albums), ['Olga Verne: Marée haute']);
    expect(library.playlists.single.title, 'Route 66');
    expect(titles(library.playlists.single.tracks), ['Ida + Olga: Sel']);
  });

  test('the library of Alchemy 2', () {
    final ForeignLibrary library = readExports([
      file(
        'alchemy_library.csv',
        '\uFEFF"Track name","Artist name","Album","Playlist name","Type","ISRC","Duration (ms)"\r\n'
            '"Halo ""deluxe"" (Live)","Ida; Tyler, The Creator","Marée","","Favorite","FRZ119900123","200000"\r\n'
            '"Sel","Anouk","","Route","Playlist","",""\r\n'
            '"Lilas","Mina","Lilas","","Album","",""\r\n'
            '"Olga","Olga","","","Artist","",""\r\n'
            '"Grand Angle","","","","Podcast","",""\r\n',
      ),
    ]);
    expect(titles(library.tracks), [
      'Ida + Tyler, The Creator: Halo "deluxe" (Live)',
    ]);
    expect(library.tracks.single.isrc, 'FRZ119900123');
    expect(library.tracks.single.duration?.inSeconds, 200);
    expect(library.playlists.single.title, 'Route');
    expect(titles(library.playlists.single.tracks), ['Anouk: Sel']);
    expect(titles(library.albums), ['Mina: Lilas']);
    expect(library.artists, ['Olga']);
    expect(library.shows.single.title, 'Grand Angle');
  });

  test('something else', () {
    for (final (String, Uint8List) other in [
      file('notes.txt', 'pain\nlait'),
      file('x.json', '{"a":1}'),
      file('x.json', '{"a'),
      ('x.zip', writeZip({'photo.jpg': 'x'})),
      ('x.jpg', Uint8List.fromList([1, 2, 3])),
    ]) {
      expect(
        () => readExports([other]),
        throwsA(isA<FormatException>()),
        reason: other.$1,
      );
    }
  });
}
