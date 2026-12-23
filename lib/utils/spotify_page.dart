/// Reads the public pages of Spotify, which need neither an account nor a key.
library;

import 'dart:convert';

import 'package:html/parser.dart';

import 'track_match.dart';

/// "spotify:track:1234" from a link, however it was shared, or null.
String? spotifyUriOf(String link) {
  final String text = link.trim();
  final RegExp id = RegExp(r'^[A-Za-z0-9]+$');
  List<String> parts;
  if (text.startsWith('spotify:')) {
    parts = text.split(':').skip(1).toList();
  } else {
    final Uri? uri = Uri.tryParse(text);
    if (uri == null || uri.host != 'open.spotify.com') return null;
    // /track/ID, /intl-fr/track/ID, /embed/track/ID, /user/NAME/playlist/ID
    parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  }
  if (parts.length < 2) return null;
  final [String type, String key] = parts.sublist(parts.length - 2);
  return id.hasMatch(key) ? 'spotify:$type:$key' : null;
}

/// A track, an album or a playlist, as its public page shows it.
class SpotifyPage {
  const SpotifyPage(this.main, this.description, this.tracks);

  /// Reads the page `open.spotify.com/embed/TYPE/ID`. Throws a
  /// [FormatException] when Spotify changed it, or has nothing to show.
  factory SpotifyPage.parse(String html) {
    final String? data = parse(html).getElementById('__NEXT_DATA__')?.text;
    final dynamic entity = data == null
        ? null
        : jsonDecode(data)['props']?['pageProps']?['state']?['data']?['entity'];
    if (entity is! Map) throw const FormatException('Not a Spotify page');
    return SpotifyPage(
      _describe(entity),
      entity['description']?.toString(),
      [
        for (final dynamic track in entity['trackList'] ?? const [])
          // Playlists can hold podcasts, and files of the user
          if (track['uri'].toString().startsWith('spotify:track:'))
            _describe(track),
      ],
    );
  }

  /// The page itself: its title, and its artists
  final MusicMatch main;
  final String? description;

  /// Those of the album or playlist: Spotify stops at 100
  final List<MusicMatch> tracks;

  static const int limit = 100;

  static MusicMatch _describe(Map<dynamic, dynamic> json) {
    final List<String> artists = [
      for (final dynamic artist in json['artists'] ?? const [])
        artist['name'].toString()
    ];
    if (artists.isEmpty) {
      artists.addAll((json['subtitle'] ?? '')
          .toString()
          .split(RegExp(r',\s+'))
          .map((a) => a.trim())
          .where((a) => a.isNotEmpty));
    }
    final dynamic length = json['duration'];
    return MusicMatch(
      title: (json['title'] ?? json['name'] ?? '').toString(),
      artists: artists,
      duration: length is num && length > 0
          ? Duration(milliseconds: length.round())
          : null,
    );
  }
}
