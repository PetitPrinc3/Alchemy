import 'dart:io';

import 'package:alchemy/api/scrobbles.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late DateTime now;
  late List<String> sent;
  late bool isDown;

  Future<Scrobbles> open() async {
    final Scrobbles scrobbles =
        Scrobbles(JsonFile('${directory.path}/s.json'), now: () => now);
    await scrobbles.load();
    return scrobbles
      ..send = (track, date) async {
        if (isDown) throw Exception('down');
        sent.add('${track['track']} ${date.day}');
      };
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('scrobbles');
    now = DateTime(2026, 12, 1);
    sent = [];
    isDown = false;
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('sent in order, with the date of the listen', () async {
    final Scrobbles scrobbles = await open();
    await scrobbles.add({'track': 'a'});
    now = DateTime(2026, 12, 2);
    await scrobbles.add({'track': 'b'});
    await scrobbles.flush();
    expect(sent, ['a 1', 'b 2']);
    expect(scrobbles.length, 0);
  });

  test('kept until the service answers, across a restart', () async {
    isDown = true;
    Scrobbles scrobbles = await open();
    await scrobbles.add({'track': 'a'});
    await scrobbles.flush();
    expect(scrobbles.length, 1);
    isDown = false;
    scrobbles = await open();
    await scrobbles.flush();
    expect(sent, ['a 1']);
    expect((await open()).length, 0);
  });

  test('without an account, they wait; too old, they are dropped', () async {
    final Scrobbles scrobbles = await open()
      ..send = null;
    await scrobbles.add({'track': 'a'});
    await scrobbles.flush();
    expect(scrobbles.length, 1);
    now = DateTime(2026, 12, 20);
    await scrobbles.flush();
    expect(scrobbles.length, 0);
  });
}
