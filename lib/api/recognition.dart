import 'dart:convert';

import '../utils/track_match.dart';
import 'definitions.dart';

// What ACRCloud says of the music around.

/// Why there is no answer, when the music has nothing to do with it.
enum RecognitionProblem {
  /// The key, its secret, or both
  key,

  /// Too many requests, or a trial that is over
  limit,

  /// No answer from this host
  service,
  microphone,

  /// The microphone works, but gives nothing to compare
  silence,
  other,
}

sealed class Recognition {
  const Recognition();

  /// Reads an answer, from the service or from its library on the phone: both
  /// have the same form.
  factory Recognition.read(String? json) {
    final Object? answer;
    try {
      answer = jsonDecode(json ?? '');
    } on FormatException {
      return const RecognitionFailure(RecognitionProblem.other);
    }
    final Object? status = _at(answer, 'status');
    final int? code = int.tryParse('${_at(status, 'code')}');
    return switch (code) {
      0 => switch (_songs(_at(answer, 'metadata'))) {
          [] => const NothingRecognized(),
          final List<HeardSong> songs => Recognized(songs),
        },
      1001 => const NothingRecognized(),
      _ => RecognitionFailure(
          _problemOf(code),
          code: code,
          details: _at(status, 'msg')?.toString(),
        ),
    };
  }

  /// https://docs.acrcloud.com/sdk-reference/error-codes, and the codes that the
  /// library adds to them.
  static RecognitionProblem _problemOf(int? code) => switch (code) {
        3001 || 3002 || 3006 || 3014 => RecognitionProblem.key,
        3003 || 3015 => RecognitionProblem.limit,
        2005 || 3000 || 3010 => RecognitionProblem.service,
        2000 || 2001 => RecognitionProblem.microphone,
        2004 => RecognitionProblem.silence,
        _ => RecognitionProblem.other,
      };

  /// Best one first. A hummed tune comes under another name.
  static List<HeardSong> _songs(Object? metadata) => [
        for (final String kind in const ['music', 'humming'])
          if (_at(metadata, kind) case final List<dynamic> songs)
            for (final Object? song in songs) ?HeardSong._read(song),
      ];
}

/// Answers do not always have the form of their documentation.
Object? _at(Object? json, String name) => switch (json) {
      final Map<dynamic, dynamic> map => map[name],
      [final Map<dynamic, dynamic> first, ...] => first[name],
      _ => null,
    };

class Recognized extends Recognition {
  const Recognized(this.songs);
  final List<HeardSong> songs;
}

class NothingRecognized extends Recognition {
  const NothingRecognized();
}

class RecognitionFailure extends Recognition {
  const RecognitionFailure(this.problem, {this.code, this.details});

  final RecognitionProblem problem;

  /// Of ACRCloud
  final int? code;
  final String? details;
}

/// A song that ACRCloud knows.
class HeardSong {
  const HeardSong(this.match, {this.video});

  final MusicMatch match;

  /// On YouTube, for some of them
  final String? video;

  String get title => match.title;
  String get artists => match.artists.join(', ');

  static HeardSong? _read(Object? song) {
    final String title = '${_at(song, 'title') ?? ''}'.trim();
    if (title.isEmpty) return null;
    final int? length = num.tryParse('${_at(song, 'duration_ms')}')?.toInt();
    final Object? artists = _at(song, 'artists');
    final Object? video =
        _at(_at(_at(song, 'external_metadata'), 'youtube'), 'vid');
    return HeardSong(
      MusicMatch(
        title: title,
        artists: [
          if (artists is List)
            for (final Object? artist in artists)
              if (_at(artist, 'name') case final String name
                  when name.trim().isNotEmpty)
                name.trim(),
        ],
        duration: length == null || length <= 0
            ? null
            : Duration(milliseconds: length),
      ),
      video: video is String && video.isNotEmpty ? video : null,
    );
  }
}

/// The song that was heard, among those of YouTube Music. Null if none of them is
/// there.
///
/// What was heard is often a radio edit, or comes from a compilation: another
/// cut of the song is still the answer.
Future<Track?> findHeard(
  List<HeardSong> songs, {
  required Future<MusicMatch?> Function(MusicMatch wanted) find,
  required Future<Track> Function(String video) load,
}) async {
  Object? failure;
  Future<Track?> attempt(Future<Track?> Function() search) async {
    try {
      return await search();
    } catch (e) {
      failure = e;
      return null;
    }
  }

  for (final HeardSong song in songs.take(3)) {
    final MusicMatch wanted = song.match;
    final Track? exact =
        await attempt(() async => (await find(wanted))?.item as Track?);
    if (exact != null) return exact;
    final Track? close = await attempt(() async => (await find(MusicMatch(
          title: ParsedTitle(wanted.title).name,
          artists: wanted.artists,
        )))
            ?.item as Track?);
    if (close != null) return close;
    if (song.video case final String video) {
      final Track? track = await attempt(() => load(video));
      if (track != null) return track;
    }
  }
  // Not found is one thing, not answered is another
  if (failure case final Object e) throw e;
  return null;
}
