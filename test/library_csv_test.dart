import 'package:alchemy/utils/library_csv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a library in one file', () {
    final Map<String, Object?> song = {
      'SNG_TITLE': 'Halo "deluxe"',
      'VERSION': '(Live)',
      'ART_NAME': 'Ida',
      'ARTISTS': [
        {'ART_NAME': 'Ida'},
        {'ART_NAME': 'Tyler, The Creator'},
      ],
      'ALB_TITLE': 'Marée',
      'DURATION': '200',
      'ISRC': 'FRZ119900123',
    };
    expect(trackRow({'SNG_ID': '1'}), null);
    expect(
      libraryCsv([
        trackRow(song)!,
        trackRow({'SNG_TITLE': 'Sel', 'ART_NAME': 'Anouk'}, playlist: 'Route')!,
        albumRow('Lilas', 'Mina'),
        artistRow('Olga'),
        podcastRow('Grand Angle', null),
      ]).split('\r\n'),
      [
        '"Track name","Artist name","Album","Playlist name","Type","ISRC","Duration (ms)"',
        '"Halo ""deluxe"" (Live)","Ida; Tyler, The Creator","Marée","","Favorite","FRZ119900123","200000"',
        '"Sel","Anouk","","Route","Playlist","",""',
        '"Lilas","Mina","Lilas","","Album","",""',
        '"Olga","Olga","","","Artist","",""',
        '"Grand Angle","","","","Podcast","",""',
        '',
      ],
    );
  });
}
