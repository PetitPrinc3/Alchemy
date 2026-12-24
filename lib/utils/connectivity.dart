import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../api/http_client.dart';
import 'network.dart';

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
          'music.youtube.com',
          443,
          timeout: const Duration(seconds: 4),
        );
        socket.destroy();
        return true;
      } catch (_) {
        return false;
      }
    },
    interfaceChanges: connectivity.onConnectivityChanged,
  );
  onRequestFailed = monitor.reportFailure;
  isRequestBlocked = () => monitor.isOffline;
  return monitor;
}

/// Whether the network works. Waits for the first check at startup.
Future<bool> isConnected() async {
  await network.ready;
  return network.isOnline;
}
