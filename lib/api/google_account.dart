import 'package:alchemy_music/alchemy_music.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// The Google account that the user may give for the tracks with an age limit.
/// Nothing else is asked with it.
class GoogleAccount extends ChangeNotifier {
  /// Why a track does not play, even with an account.
  static const Set<String> failures = {
    'signedOut',
    'unverified',
    'account',
    'unread',
  };

  AccountState _state = const AccountState();

  bool get isSignedIn => _state.isSignedIn;
  String? get name => _state.name;

  /// `signedOut` when the session is over, `unverified` when YouTube does not
  /// know the age of the user
  String? get problem => _state.problem;

  /// Whether a track with an age limit can be read.
  bool get isReady => isSignedIn && problem == null;

  bool _isChecking = false;
  bool get isChecking => _isChecking;

  Future<void> _follow(Future<AccountState> Function() ask) async {
    try {
      _state = await ask();
      notifyListeners();
    } catch (e) {
      Logger.root.warning('Google account: $e');
    }
  }

  Future<void> refresh() => _follow(AccountChannel.state);

  /// Whether the user wants it for what YouTube refuses.
  Future<void> use(bool value) => _follow(() => AccountChannel.use(value));

  Future<void> signOut() => _follow(AccountChannel.signOut);

  /// Whether YouTube gives [video] to this account: `true`, `false`, or null if
  /// that says nothing about the account.
  Future<bool?> check(String video) async {
    _isChecking = true;
    notifyListeners();
    String? refusal;
    try {
      refusal = await AccountChannel.check(video);
    } catch (e) {
      refusal = '$e';
    }
    if (refusal != null) Logger.root.info('Google account, $video: $refusal');
    _isChecking = false;
    await refresh();
    return refusal == null
        ? true
        : problem != null
            ? false
            : null;
  }
}

final GoogleAccount googleAccount = GoogleAccount();
