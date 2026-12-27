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

/// Where the Google account of the user stands.
class AccountState {
  const AccountState({this.isSignedIn = false, this.name, this.problem});

  final bool isSignedIn;
  final String? name;

  /// Why YouTube no longer takes it, or null: `signedOut` or `unverified`
  final String? problem;
}

/// The Google account of the user, for the tracks that YouTube only gives to
/// adults. Its session stays on the side of Android: see GoogleAccount.kt.
abstract final class AccountChannel {
  static const MethodChannel _channel = MethodChannel('alchemy/account');

  static Future<AccountState> _state(String method, [Object? about]) async {
    final Map<String, Object?>? state =
        await _channel.invokeMapMethod<String, Object?>(method, about);
    return AccountState(
      isSignedIn: state?['isSignedIn'] == true,
      name: state?['name'] as String?,
      problem: state?['problem'] as String?,
    );
  }

  static Future<AccountState> state() => _state('state');

  /// Whether to call it when YouTube refuses a track because of its age limit.
  static Future<AccountState> use(bool value) => _state('use', value);

  static Future<AccountState> signOut() => _state('signOut');

  /// Opens the page of Google. Null once it is done, or `cancelled`, `noPage` if
  /// this phone cannot show it, `notKept` if the session could not be saved.
  static Future<String?> signIn({
    required String title,
    required String close,
    required String wait,
    required int background,
    required int text,
    required int secondary,
    required int accent,
    required bool isDark,
  }) =>
      _channel.invokeMethod<String>('signIn', {
        'title': title,
        'close': close,
        'wait': wait,
        'background': background,
        'text': text,
        'secondary': secondary,
        'accent': accent,
        'isDark': isDark,
      });

  /// Why YouTube does not give [video] to this account, or null if it does.
  static Future<String?> check(String video) =>
      _channel.invokeMethod<String>('check', video);
}
