import 'dart:io';

import 'package:path/path.dart' as p;

import '../api/definitions.dart';
import '../settings.dart';

String sanitize(String input) {
  RegExp sanitize = RegExp(r'[\/\\\?\%\*\:\|\"\<\>]');
  return input.replaceAll(sanitize, '');
}

String generateFilename(Track track) {
  String path = settings.downloadPath ?? '';

  if (settings.artistFolder) path = p.join(path, '%albumArtist%');

  //Album folder / with disk number
  if (settings.albumFolder) {
    if (settings.albumDiscFolder) {
      path = p.join(
          path, '%album%' + ' - Disk ' + (track.diskNumber ?? 1).toString());
    } else {
      path = p.join(path, '%album%');
    }
  }
  String original = p.join(path, settings.downloadFilename);
  original = original.replaceAll('%title%', sanitize(track.title ?? ''));
  original = original.replaceAll('%album%', sanitize(track.album?.title ?? ''));
  original =
      original.replaceAll('%artist%', sanitize(track.artists?[0].name ?? ''));
  // Album might not be available
  try {
    original = original.replaceAll(
        '%albumArtist%',
        sanitize(
            track.album?.artists?[0].name ?? track.artists?[0].name ?? ''));
  } catch (e) {
    original = original.replaceAll(
        '%albumArtist%', sanitize(track.artists?[0].name ?? ''));
  }

  //Artists
  String artists = '';
  String feats = '';
  for (int i = 0; i < (track.artists?.length ?? 0); i++) {
    String artist = track.artists?[i].name ?? '';
    if (!artists.contains(artist)) artists += ', ' + artist;
    if (i > 0 && !artists.contains(artist) && !feats.contains(artist)) {
      feats += ', ' + artist;
    }
  }
  original = original.replaceAll('%artists%', sanitize(artists).substring(2));
  if (feats.length >= 2) {
    original = original.replaceAll('%feats%', sanitize(feats).substring(2));
  }
  //Track number
  int trackNumber = track.trackNumber ?? 0;
  original = original.replaceAll('%trackNumber%', trackNumber.toString());

  //Remove leading dots
  original = original.replaceAll('/\\.+', '/');

  String header = File(original).openRead(0, 4).toString();

  if (header == 'fLaC') return original + '.flac';
  return original + '.mp3';
}
