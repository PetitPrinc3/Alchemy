import 'package:flutter/services.dart';

/// Something in a folder of the phone, or the folder itself.
typedef FolderItem = ({String address, String name, int size});

/// A folder that the user chooses, to keep copies of their library. Android opens
/// this one to the app, and no other.
class CopyFolder {
  static const MethodChannel _channel = MethodChannel('alchemy/copies');

  static FolderItem _item(Map<Object?, Object?> item) => (
        address: item['address']! as String,
        name: '${item['name']}',
        size: (item['size'] as num?)?.toInt() ?? 0,
      );

  /// Shows the folders of the phone. Null if the user leaves.
  Future<FolderItem?> choose() async {
    final Map<Object?, Object?>? chosen =
        await _channel.invokeMethod<Map<Object?, Object?>>('choose');
    return chosen == null ? null : _item(chosen);
  }

  /// The model of the phone.
  Future<String> phone() async =>
      await _channel.invokeMethod<String>('phone') ?? '';

  /// Puts the file at [path] in the [folder], and checks that it can be read.
  Future<void> write(String folder, String path, String name) =>
      _channel.invokeMethod(
          'write', {'folder': folder, 'path': path, 'name': name});

  Future<List<FolderItem>> list(String folder) async => [
        for (final Object? item in await _channel
                .invokeMethod<List<Object?>>('list', {'folder': folder}) ??
            const [])
          _item(item! as Map<Object?, Object?>),
      ];

  /// Copies a file of the folder to [path].
  Future<void> read(String file, String path) =>
      _channel.invokeMethod('read', {'file': file, 'path': path});

  Future<void> delete(String file) =>
      _channel.invokeMethod('delete', {'file': file});

  /// Whether the folder is no longer there, or no longer allowed. Otherwise it is
  /// worth trying again.
  static bool isGone(Object error) =>
      error is PlatformException && error.code == 'GONE';
}
