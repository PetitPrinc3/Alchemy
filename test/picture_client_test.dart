import 'dart:async';
import 'dart:io';

import 'package:alchemy/api/http_client.dart';
import 'package:alchemy/utils/network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';

void main() {
  const Duration patience = Duration(milliseconds: 300);
  late HttpServer server;
  late PatientClient client;
  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}/$path');

  Future<Object?> failure(String path) async {
    try {
      await client.get(at(path));
      return null;
    } catch (e) {
      return e;
    }
  }

  setUp(() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      final HttpResponse answer = request.response..bufferOutput = false;
      if (request.uri.path == '/silent') return; // Never says anything
      answer.contentLength = 5;
      for (int i = 0; i < 5; i++) {
        // On the way, the network is gone
        if (request.uri.path == '/cut' && i == 2) return;
        answer.add([i]);
        await answer.flush();
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      await answer.close();
    });
    client = PatientClient(IOClient(), patience);
  });
  tearDown(() async {
    isRequestBlocked = null;
    client.close();
    await server.close(force: true);
  });

  test('waits for a slow picture as long as it comes', () async {
    // Twice longer than its patience
    expect((await client.get(at('slow'))).bodyBytes, [0, 1, 2, 3, 4]);
  });

  test('gives up when nothing comes', () async {
    expect(await failure('silent'), isA<TimeoutException>());
  });

  test('gives up when it stops on the way', () async {
    expect(await failure('cut'), isA<TimeoutException>());
  });

  test('asks for nothing offline', () async {
    isRequestBlocked = () => true;
    expect(await failure('slow'), isA<OfflineException>());
  });
}
