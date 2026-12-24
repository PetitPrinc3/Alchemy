/// Reads and writes CSV files, whatever separates their cells.
library;

const int _quote = 0x22;
const int _cr = 0x0d;
const int _lf = 0x0a;

/// Row by row: some of these files weigh tens of megabytes.
Iterable<List<String>> csvRows(String text) sync* {
  int at = text.startsWith('\uFEFF') ? 1 : 0;
  final int separator = _separatorOf(text, at);
  final int length = text.length;
  List<String> row = [];
  while (at < length) {
    String cell;
    if (text.codeUnitAt(at) == _quote) {
      int from = ++at;
      final StringBuffer parts = StringBuffer();
      while (true) {
        final int end = text.indexOf('"', at);
        if (end < 0) {
          parts.write(text.substring(from));
          at = length;
          break;
        }
        parts.write(text.substring(from, end));
        at = end + 1;
        if (at >= length || text.codeUnitAt(at) != _quote) break;
        // Two in a row are one of the text
        parts.write('"');
        from = ++at;
      }
      cell = parts.toString();
    } else {
      final int from = at;
      while (at < length) {
        final int c = text.codeUnitAt(at);
        if (c == separator || c == _cr || c == _lf) break;
        at++;
      }
      cell = text.substring(from, at);
    }
    row.add(cell);
    // Whatever follows a closing quote is not part of anything
    while (at < length) {
      final int c = text.codeUnitAt(at);
      if (c == separator || c == _cr || c == _lf) break;
      at++;
    }
    if (at < length && text.codeUnitAt(at) == separator) {
      at++;
      if (at == length) row.add('');
      continue;
    }
    if (row.any((c) => c.trim().isNotEmpty)) yield row;
    row = [];
    while (at < length &&
        (text.codeUnitAt(at) == _cr || text.codeUnitAt(at) == _lf)) {
      at++;
    }
  }
  if (row.any((c) => c.trim().isNotEmpty)) yield row;
}

/// The one that comes back the most in the headings.
int _separatorOf(String text, int from) {
  final int end = text.indexOf(RegExp('[\r\n]'), from);
  final String heads = text.substring(from, end < 0 ? null : end);
  int count(String c) => c.allMatches(heads).length;
  return const [
    ',',
    ';',
    '\t',
  ].reduce((best, c) => count(c) > count(best) ? c : best).codeUnitAt(0);
}

String writeCsv(Iterable<List<String?>> rows) => [
  for (final List<String?> row in rows)
    row
        .map((c) {
          final String cell = c ?? '';
          return cell.contains(RegExp('[",\r\n]'))
              ? '"${cell.replaceAll('"', '""')}"'
              : cell;
        })
        .join(','),
].join('\r\n');
