import 'package:flutter/services.dart';

/// Why a page could not be read.
enum MusicFailure {
  /// Nothing was reached: no use in asking someone else
  network,

  /// YouTube answered with an error
  refused,

  /// The page is there, without what it should hold
  empty,

  /// The page no longer looks like what is expected
  changed,
}

class MusicPageException implements Exception {
  const MusicPageException(this.failure, this.message);

  final MusicFailure failure;
  final String? message;

  @override
  String toString() => 'InnerTubeX, ${failure.name}: $message';
}

/// The pages of YouTube Music, read by InnerTubeX on the side of Android.
///
/// They come as plain maps and lists: see MusicPages.kt for what they hold.
abstract final class InnerTubeX {
  static const MethodChannel _channel = MethodChannel('alchemy/music');

  /// YouTube recognizes a visitor by a number that it gives.
  static Future<void> forgetVisitor() async {
    try {
      await _channel.invokeMethod<void>('forgetVisitor');
    } on MissingPluginException {
      // Not on Android: nobody to forget
    }
  }

  static Future<T> ask<T>(String page, Map<String, Object?> about) async {
    try {
      final T? answer = await _channel.invokeMethod<T>(page, about);
      if (answer == null) {
        throw MusicPageException(MusicFailure.empty, page);
      }
      return answer;
    } on PlatformException catch (e) {
      throw MusicPageException(
        MusicFailure.values.asNameMap()[e.code] ?? MusicFailure.changed,
        e.message,
      );
    } on MissingPluginException catch (e) {
      throw MusicPageException(MusicFailure.changed, e.message);
    }
  }
}
