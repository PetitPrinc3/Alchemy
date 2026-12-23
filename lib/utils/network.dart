import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Why the app works offline.
enum OfflineReason {
  /// Not offline
  none,

  /// Offline mode turned on in the settings
  forced,

  /// Airplane mode, no signal...
  noNetwork,

  /// Connected to something, but Deezer does not answer: hotel Wi-Fi, tunnel...
  unreachable,

  /// The network works, but the session was refused
  signedOut,

  /// Used without an account, for the music of the phone
  noAccount,
}

enum SignInResult { success, refused, failed }

/// Request made while offline: refused at once instead of waiting for a timeout.
class OfflineException implements Exception {
  const OfflineException();

  @override
  String toString() => 'The app is offline';
}

/// Knows at any time whether the account can be reached.
///
/// It used to be decided once, at startup: losing the network left every screen
/// waiting for a timeout, and getting it back changed nothing until the next
/// start. Now the state follows the network, failed requests included, and what
/// was done offline is sent when the network returns.
class NetworkMonitor extends ChangeNotifier {
  NetworkMonitor({
    required this.hasInterface,
    required this.canReach,
    required this.signIn,
    this.interfaceChanges = const Stream.empty(),
    this.firstRetry = const Duration(seconds: 5),
    this.lastRetry = const Duration(minutes: 2),
  });

  /// Whether the device is connected to anything
  final Future<bool> Function() hasInterface;

  /// Whether the server answers, checked with a short timeout
  final Future<bool> Function() canReach;
  final Future<SignInResult> Function() signIn;
  final Stream<void> interfaceChanges;
  final Duration firstRetry;
  final Duration lastRetry;

  /// Called each time the account becomes reachable, first time included
  final List<FutureOr<void> Function()> onOnline = [];

  bool? _isOnline;
  bool _isForced = false;
  bool _isStarted = false;
  bool _isSignedIn = false;
  OfflineReason _reason = OfflineReason.none;
  StreamSubscription<void>? _changes;
  Timer? _retry;
  int _attempts = 0;
  Future<void>? _check;
  bool _checkAgain = false;
  final Completer<void> _ready = Completer<void>();

  /// Null until the first check is over
  bool get isKnown => _isOnline != null;
  bool get isOnline => _isOnline ?? false;
  bool get isOffline => _isOnline == false;
  bool get isForced => _isForced;
  OfflineReason get reason => _reason;

  /// Completes once the state is known.
  Future<void> get ready => _ready.future;

  Future<void> start({bool forced = false}) {
    _isStarted = true;
    _isForced = forced;
    _changes ??= interfaceChanges.listen((_) => check());
    return check();
  }

  /// Nobody to connect to: only what is on the device, until [start].
  void startWithoutAccount() {
    _isStarted = false;
    _set(OfflineReason.noAccount);
  }

  /// Turns the offline mode on or off by hand.
  Future<void> setForced(bool value) {
    _isForced = value;
    return check();
  }

  /// The session was replaced: sign in again at the next check.
  void forgetSession() => _isSignedIn = false;

  /// The user logged out: nothing is known, and nothing is tried, until
  /// [start].
  void reset() {
    _retry?.cancel();
    _isStarted = false;
    _isForced = false;
    _isSignedIn = false;
    _isOnline = null;
    _reason = OfflineReason.none;
    _attempts = 0;
    notifyListeners();
  }

  /// A request failed for a network reason. Tells a real outage from a hiccup.
  void reportFailure() {
    if (isOnline && _check == null) check();
  }

  Future<void> check() {
    if (!_isStarted) return Future.value();
    final Future<void>? running = _check;
    if (running != null) {
      // Something changed since it started: its answer may be outdated
      _checkAgain = true;
      return running;
    }
    return _check = _runCheck().whenComplete(() => _check = null);
  }

  Future<void> _runCheck() async {
    do {
      _checkAgain = false;
      OfflineReason reason;
      try {
        reason = await _findReason();
      } catch (e) {
        Logger.root.warning('Network check failed: $e');
        reason = OfflineReason.unreachable;
      }
      if (!_checkAgain && _isStarted) _set(reason);
    } while (_checkAgain && _isStarted);
  }

  Future<OfflineReason> _findReason() async {
    if (_isForced) return OfflineReason.forced;
    if (!await hasInterface()) return OfflineReason.noNetwork;
    if (!await canReach()) return OfflineReason.unreachable;
    if (_isSignedIn) return OfflineReason.none;
    switch (await signIn()) {
      case SignInResult.success:
        _isSignedIn = true;
        return OfflineReason.none;
      case SignInResult.refused:
        return OfflineReason.signedOut;
      case SignInResult.failed:
        return OfflineReason.unreachable;
    }
  }

  void _set(OfflineReason reason) {
    final bool isOnline = reason == OfflineReason.none;
    final bool hasChanged = isOnline != _isOnline || reason != _reason;
    final bool isBack = isOnline && _isOnline != true;
    _isOnline = isOnline;
    _reason = reason;
    if (!_ready.isCompleted) _ready.complete();

    _retry?.cancel();
    if (isOnline) {
      _attempts = 0;
    } else if (!_isForced && _isStarted) {
      _scheduleRetry();
    }

    if (hasChanged) {
      Logger.root.info(isOnline ? 'Online' : 'Offline: ${reason.name}');
      notifyListeners();
    }
    if (isBack) {
      for (final FutureOr<void> Function() task in List.of(onOnline)) {
        Future.sync(task).catchError((Object e, StackTrace st) {
          Logger.root.warning('Task failed when back online', e, st);
        });
      }
    }
  }

  /// The system does not always tell when a network starts to work: tries again
  /// on its own, less and less often.
  void _scheduleRetry() {
    final Duration delay = Duration(
      milliseconds: min(
        firstRetry.inMilliseconds * pow(2, min(_attempts, 10)).toInt(),
        lastRetry.inMilliseconds,
      ),
    );
    _attempts++;
    _retry = Timer(delay, check);
  }

  @override
  void dispose() {
    _changes?.cancel();
    _retry?.cancel();
    super.dispose();
  }
}
