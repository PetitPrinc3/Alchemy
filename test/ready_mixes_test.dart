import 'dart:convert';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/ready_mixes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Map<String, Object?> files;
  late DateTime now;
  late int asked;

  ReadyMixes open() => ReadyMixes(
    read: (key) async => files[key],
    write: (key, json) async => files[key] = jsonDecode(jsonEncode(json)),
    now: () => now,
  );

  Future<List<Track>> ask() async => [Track(id: 'v${++asked}', title: 'Halo')];
  Future<List<Track>> fail() async => throw StateError('no network');
  Future<String> first(Future<List<Track>> tracks) async =>
      (await tracks).first.id!;
  Future<void> rest() => Future<void>.delayed(const Duration(milliseconds: 5));

  setUp(() {
    files = {};
    now = DateTime(2026, 12, 30, 18);
    asked = 0;
  });

  test('only the first time is waited for', () async {
    final ReadyMixes mixes = open();
    expect(await first(mixes.of('a', ask)), 'v1');
    expect(await first(mixes.of('a', ask)), 'v1');
    expect(asked, 1);
    // An hour later, the same at once, and others for the next time
    now = now.add(const Duration(minutes: 61));
    expect(await first(mixes.of('a', ask)), 'v1');
    await rest();
    expect(await first(mixes.of('a', ask)), 'v2');
    expect(asked, 2);
  });

  test('also after the app was closed, and without a network', () async {
    await open().prepare('a', ask);
    await rest();
    now = now.add(const Duration(hours: 20));
    final ReadyMixes mixes = open();
    expect(await first(mixes.of('a', fail)), 'v1');
    await rest();
    expect(await first(mixes.of('a', fail)), 'v1');
    now = now.add(const Duration(days: 4));
    Object? error;
    try {
      await mixes.of('a', fail);
    } catch (e) {
      error = e;
    }
    expect(error is StateError, true);
  });

  test('getting ready asks for nothing that is still good', () async {
    final ReadyMixes mixes = open();
    await Future.wait([mixes.prepare('a', ask), mixes.prepare('a', ask)]);
    await mixes.prepare('a', ask);
    expect(asked, 1);
    // To go on, others are needed
    expect(await first(mixes.more('a', ask)), 'v2');
    expect(await first(mixes.of('a', ask)), 'v2');
    // Nothing is not an answer
    expect((await mixes.more('a', () async => [])).single.id, 'v2');
  });

  test('on mobile data, only what cannot start is looked for', () async {
    final ReadyMixes mixes = open();
    Future<String> get() => first(mixes.of('a', ask, isRefreshed: false));
    await mixes.prepare('a', ask, isRefreshed: false);
    now = now.add(const Duration(days: 2));
    await mixes.prepare('a', ask, isRefreshed: false);
    expect(await get(), 'v1');
    await rest();
    expect(asked, 1);
    now = now.add(const Duration(days: 2));
    await mixes.prepare('a', ask, isRefreshed: false);
    expect(await get(), 'v2');
    expect(asked, 2);
  });
}
