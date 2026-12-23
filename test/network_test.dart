import 'dart:async';

import 'package:alchemy/utils/network.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late bool hasInterface;
  late bool canReach;
  late SignInResult session;
  late int signIns;
  late StreamController<void> changes;
  late NetworkMonitor network;

  setUp(() {
    hasInterface = canReach = true;
    session = SignInResult.success;
    signIns = 0;
    changes = StreamController.broadcast();
    network = NetworkMonitor(
      hasInterface: () async => hasInterface,
      canReach: () async => canReach,
      signIn: () async {
        signIns++;
        return session;
      },
      interfaceChanges: changes.stream,
      firstRetry: const Duration(milliseconds: 20),
      lastRetry: const Duration(milliseconds: 40),
    );
  });
  tearDown(() {
    network.dispose();
    changes.close();
  });

  Future<void> wait([int ms = 5]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('is unknown, then online', () async {
    expect(network.isKnown, false);
    expect(network.isOffline, false);
    await network.start();
    expect(network.isOnline, true);
    expect(network.reason, OfflineReason.none);
  });

  test('tells a missing network from a Wi-Fi without internet', () async {
    hasInterface = false;
    await network.start();
    expect(network.reason, OfflineReason.noNetwork);
    hasInterface = true;
    canReach = false;
    await network.check();
    expect(network.reason, OfflineReason.unreachable);
    expect(signIns, 0);
  });

  test('follows the network, and signs in only once', () async {
    await network.start();
    hasInterface = false;
    changes.add(null);
    await wait();
    expect(network.isOffline, true);
    hasInterface = true;
    changes.add(null);
    await wait();
    expect(network.isOnline, true);
    expect(signIns, 1);
  });

  test('comes back on its own when the system says nothing', () async {
    canReach = false;
    await network.start();
    expect(network.isOffline, true);
    canReach = true;
    await wait(80);
    expect(network.isOnline, true);
  });

  test('a failed request goes offline only if the server is gone', () async {
    await network.start();
    network.reportFailure();
    await wait();
    expect(network.isOnline, true);
    canReach = false;
    network.reportFailure();
    await wait();
    expect(network.isOffline, true);
  });

  test('forced offline stays offline until turned off', () async {
    await network.start(forced: true);
    expect(network.reason, OfflineReason.forced);
    await wait(80);
    expect(network.isOffline, true);
    expect(signIns, 0);
    await network.setForced(false);
    expect(network.isOnline, true);
  });

  test('without an account, nothing is tried until logging in', () async {
    network.startWithoutAccount();
    expect(network.isKnown, true);
    expect(network.reason, OfflineReason.noAccount);
    changes.add(null);
    network.reportFailure();
    await wait(80);
    expect(signIns, 0);
    expect(network.reason, OfflineReason.noAccount);
    await network.start();
    expect(network.isOnline, true);
  });

  test('a refused session is not a network problem', () async {
    session = SignInResult.refused;
    await network.start();
    expect(network.reason, OfflineReason.signedOut);
  });

  test('logging out leaves the login page able to send requests', () async {
    session = SignInResult.refused;
    await network.start();
    expect(network.isOffline, true);
    network.reset();
    expect(network.isOffline, false);
    changes.add(null);
    await wait(60);
    expect(network.isOffline, false);
    expect(signIns, 1);
    session = SignInResult.success;
    await network.start();
    expect(network.isOnline, true);
  });

  test('runs its tasks once per return, and one failure stops nothing',
      () async {
    int runs = 0;
    network.onOnline
      ..add(() => throw StateError('broken'))
      ..add(() => runs++);
    await network.start();
    await network.check();
    expect(runs, 1);
    hasInterface = false;
    await network.check();
    hasInterface = true;
    await network.check();
    await wait();
    expect(runs, 2);
  });

  test('a change during a check is not missed', () async {
    final Completer<bool> slow = Completer();
    bool isFirst = true;
    final NetworkMonitor monitor = NetworkMonitor(
      hasInterface: () {
        if (!isFirst) return Future.value(false);
        isFirst = false;
        return slow.future;
      },
      canReach: () async => true,
      signIn: () async => SignInResult.success,
    );
    final Future<void> start = monitor.start();
    monitor.check(); // The network was lost meanwhile
    slow.complete(true);
    await start;
    expect(monitor.isOffline, true);
    monitor.dispose();
  });
}
