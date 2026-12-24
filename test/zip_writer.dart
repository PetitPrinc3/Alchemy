import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A ZIP file of texts, or of other ZIP files.
Uint8List writeZip(Map<String, Object> files, {bool isDeflated = false}) {
  final BytesBuilder out = BytesBuilder();
  final BytesBuilder table = BytesBuilder();
  Uint8List numbers(List<(int value, int size)> values) => Uint8List.fromList([
    for (final (int value, int size) in values)
      for (int i = 0; i < size; i++) (value >> (8 * i)) & 0xff,
  ]);
  for (final MapEntry(key: name, value: content) in files.entries) {
    final List<int> plain = content is String
        ? utf8.encode(content)
        : content as Uint8List;
    final List<int> data = isDeflated
        ? ZLibCodec(raw: true).encode(plain)
        : plain;
    final List<int> path = utf8.encode(name);
    final List<(int, int)> about = [
      (20, 2), (0, 2), (isDeflated ? 8 : 0, 2), (0, 4), (0, 4), //
      (data.length, 4), (plain.length, 4), (path.length, 2), (0, 2),
    ];
    table
      ..add(
        numbers([
          (0x02014b50, 4), (20, 2), ...about, (0, 2), (0, 2), (0, 2), //
          (0, 4), (out.length, 4),
        ]),
      )
      ..add(path);
    out
      ..add(numbers([(0x04034b50, 4), ...about]))
      ..add(path)
      ..add(data);
  }
  final int start = out.length;
  final int size = table.length;
  out
    ..add(table.takeBytes())
    ..add(
      numbers([
        (0x06054b50, 4), (0, 4), (files.length, 2), (files.length, 2), //
        (size, 4), (start, 4), (0, 2),
      ]),
    );
  return out.takeBytes();
}
