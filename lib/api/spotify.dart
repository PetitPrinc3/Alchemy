import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:spotify/spotify.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/deezer.dart';
import '../api/http_client.dart';
import '../api/importer.dart';
import '../settings.dart';
import '../utils/spotify_page.dart';
import '../utils/track_match.dart';

/// Reads Spotify without an account.
class SpotifyScrapper {
  /// "spotify:track:1234" from a link, or null if it is not one.
  static String? parseUrl(String url) => spotifyUriOf(url);

  //https://link.tospotify.com/ or https://spotify.app.link/
  static Future<String?> resolveLinkUrl(String url) async {
    http.Response response = await http.get(Uri.parse(url));
    Match? match = RegExp(r'window\.top\.location = validate\("(.+)"\);')
        .firstMatch(response.body);
    return match?.group(1);
  }

  static Future<String?> resolveUrl(String url) async {
    if (url.contains('link.tospotify') || url.contains('spotify.app.link')) {
      return parseUrl(await resolveLinkUrl(url) ?? '');
    }
    return parseUrl(url);
  }

  static Future<SpotifyPage> page(String type, String id) async {
    final http.Response response = await httpClient
        .get(Uri.https('open.spotify.com', '/embed/$type/$id'));
    return SpotifyPage.parse(utf8.decode(response.bodyBytes));
  }

  /// The same track on Deezer, or null if it is not there.
  static Future<String?> convertTrack(String id) async =>
      deezerAPI.finder.findTrack((await page('track', id)).main);

  /// The same album on Deezer, or null if it is not there.
  static Future<String?> convertAlbum(String id) async =>
      deezerAPI.finder.findAlbum((await page('album', id)).main);
}

/// A playlist of Spotify, ready to be imported.
class SpotifyPlaylist {
  const SpotifyPlaylist(this.title, this.description, this.tracks,
      {this.isCut = false});

  final String title;
  final String description;
  final List<ImporterTrack> tracks;

  /// Whether Spotify may have kept the end of it
  final bool isCut;

  /// Any public playlist, but only its first tracks.
  static Future<SpotifyPlaylist> public(String id) async {
    final SpotifyPage page = await SpotifyScrapper.page('playlist', id);
    return SpotifyPlaylist(
      page.main.title,
      page.description ?? '',
      [
        for (final MusicMatch t in page.tracks)
          ImporterTrack(t.title, t.artists, duration: t.duration)
      ],
      isCut: page.tracks.length >= SpotifyPage.limit,
    );
  }
}

class SpotifyAPIWrapper {
  /// Spotify refuses "localhost" since November 2025.
  static const String redirect = 'http://127.0.0.1:42069';

  HttpServer? _server;
  late SpotifyApi spotify;
  late User me;

  //Try authorize with saved credentials
  Future<bool> trySaved() async {
    if (settings.spotifyClientSecret == null) return false;
    final credentials = SpotifyApiCredentials(
        settings.spotifyClientId, settings.spotifyClientSecret,
        accessToken: settings.spotifyCredentials?.accessToken,
        refreshToken: settings.spotifyCredentials?.refreshToken,
        scopes: settings.spotifyCredentials?.scopes,
        expiration: settings.spotifyCredentials?.expiration);
    spotify = SpotifyApi(credentials);
    me = await spotify.me.get();
    await _save();
    return true;
  }

  Future authorize(String clientId, String clientSecret) async {
    //Spotify
    SpotifyApiCredentials credentials =
        SpotifyApiCredentials(clientId, clientSecret);
    spotify = SpotifyApi(credentials);
    //Create server
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 42069);
    String? responseUri;
    //Get URL
    final grant = SpotifyApi.authorizationCodeGrant(credentials);
    final scopes = [
      'user-read-private',
      'playlist-read-private',
      'playlist-read-collaborative',
      'user-library-read'
    ];
    final authUri =
        grant.getAuthorizationUrl(Uri.parse(redirect), scopes: scopes);
    launchUrl(authUri);
    //Wait for code
    await for (HttpRequest request in _server!) {
      //Exit window
      request.response.headers.set('Content-Type', 'text/html; charset=UTF-8');
      request.response.write(
          '<body><h1>You can close this page and go back to Alchemy.</h1></body><script>window.close();</script>');
      request.response.close();
      //Get token
      if (request.uri.queryParameters['code'] != null) {
        _server!.close();
        _server = null;
        responseUri = request.uri.toString();
        break;
      }
    }
    //Create spotify
    spotify = SpotifyApi.fromAuthCodeGrant(grant, responseUri!);
    me = await spotify.me.get();

    //Save
    await _save();
  }

  Future _save() async {
    //Save credentials
    final spotifyCredentials = await spotify.getCredentials();
    final saveCredentials = SpotifyCredentialsSave(
        accessToken: spotifyCredentials.accessToken,
        refreshToken: spotifyCredentials.refreshToken,
        scopes: spotifyCredentials.scopes,
        expiration: spotifyCredentials.expiration);
    settings.spotifyClientId =
        spotifyCredentials.clientId ?? settings.spotifyClientId;
    settings.spotifyClientSecret =
        spotifyCredentials.clientSecret ?? settings.spotifyClientSecret;
    settings.spotifyCredentials = saveCredentials;
    await settings.save();
  }

  /// The playlists of the user, his own and those he follows.
  Future<List<PlaylistSimple>> playlists() async =>
      List.of(await spotify.playlists.me.all());

  /// A playlist with all its tracks. Spotify only gives those of the user:
  /// any other one comes from its public page, cut after 100 tracks.
  Future<SpotifyPlaylist> playlist(String id) async {
    try {
      final Map<dynamic, dynamic> about =
          await _get(Uri.https('api.spotify.com', '/v1/playlists/$id'));
      final List<ImporterTrack>? tracks =
          await _tracks(id, 'items') ?? await _tracks(id, 'tracks');
      if (tracks != null) {
        return SpotifyPlaylist(
          about['name']?.toString() ?? '',
          about['description']?.toString() ?? '',
          tracks,
        );
      }
    } on HttpException catch (e) {
      Logger.root.info('Spotify kept the playlist $id: $e');
    }
    return SpotifyPlaylist.public(id);
  }

  /// The tracks of a playlist, or null if Spotify refuses to give them.
  ///
  /// "items" replaced "tracks" in February 2026. The package only knows the
  /// old one, which the keys created since then cannot use.
  Future<List<ImporterTrack>?> _tracks(String id, String endpoint) async {
    final List<ImporterTrack> tracks = [];
    Uri? next = Uri.https('api.spotify.com', '/v1/playlists/$id/$endpoint',
        {'limit': '50', 'additional_types': 'track'});
    while (next != null) {
      final Map<dynamic, dynamic> page;
      try {
        page = await _get(next);
      } on HttpException {
        // An incomplete playlist would pass for the whole one
        if (tracks.isNotEmpty) rethrow;
        return null;
      }
      for (final dynamic item in page['items'] ?? const []) {
        final dynamic track = item?['item'] ?? item?['track'];
        if (track is! Map || track['name'] == null) continue;
        if (track['type'] == 'episode') continue;
        tracks.add(ImporterTrack(
          track['name'].toString(),
          [
            for (final dynamic artist in track['artists'] ?? const [])
              artist['name']?.toString() ?? ''
          ],
          isrc: track['external_ids']?['isrc']?.toString(),
          duration: track['duration_ms'] is int
              ? Duration(milliseconds: track['duration_ms'])
              : null,
        ));
      }
      next = page['next'] == null ? null : Uri.parse(page['next']);
    }
    return tracks;
  }

  Future<Map<dynamic, dynamic>> _get(Uri uri) async {
    for (int attempt = 0;; attempt++) {
      final String? token = (await spotify.getCredentials()).accessToken;
      final http.Response response = await httpClient
          .get(uri, headers: {'Authorization': 'Bearer $token'});
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes));
      }
      if (response.statusCode == 401 && attempt == 0) {
        // Older than an hour: any call of the package renews it
        await spotify.me.get();
        continue;
      }
      final int wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 2;
      if (response.statusCode != 429 || attempt == 4 || wait > 60) {
        throw HttpException('Spotify answered ${response.statusCode}',
            uri: uri);
      }
      await Future<void>.delayed(Duration(seconds: wait));
    }
  }

  //Cancel authorization
  void cancelAuthorize() {
    _server?.close(force: true);
    _server = null;
  }
}
