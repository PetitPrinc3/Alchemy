import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'http_client.dart';
import '../utils/service_keys.dart';

/// Minimal Last.fm client: log in and scrobble, which is all Alchemy needs.
/// https://www.last.fm/api
class LastFm {
  LastFm._(this.username, this.passwordHash, this._sessionKey);

  final String username;
  final String passwordHash;
  final String _sessionKey;

  static Future<LastFm> login({
    required String username,
    required String password,
  }) => loginWithHash(username: username, passwordHash: _md5(password));

  /// Restores a session from the hash kept in the settings.
  static Future<LastFm> loginWithHash({
    required String username,
    required String passwordHash,
  }) async {
    final Uri uri = _uri(
      sign({
        'method': 'auth.getMobileSession',
        'username': username,
        'authToken': _md5(username + passwordHash),
        'api_key': ServiceKey.lastFmApiKey.value,
      }, ServiceKey.lastFmApiSecret.value),
    );
    final Map<String, dynamic> body = _check(await httpClient.get(uri));
    return LastFm._(username, passwordHash, body['session']['key'] as String);
  }

  Future<void> scrobble({
    required String artist,
    required String track,
    String? album,
    DateTime? date,
  }) async {
    final Map<String, String> params = sign({
      'method': 'track.scrobble',
      'artist': artist,
      'track': track,
      if (album != null && album.isNotEmpty) 'album': album,
      'timestamp': '${(date ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000}',
      'api_key': ServiceKey.lastFmApiKey.value,
      'sk': _sessionKey,
    }, ServiceKey.lastFmApiSecret.value);
    _check(await httpClient.post(_uri(), body: {...params, 'format': 'json'}));
  }

  /// Adds `api_sig`: MD5 of every `key + value`, sorted by key, then the secret.
  static Map<String, String> sign(Map<String, String> params, String secret) {
    final List<String> keys = params.keys.toList()..sort();
    final String payload = keys.map((k) => '$k${params[k]}').join();
    return {...params, 'api_sig': _md5('$payload$secret')};
  }

  static Uri _uri([Map<String, String>? query]) => Uri.https(
    'ws.audioscrobbler.com',
    '/2.0/',
    query == null ? null : {...query, 'format': 'json'},
  );

  static Map<String, dynamic> _check(http.Response response) {
    final Map<String, dynamic> body =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (body['error'] != null) {
      throw Exception('Last.fm error ${body['error']}: ${body['message']}');
    }
    return body;
  }

  static String _md5(String value) => md5.convert(utf8.encode(value)).toString();
}
