import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../api/deezer.dart';
import '../api/http_client.dart';
import 'network.dart';

/// Marks the requests that find out whether the network works: they must go
/// through while everything else is refused.
const Object _checkZone = #networkCheck;

final NetworkMonitor network = _createMonitor();

NetworkMonitor _createMonitor() {
  final Connectivity connectivity = Connectivity();
  final NetworkMonitor monitor = NetworkMonitor(
    hasInterface: () async {
      final List<ConnectivityResult> results =
          await connectivity.checkConnectivity();
      return results.any((r) => r != ConnectivityResult.none);
    },
    canReach: () async {
      try {
        final Socket socket = await Socket.connect(
          'www.deezer.com',
          443,
          timeout: const Duration(seconds: 4),
        );
        socket.destroy();
        return true;
      } catch (_) {
        return false;
      }
    },
    signIn: () => runZoned(
      deezerAPI.signIn,
      zoneValues: {_checkZone: true},
    ),
    interfaceChanges: connectivity.onConnectivityChanged,
  );
  onRequestFailed = monitor.reportFailure;
  // Without an account, lyrics can still be looked for
  isRequestBlocked = () =>
      monitor.isOffline &&
      monitor.reason != OfflineReason.noAccount &&
      Zone.current[_checkZone] != true;
  return monitor;
}

/// Whether the account can be reached. Waits for the first check at startup.
Future<bool> isConnected() async {
  await network.ready;
  return network.isOnline;
}
