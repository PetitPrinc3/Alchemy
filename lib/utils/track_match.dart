/// Recognizes a track or an album of another service among search results.
library;

import 'text_search.dart';

/// What a service says about a track, or about an album.
class MusicMatch {
  const MusicMatch({
    this.id,
    required this.title,
    this.artists = const [],
    this.album,
    this.isrc,
    this.duration,
    this.item,
  });

  final String? id;
  final String title;
  final List<String> artists;
  final String? album;

  /// Identifies a recording, whoever sells it
  final String? isrc;
  final Duration? duration;

  /// What it describes, in the app
  final Object? item;
}

/// Says that the recording is another one, whatever its length.
const Set<String> _otherRecording = {
  'live', 'remix', 'acoustic', 'instrumental', 'karaoke', 'demo', 'cover', //
  'acappella', 'cappella', 'unplugged', 'slowed', 'sped', 'nightcore',
  'orchestral', 'dub', 'reprise', 'version',
};

/// Often left out by one of the services: the length has the last word.
const Set<String> _otherCut = {'edit', 'radio', 'mix', 'extended', 'club'};

/// Says nothing about the recording.
const Set<String> _packaging = {
  'remaster', 'remastered', 'remasterise', 'mono', 'stereo', 'bonus', //
  'explicit', 'clean', 'deluxe', 'edition', 'expanded', 'anniversary',
  'original', 'album', 'single', 'ep',
};

const Set<String> _guests = {'feat', 'ft', 'featuring', 'with', 'avec', 'from'};
const Set<String> _small = {
  'a', 'an', 'and', 'at', 'by', 'de', 'et', 'from', 'in', 'of', 'on', 'the', //
};

final RegExp _brackets = RegExp(r'\(([^()]*)\)|\[([^\[\]]*)\]');
final RegExp _dash = RegExp(r'\s+[-–—]\s+');
final RegExp _featuring =
    RegExp(r'\s(?:feat|ft|featuring)\.?\s.*$', caseSensitive: false);

/// "Song (feat. Someone) - Live at Home" is "Song", live, at home.
class ParsedTitle {
  ParsedTitle._(this.name, this.marks, this.details)
      : words = _wordsOf(name);

  factory ParsedTitle(String raw) {
    final List<String> asides = [];
    String name = raw.replaceAllMapped(_brackets, (m) {
      final String aside = m[1] ?? m[2] ?? '';
      if (!_isAside(aside)) return m[0]!;
      asides.add(aside);
      return ' ';
    });
    final List<String> parts = name.trim().split(_dash);
    name = parts.first;
    for (final String part in parts.skip(1)) {
      if (_isAside(part)) {
        asides.add(part);
      } else {
        name += ' - $part';
      }
    }
    name = name.replaceFirst(_featuring, '').replaceAll(RegExp(r'\s+'), ' ');

    final Set<String> marks = {};
    final Set<String> details = {};
    for (final String aside in asides) {
      final List<String> words = normalizeText(aside).split(' ');
      if (_guests.contains(words.first)) continue;
      // "Original Mix" is the track itself
      if (words.contains('original')) continue;
      final Set<String> others = words
          .where((w) =>
              !_otherRecording.contains(w) &&
              !_otherCut.contains(w) &&
              !_packaging.contains(w) &&
              !_small.contains(w) &&
              int.tryParse(w) == null)
          .toSet();
      final Set<String> found = {
        ...words.where((w) => _otherRecording.contains(w) && w != 'version'),
        ...words.where(_otherCut.contains),
        // "Album Version" is the track itself, "Taylor's Version" is not
        if (words.contains('version') && others.isNotEmpty) 'version',
      };
      if (found.isEmpty) continue;
      marks.addAll(found);
      details.addAll(others);
    }
    return ParsedTitle._(name.trim(), marks, details);
  }

  /// The title alone, as it is written
  final String name;
  final List<String> words;

  /// What makes it another recording: live, remix...
  final Set<String> marks;

  /// The place of the concert, the author of the remix...
  final Set<String> details;

  static List<String> _wordsOf(String text) {
    final List<String> words = normalizeText(text).split(' ')
      ..removeWhere((w) => w == 'and' || w == 'et' || w.isEmpty);
    // "÷" and "???" are titles too
    return words.isEmpty ? [text.trim().toLowerCase()] : words;
  }

  /// Whether what is between brackets, or after a dash, is not the title.
  static bool _isAside(String text) {
    final List<String> words = normalizeText(text).split(' ');
    if (_guests.contains(words.first)) return true;
    return words.any((w) =>
        _otherRecording.contains(w) ||
        _otherCut.contains(w) ||
        _packaging.contains(w));
  }
}

/// How well [found] matches [wanted], or null when it is something else.
int? scoreMatch(MusicMatch wanted, MusicMatch found) {
  final String isrc = plainIsrc(wanted.isrc);
  if (isrc.isNotEmpty && isrc == plainIsrc(found.isrc)) return 1000;

  final int? artists = _scoreArtists(wanted.artists, found.artists);
  if (artists == null) return null;

  final ParsedTitle a = ParsedTitle(wanted.title);
  final ParsedTitle b = ParsedTitle(found.title);
  final bool isExact = a.words.join(' ') == b.words.join(' ');
  if (!isExact && !_isCloseTitle(a.words, b.words)) return null;

  final int? gap = wanted.duration == null || found.duration == null
      ? null
      : (wanted.duration! - found.duration!).inSeconds.abs();
  final bool hasSameLength = gap != null && gap <= 3;

  final Set<String> difference =
      a.marks.union(b.marks).difference(a.marks.intersection(b.marks));
  if (difference.any(_otherRecording.contains)) return null;
  final bool isOtherAuthor = a.details.isNotEmpty &&
      b.details.isNotEmpty &&
      a.details.intersection(b.details).isEmpty;
  if (isOtherAuthor) return null;
  final bool isSameCut = difference.isEmpty;

  // Something is not the same: only the length can tell
  if ((!isExact || !isSameCut) && !hasSameLength) return null;

  int score = (isExact ? 100 : 60) + artists + (isSameCut ? 20 : 0);
  if (normalizeText(wanted.title) == normalizeText(found.title)) score += 10;
  if (gap != null) {
    score += switch (gap) { <= 3 => 20, <= 6 => 10, <= 15 => 0, _ => -20 };
  }
  return score;
}

/// The best of [found], first come first served, or null if none matches.
MusicMatch? bestMatch(MusicMatch wanted, Iterable<MusicMatch> found) {
  MusicMatch? best;
  int bestScore = 0;
  for (final MusicMatch candidate in found) {
    final int score = scoreMatch(wanted, candidate) ?? 0;
    if (score <= bestScore) continue;
    best = candidate;
    bestScore = score;
  }
  return best;
}

/// Written with dashes, or not.
String plainIsrc(String? isrc) =>
    (isrc ?? '').replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();

/// One artist in common is enough: services do not credit the same people.
int? _scoreArtists(List<String> wanted, List<String> found) {
  final List<String> a = wanted.map(plainArtist).toList()
    ..removeWhere((w) => w.isEmpty);
  final List<String> b = found.map(plainArtist).toList()
    ..removeWhere((w) => w.isEmpty);
  if (a.isEmpty) return 0;
  if (b.isEmpty) return null;
  if (a.first == b.first) return 45;
  if (a.any(b.contains)) return 40;
  final bool isPart = a.any((x) => b
      .any((y) => ' $x '.contains(' $y ') || ' $y '.contains(' $x ')));
  return isPart ? 25 : null;
}

/// "The Beatles" and "BEATLES" are the same.
String plainArtist(String name) {
  final String plain = normalizeText(name);
  if (plain.isEmpty) return name.trim().toLowerCase();
  return plain.startsWith('the ') ? plain.substring(4) : plain;
}

bool _isCloseTitle(List<String> a, List<String> b) {
  final List<String> short = a.length <= b.length ? a : b;
  final List<String> long = a.length <= b.length ? b : a;
  if (long.take(short.length).join(' ') == short.join(' ')) return true;
  final int common = short.where(long.contains).length;
  return common / long.length >= 0.75;
}
