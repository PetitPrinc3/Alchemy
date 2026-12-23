import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether the music of the phone can be read, and how to ask for it.
@immutable
class PhoneMusicAccess {
  const PhoneMusicAccess({required this.isGranted, required this.sdk});

  final bool isGranted;

  /// Version of Android: the permission is not the same since 33
  final int sdk;
}

/// A music file of the phone, with what its tags say.
@immutable
class PhoneMusicFile {
  const PhoneMusicFile({
    required this.id,
    required this.path,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.track = 0,
    this.year = 0,
    this.duration = Duration.zero,
    this.size = 0,
    this.mimeType = '',
    this.added = 0,
    this.modified = 0,
  });

  /// In the order of `PhoneMusic.java`
  factory PhoneMusicFile.fromRow(List<Object?> row) {
    int number(int i) => (row[i] as num?)?.toInt() ?? 0;
    // Android writes this when a tag is missing
    String? text(int i) {
      final String value = i < row.length ? '${row[i] ?? ''}'.trim() : '';
      return value.isEmpty || value == '<unknown>' ? null : value;
    }

    return PhoneMusicFile(
      id: number(0),
      title: text(1),
      artist: text(2),
      album: text(3),
      track: number(4),
      year: number(5),
      duration: Duration(milliseconds: number(6)),
      size: number(7),
      mimeType: text(8) ?? '',
      added: number(9),
      modified: number(10),
      path: text(11) ?? '',
      albumArtist: text(12),
    );
  }

  /// Given by Android. Changes if the phone lists its files again from scratch.
  final int id;
  final String path;
  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;

  /// Disc and number: 2003 is the third of the second disc
  final int track;
  final int year;
  final Duration duration;

  /// In bytes
  final int size;
  final String mimeType;

  /// In seconds, since 1970
  final int added;
  final int modified;

  /// Address that the player can read
  String get uri => 'content://media/external/audio/media/$id';
}

/// Bridge to the music files of the phone. Only reads them.
class PhoneMusic {
  static const MethodChannel _channel = MethodChannel('alchemy/phone_music');

  /// Called when files were added, changed or removed, once [scan] was called.
  void listen(VoidCallback onChanged) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'changed') onChanged();
      });

  Future<PhoneMusicAccess> access() async {
    final Map<String, Object?>? access =
        await _channel.invokeMapMethod<String, Object?>('access');
    return PhoneMusicAccess(
      isGranted: access?['granted'] == true,
      sdk: access?['sdk'] as int? ?? 0,
    );
  }

  /// Every music file. Throws without the permission.
  Future<List<PhoneMusicFile>> scan() async => [
        for (final Object? row
            in await _channel.invokeListMethod<Object?>('scan') ?? const [])
          PhoneMusicFile.fromRow(row! as List<Object?>),
      ];

  /// Path of a copy of the cover of a file, or null if it has none. [version]
  /// is its date: a changed file is read again.
  Future<String?> cover(int id, int version) => _channel
      .invokeMethod<String>('cover', {'id': id, 'version': version});
}
