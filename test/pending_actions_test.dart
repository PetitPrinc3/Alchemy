import 'dart:io';

import 'package:alchemy/api/pending_actions.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late List<PendingAction> sent;
  late PendingResult answer;
  late PendingActions actions;

  PendingActions open() => PendingActions(
        JsonFile('${directory.path}/pending.json'),
        (action) async {
          sent.add(action);
          return answer;
        },
      );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('pending');
    sent = [];
    answer = PendingResult.done;
    actions = open();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  PendingAction like(String id, {bool add = true}) =>
      PendingAction(PendingKind.favoriteTrack, id, add: add);

  test('sends in order, then forgets', () async {
    await actions.add(like('1'));
    await actions.add(like('2', add: false));
    await actions.flush();
    expect(sent.map((a) => '${a.target}${a.add}').toList(),
        ['1true', '2false']);
    expect(actions.length, 0);
  });

  test('a like then an unlike cancel each other', () async {
    await actions.add(like('1'));
    await actions.add(like('1', add: false));
    expect(actions.length, 0);
    await actions.add(like('1'));
    await actions.add(like('1'));
    expect(actions.length, 1);
    expect(actions.wish(PendingKind.favoriteTrack, '1'), true);
  });

  test('survives a restart', () async {
    await actions.add(PendingAction(PendingKind.playlistTrack, '7',
        playlist: '42', data: {'title': 'Song'}));
    final PendingActions reopened = open();
    await reopened.load();
    expect(reopened.all.single.playlist, '42');
    expect(reopened.all.single.data['title'], 'Song');
  });

  test('keeps everything when the network fails', () async {
    await actions.add(like('1'));
    await actions.add(like('2'));
    answer = PendingResult.failed;
    await actions.flush();
    expect(sent.length, 1); // Did not insist
    expect(actions.length, 2);
  });

  test('drops what the server keeps refusing', () async {
    await actions.add(like('1'));
    answer = PendingResult.refused;
    await actions.flush();
    await actions.flush();
    expect(actions.length, 1);
    await actions.flush();
    expect(actions.length, 0);
  });

  test('changing your mind while it is being sent', () async {
    final PendingActions slow = PendingActions(
      JsonFile('${directory.path}/slow.json'),
      (action) async {
        sent.add(action);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return PendingResult.done;
      },
    );
    await slow.add(like('1'));
    final Future<void> flush = slow.flush();
    await slow.add(like('1', add: false));
    await flush;
    expect(sent.map((a) => a.add).toList(), [true, false]);
    expect(slow.length, 0);
  });

  test('listens are all kept, up to a limit', () async {
    for (int i = 0; i < 1005; i++) {
      actions.add(PendingAction(PendingKind.listen, '$i'));
    }
    await actions.add(like('x'));
    expect(actions.length, 1001);
    expect(actions.all.first.target, '5');
    expect(actions.visibleLength, 1);
  });

  test('a truncated file falls back to the backup', () async {
    final String path = '${directory.path}/settings.json';
    final JsonFile file = JsonFile(path);
    await file.write({'arl': 'first'});
    await file.write({'arl': 'second'});
    File(path).writeAsStringSync('{"arl": "sec');
    expect(await JsonFile(path).read(), {'arl': 'first'});
    File(path).deleteSync(); // Killed between the two renames
    expect(await JsonFile(path).read(), {'arl': 'first'});
  });
}
