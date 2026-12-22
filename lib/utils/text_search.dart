/// Search that forgives accents, case, punctuation and one typo per word.
library;

const Map<String, String> _plain = {
  'àáâãäåāăą': 'a',
  'çćĉċč': 'c',
  'ďđ': 'd',
  'èéêëēĕėęě': 'e',
  'ĝğġģ': 'g',
  'ĥħ': 'h',
  'ìíîïĩīĭįı': 'i',
  'ĵ': 'j',
  'ķ': 'k',
  'ĺļľŀł': 'l',
  'ñńņňŋ': 'n',
  'òóôõöøōŏő': 'o',
  'ŕŗř': 'r',
  'śŝşšș': 's',
  'ţťŧț': 't',
  'ùúûüũūŭůűų': 'u',
  'ŵ': 'w',
  'ýÿŷ': 'y',
  'źżž': 'z',
  'æ': 'ae',
  'œ': 'oe',
  'ß': 'ss',
  '\'’`´': '',
};

final Map<int, String> _replacements = {
  for (final MapEntry(key: letters, value: plain) in _plain.entries)
    for (final int rune in letters.runes) rune: plain,
};

final RegExp _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// "Beyoncé – Déjà Vu" becomes "beyonce deja vu".
String normalizeText(String text) {
  final StringBuffer out = StringBuffer();
  for (final int rune in text.toLowerCase().runes) {
    out.write(_replacements[rune] ?? String.fromCharCode(rune));
  }
  return out.toString().replaceAll(_separators, ' ').trim();
}

/// How well [query] matches, or 0 if it does not. Every word must be found, in
/// the [title] or in the [context]: artist, album... All three normalized.
int matchScore(String query, String title, [String context = '']) {
  if (query.isEmpty) return 0;
  if (title == query) return 100;
  if (title.startsWith(query)) return 90;
  if (' $title'.contains(' $query')) return 80;

  final List<String> titleWords = title.split(' ');
  final List<String> contextWords = context.split(' ');
  int score = 0;
  final List<String> words = query.split(' ');
  for (final String word in words) {
    if (titleWords.any((w) => w.startsWith(word))) {
      score += 70;
    } else if (contextWords.any((w) => w.startsWith(word))) {
      score += 50;
    } else if (title.contains(word) || context.contains(word)) {
      score += 35;
    } else if (word.length >= 4 &&
        (titleWords.any((w) => _isClose(word, w)) ||
            contextWords.any((w) => _isClose(word, w)))) {
      score += 20;
    } else {
      return 0;
    }
  }
  return score ~/ words.length;
}

/// Same word with one letter wrong, missing, added or swapped.
bool _isClose(String a, String b) {
  // The end of the word may not be typed yet
  final String other =
      b.length > a.length + 1 ? b.substring(0, a.length + 1) : b;
  return _distanceIsOne(a, other) ||
      (other.length > a.length &&
          _distanceIsOne(a, other.substring(0, a.length)));
}

bool _distanceIsOne(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  int i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  final String restA = a.substring(i);
  final String restB = b.substring(i);
  if (restA.isEmpty || restB.isEmpty) return restA.length + restB.length <= 1;
  if (restA.substring(1) == restB.substring(1)) return true;
  if (restA.substring(1) == restB || restA == restB.substring(1)) return true;
  return restA.length > 1 &&
      restB.length > 1 &&
      restA[0] == restB[1] &&
      restA[1] == restB[0] &&
      restA.substring(2) == restB.substring(2);
}
