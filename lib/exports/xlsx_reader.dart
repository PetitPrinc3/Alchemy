import 'dart:typed_data';

import 'zip_reader.dart';

/// Reads the text of a spreadsheet: every sheet, as rows of cells. Nothing else
/// of the format matters here, so that no package is needed for it.
///
/// Only the sheets that [wanted] keeps are read: the listening history of ten
/// years takes a while, and the others have nothing to do here.
Map<String, List<List<String>>> readXlsx(
  Uint8List bytes, {
  bool Function(String sheet)? wanted,
}) {
  final ZipReader files = ZipReader(bytes);
  final String? Function(String name) text = files.text;
  final String? book = text('xl/workbook.xml');
  if (book == null) throw const FormatException('Not a spreadsheet');
  final Map<String, String> targets = {
    for (final RegExpMatch m in RegExp(
      r'<Relationship\s[^>]*>',
    ).allMatches(text('xl/_rels/workbook.xml.rels') ?? ''))
      _attribute(m[0]!, 'Id') ?? '': _attribute(m[0]!, 'Target') ?? '',
  };
  final List<String> shared = [
    for (final RegExpMatch m in RegExp(
      r'<si>([\s\S]*?)</si>|<si/>',
    ).allMatches(text('xl/sharedStrings.xml') ?? ''))
      _words(m[1] ?? ''),
  ];
  return {
    for (final RegExpMatch m in RegExp(r'<sheet\s[^>]*>').allMatches(book))
      if (targets[_attribute(m[0]!, 'r:id')] case final String target
          when wanted?.call(_unescape(_attribute(m[0]!, 'name') ?? '')) ?? true)
        _unescape(_attribute(m[0]!, 'name') ?? ''): _rows(
          text(target.startsWith('/') ? target.substring(1) : 'xl/$target') ??
              '',
          shared,
        ),
  };
}

List<List<String>> _rows(String sheet, List<String> shared) {
  final RegExp cell = RegExp(r'<c(\s[^>]*?)?(?:/>|>([\s\S]*?)</c>)');
  final RegExp value = RegExp(r'<v(?:\s[^>]*)?>([\s\S]*?)</v>');
  return [
    for (final RegExpMatch row in RegExp(
      r'<row(?:\s[^>]*)?>([\s\S]*?)</row>',
    ).allMatches(sheet))
      () {
        final List<String> cells = [];
        for (final RegExpMatch m in cell.allMatches(row[1]!)) {
          final String about = m[1] ?? '';
          // Empty cells are left out: "C7" tells how many
          final int column = _columnOf(_attribute(about, 'r'));
          while (column >= 0 && cells.length < column) {
            cells.add('');
          }
          final String content = m[2] ?? '';
          final String raw = _unescape(value.firstMatch(content)?[1] ?? '');
          cells.add(switch (_attribute(about, 't')) {
            's' => shared.elementAtOrNull(int.tryParse(raw) ?? -1) ?? '',
            'inlineStr' => _words(content),
            _ => raw,
          });
        }
        return cells;
      }(),
  ];
}

/// "C7" is the third one, counted from 0.
int _columnOf(String? place) {
  int column = 0;
  for (final int c in (place ?? '').codeUnits) {
    if (c < 65 || c > 90) break;
    column = column * 26 + c - 64;
  }
  return column - 1;
}

String _words(String xml) => RegExp(
  r'<t(?:\s[^>]*)?>([\s\S]*?)</t>',
).allMatches(xml).map((m) => _unescape(m[1]!)).join();

String? _attribute(String tag, String name) =>
    RegExp('(?:^|\\s)$name="([^"]*)"').firstMatch(tag)?[1];

String _unescape(String text) => text.contains('&')
    ? text.replaceAllMapped(
        RegExp(r'&(?:#(x?)([0-9a-fA-F]+)|amp|lt|gt|quot|apos);'),
        (m) => switch (m[0]!) {
          '&amp;' => '&',
          '&lt;' => '<',
          '&gt;' => '>',
          '&quot;' => '"',
          '&apos;' => "'",
          _ => String.fromCharCode(
            int.parse(m[2]!, radix: m[1]!.isEmpty ? 10 : 16),
          ),
        },
      )
    : text;
