import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The files of a ZIP archive, found from its table of contents. They are only
/// unpacked when they are read: an archive of personal data holds much more than
/// music.
class ZipReader {
  ZipReader(Uint8List bytes) : _bytes = bytes {
    final ByteData data = _data = ByteData.sublistView(bytes);
    // The table is at the end, before a comment that is almost always empty
    int end = bytes.length - 22;
    final int last = end - 0xffff;
    while (end >= 0 &&
        end > last &&
        data.getUint32(end, Endian.little) != _end) {
      end--;
    }
    if (end < 0 || data.getUint32(end, Endian.little) != _end) {
      throw const FormatException('Not a ZIP file');
    }
    final int count = data.getUint16(end + 10, Endian.little);
    int at = data.getUint32(end + 16, Endian.little);
    if (at == 0xffffffff) throw const FormatException('ZIP file over 4 GB');
    for (int i = 0; i < count; i++) {
      if (data.getUint32(at, Endian.little) != 0x02014b50) break;
      final int nameLength = data.getUint16(at + 28, Endian.little);
      final int extra = data.getUint16(at + 30, Endian.little);
      final int comment = data.getUint16(at + 32, Endian.little);
      final String name = utf8.decode(
        Uint8List.sublistView(bytes, at + 46, at + 46 + nameLength),
        allowMalformed: true,
      );
      _entries[name] = (
        method: data.getUint16(at + 10, Endian.little),
        size: data.getUint32(at + 20, Endian.little),
        header: data.getUint32(at + 42, Endian.little),
      );
      at += 46 + nameLength + extra + comment;
    }
  }

  static const int _end = 0x06054b50;

  static bool isZip(Uint8List bytes) =>
      bytes.length > 22 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4b &&
      (bytes[2] == 3 || bytes[2] == 5);

  final Uint8List _bytes;
  late final ByteData _data;
  final Map<String, ({int method, int size, int header})> _entries = {};

  Iterable<String> get names => _entries.keys;

  /// Null if there is no such file.
  Uint8List? read(String name) {
    final entry = _entries[name];
    if (entry == null) return null;
    final int start =
        entry.header +
        30 +
        _data.getUint16(entry.header + 26, Endian.little) +
        _data.getUint16(entry.header + 28, Endian.little);
    final Uint8List content = Uint8List.sublistView(
      _bytes,
      start,
      start + entry.size,
    );
    return switch (entry.method) {
      0 => content,
      8 => Uint8List.fromList(ZLibDecoder(raw: true).convert(content)),
      _ => null, // Never seen in these files
    };
  }

  String? text(String name) {
    final Uint8List? data = read(name);
    return data == null ? null : utf8.decode(data, allowMalformed: true);
  }
}
