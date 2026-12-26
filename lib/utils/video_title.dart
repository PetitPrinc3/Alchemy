/// What a music video is about: its title says more than the one of the song.
library;

import 'text_search.dart';
import 'track_match.dart';

/// Said of a video, never of a recording
const Set<String> _ofVideo = {
  'official', 'officiel', 'officielle', 'oficial', 'offizielles', //
  'offizieller', 'ufficiale', 'video', 'videoclip', 'clip', 'mv', 'lyric',
  'lyrics', 'paroles', 'letra', 'testo', 'visualizer', 'visualiser',
  'visualizador', 'hd', 'hq', '4k', 'uhd', '8k', '1080p', '720p', 'audio',
  'musicvideo', 'remasterizado',
};

/// Says nothing next to them: "Official Music Video", "with Lyrics"
const Set<String> _around = {
  'music', 'musique', 'musical', 'musica', 'musik', 'the', 'with', 'avec', //
  'con', 'full', 'new', 'original', 'version',
};

/// Enough by themselves at the end of a title: "Halo HD"
const Set<String> _alone = {
  'mv', 'hd', 'hq', '4k', 'uhd', '8k', '1080p', '720p', 'lyrics', //
  'visualizer', 'visualiser', 'videoclip', 'musicvideo',
};

final RegExp _mv = RegExp(r'\bM\s?/\s?V\b', caseSensitive: false);
final RegExp _brackets = RegExp(r'[(\[【「]([^()\[\]【】「」]*)[)\]】」]');
final RegExp _parts = RegExp(r'\s*(?:\||//|｜)\s*');
final RegExp _dash = RegExp(r'\s+[-–—]\s+');
final RegExp _quoted = RegExp('["“«‘\']([^"”»’\']{2,})["”»’\']');
final RegExp _spaces = RegExp(r'\s+');

bool _isOnlyAbout(String text) {
  final List<String> words = normalizeText(text).split(' ');
  return words.any(_ofVideo.contains) &&
      words.every((w) => _ofVideo.contains(w) || _around.contains(w));
}

/// "Official Live Video" is still "Live".
String _withoutVideo(String text) {
  final List<String> words = text.trim().split(_spaces);
  if (!words.any((w) => _ofVideo.contains(normalizeText(w)))) {
    return text.trim();
  }
  return words.where((w) {
    final String plain = normalizeText(w);
    return !_ofVideo.contains(plain) && !_around.contains(plain);
  }).join(' ');
}

String _withoutEnd(String text) {
  final List<String> words = text.trim().split(_spaces);
  int end = words.length;
  while (end > 1) {
    final String word = normalizeText(words[end - 1]);
    if (word.isNotEmpty && !_ofVideo.contains(word) && !_around.contains(word)) {
      break;
    }
    end--;
  }
  final Iterable<String> cut = words.skip(end).map(normalizeText);
  // "Killed the Video" is a title. "Halo Official Video" is not
  final bool isAbout = cut.where(_ofVideo.contains).length > 1 ||
      cut.any(_alone.contains);
  return (isAbout ? words.take(end) : words).join(' ');
}

/// The songs that a video can be about, the most likely first: "Ida - Sel (Clip
/// officiel) [4K]" is "Sel", by Ida.
List<MusicMatch> songsOfVideo(
  String title, {
  List<String> artists = const [],
  Duration? duration,
}) {
  String text = title.replaceAll(_mv, 'MV').replaceAllMapped(_brackets, (m) {
    final String aside = _withoutVideo(m[1]!);
    return aside.isEmpty ? ' ' : '(${aside.trim()})';
  });

  final List<String> names = [
    for (final String a in artists)
      if (normalizeText(a) case final String name when name.isNotEmpty) name,
  ];
  // "Ida ft. Olga" is one of them, too
  bool isArtist(String text) {
    final String plain = ' ${normalizeText(text)} ';
    return names.any((n) => plain.contains(' $n ') || ' $n '.contains(plain));
  }

  final List<String> segments = [
    for (final String part in text.split(_parts))
      if (part.trim().isNotEmpty && !_isOnlyAbout(part)) part.trim(),
  ];
  if (segments.length > 1) segments.removeWhere(isArtist);
  text = segments.firstOrNull ?? title;

  final List<String> parts = [
    for (final String part in text.split(_dash))
      if (!_isOnlyAbout(part) && part.trim().isNotEmpty) _withoutEnd(part),
  ];
  if (parts.isEmpty) parts.add(title);
  MusicMatch song(Iterable<String> parts, List<String> by) => MusicMatch(
    title: parts.join(' - ').replaceAll(_spaces, ' ').trim(),
    artists: by,
    duration: duration,
  );

  if (parts.length == 1) {
    // "Ida 'Sel' MV"
    final RegExpMatch? name = _quoted.firstMatch(parts.first);
    return name != null && isArtist(parts.first.substring(0, name.start))
        ? [song([name[1]!], artists)]
        : [song(parts, artists)];
  }
  if (isArtist(parts.first)) return [song(parts.skip(1), artists)];
  if (isArtist(parts.last)) {
    return [song(parts.take(parts.length - 1), artists)];
  }
  return [
    // "Halo - Live at Home": the first part is the title already
    if (ParsedTitle(parts.join(' - ')).marks.isEmpty)
      // Put there by somebody else than the artist
      song(parts.skip(1), [parts.first]),
    song(parts, artists),
  ];
}
