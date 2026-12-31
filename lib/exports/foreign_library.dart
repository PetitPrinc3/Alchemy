/// What another service gives back to its users, in one shape for all of them.
library;

import '../utils/text_search.dart';
import '../utils/track_match.dart';

enum Service {
  deezer('Deezer'),
  spotify('Spotify'),
  apple('Apple Music'),
  youtube('YouTube Music'),
  other('CSV');

  const Service(this.label);

  final String label;
}

/// A playlist of another service, ready to be looked for.
class ForeignPlaylist {
  const ForeignPlaylist(this.title, this.tracks, {this.total});

  final String title;
  final List<MusicMatch> tracks;

  /// How many there are, when the page does not have them all
  final int? total;

  bool get isCut => (total ?? 0) > tracks.length;
}

class ForeignLibrary {
  const ForeignLibrary({
    required this.service,
    this.tracks = const [],
    this.albums = const [],
    this.artists = const [],
    this.playlists = const [],
    this.shows = const [],
    this.listens,
  });

  final Service service;

  /// Loved, latest first as far as the service says it
  final List<MusicMatch> tracks;
  final List<MusicMatch> albums;
  final List<String> artists;
  final List<ForeignPlaylist> playlists;

  /// Podcasts: their name, and who makes them
  final List<MusicMatch> shows;

  /// What was listened to, or null if it is not in these files
  final Listens? listens;

  bool get isEmpty =>
      tracks.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty &&
      shows.isEmpty &&
      (listens?.isEmpty ?? true);

  /// Only some of it, chosen by the user.
  ForeignLibrary only({
    bool tracks = true,
    bool albums = true,
    bool artists = true,
    bool shows = true,
    bool listens = true,
    required Set<int> playlists,
  }) => ForeignLibrary(
    service: service,
    tracks: tracks ? this.tracks : const [],
    albums: albums ? this.albums : const [],
    artists: artists ? this.artists : const [],
    shows: shows ? this.shows : const [],
    listens: listens ? this.listens : null,
    playlists: [
      for (final (int i, ForeignPlaylist list) in this.playlists.indexed)
        if (playlists.contains(i)) list,
    ],
  );
}

/// Recognizes a recording, whoever describes it: the same key for "Halo - 2011
/// Remaster" and "Halo", another one for "Halo (Live)".
String trackKey(String title, String? artist) {
  final ParsedTitle parsed = ParsedTitle(title);
  final List<String> version = [...parsed.marks, ...parsed.details]..sort();
  return [
    parsed.words.join(' '),
    version.join(' '),
    artistKey(artist ?? ''),
  ].join('|');
}

String artistKey(String name) {
  final String plain = normalizeText(name);
  if (plain.isEmpty) return name.trim().toLowerCase();
  return plain.startsWith('the ') ? plain.substring(4) : plain;
}

/// Times a track was played, and for how long.
class Heard {
  Heard([this.plays = 0, this.seconds = 0]);

  int plays;
  int seconds;

  void add(Heard other) {
    plays += other.plays;
    seconds += other.seconds;
  }

  @override
  bool operator ==(Object other) =>
      other is Heard && other.plays == plays && other.seconds == seconds;

  @override
  int get hashCode => Object.hash(plays, seconds);

  @override
  String toString() => '$plays plays, $seconds s';
}

/// One track in what was listened to.
class HeardTrack {
  HeardTrack(this.track);

  final MusicMatch track;
  final Map<int, Heard> byYear = {};
  DateTime? last;
}

/// Years of listening, summed up: millions of lines would be of no use.
class Listens {
  final Map<String, HeardTrack> tracks = {};

  /// By month, "2026-12"
  final Map<String, Heard> months = {};

  final Map<String, String> _keys = {};

  bool get isEmpty => tracks.isEmpty;
  int get plays => months.values.fold(0, (sum, m) => sum + m.plays);
  int get seconds => months.values.fold(0, (sum, m) => sum + m.seconds);

  /// Under that, it was skipped
  static const Duration _least = Duration(seconds: 30);

  /// [time] is how long it was played, when it is known, for [plays] times.
  void add(MusicMatch track, DateTime at, {Duration? time, int plays = 1}) {
    if (track.title.trim().isEmpty) return;
    final String artist = track.artists.firstOrNull ?? '';
    // The same titles come back all the time: their key is only made once
    final String key = _keys['$artist\n${track.title}'] ??= trackKey(
      track.title,
      artist,
    );
    final Heard heard = Heard(
      time == null || time >= _least ? plays : 0,
      time?.inSeconds ?? 0,
    );
    final HeardTrack known = tracks[key] ??= HeardTrack(track);
    (known.byYear[at.year] ??= Heard()).add(heard);
    (months[monthOf(at)] ??= Heard()).add(heard);
    if (known.last == null || at.isAfter(known.last!)) known.last = at;
  }

  static String monthOf(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}';
}
