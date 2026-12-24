import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/project.dart';
import 'definitions.dart';

/// Finds lyrics on LRCLIB, a free library that asks for no key.
/// https://lrclib.net/docs
class LyricsFinder {
  const LyricsFinder(this._client);

  final http.Client _client;

  /// Null when there are none.
  Future<Lyrics?> find(Track track) async {
    final String artist = track.artists?.firstOrNull?.name ?? '';
    final String title = track.title ?? '';
    if (artist.isEmpty || title.isEmpty) return null;
    // The same length first: these are synchronized to this very recording
    return await _get(artist, title, duration: track.duration) ??
        await _get(artist, title) ??
        (plainTitle(title) == title
            ? null
            : await _get(artist, plainTitle(title)));
  }

  static final RegExp _aside =
      RegExp(r'\s*[(\[](?:feat|ft|with|avec)\b[^)\]]*[)\]]', caseSensitive: false);

  /// "Song (feat. Someone)" is only "Song" there.
  static String plainTitle(String title) =>
      title.replaceAll(_aside, '').trim();

  Future<Lyrics?> _get(String artist, String title,
      {Duration? duration}) async {
    final http.Response response =
        await _client.get(Uri.https('lrclib.net', '/api/get', {
      'artist_name': artist,
      'track_name': title,
      if (duration != null && duration > Duration.zero)
        'duration': '${duration.inSeconds}',
    }), headers: const {
      // Asked by the service, to know who uses it
      'User-Agent': userAgent,
    });
    if (response.statusCode != 200) return null;
    return parse(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  static Lyrics? parse(Object? json) {
    if (json is! Map) return null;
    final Lyrics lyrics = Lyrics(
      id: '${json['id']}',
      syncedLyrics: parseLines(json['syncedLyrics'] as String? ?? ''),
      unsyncedLyrics: json['plainLyrics'] as String?,
    );
    return lyrics.isLoaded() ? lyrics : null;
  }

  static final RegExp _line = RegExp(r'^\[(\d+):(\d+(?:\.\d+)?)\]\s?(.*)$');

  /// "[01:02.34] Words" for each line.
  static List<SynchronizedLyric>? parseLines(String text) {
    final List<SynchronizedLyric> lines = [
      for (final String line in const LineSplitter().convert(text))
        if (_line.firstMatch(line) case final RegExpMatch match)
          SynchronizedLyric(
            offset: Duration(
              minutes: int.parse(match[1]!),
              milliseconds: (double.parse(match[2]!) * 1000).round(),
            ),
            text: match[3]!.trim(),
          ),
    ];
    return lines.isEmpty ? null : lines;
  }
}
