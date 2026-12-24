import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/music_pages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Reader implements MusicPages {
  @override
  void forgetVisitor() {}

  _Reader(this.name);

  final String name;
  Object? failure;
  bool isEmpty = false;
  int asked = 0;

  Future<List<T>> _answer<T>(T item) async {
    asked++;
    if (failure != null) throw failure!;
    return isEmpty ? [] : [item];
  }

  @override
  Future<List<Object>> search(String query, {MusicFilter? filter}) =>
      _answer(Track(id: name));

  @override
  Future<List<String>> suggestions(String query) => _answer(name);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late _Reader main;
  late _Reader backup;
  late DateTime now;
  late SteadyMusic music;

  Future<String?> search() async =>
      ((await music.search('a')).firstOrNull as Track?)?.id;

  setUp(() {
    main = _Reader('main');
    backup = _Reader('backup');
    now = DateTime(2026, 12, 23);
    music = SteadyMusic(main, backup, now: () => now);
  });

  test('one reader is enough when it works', () async {
    expect(await search(), 'main');
    expect(backup.asked, 0);
    expect(music.broken, isEmpty);
  });

  test('the backup answers when the first cannot, or finds nothing', () async {
    main.failure = const YouTubeException('changed');
    expect(await search(), 'backup');
    main
      ..failure = null
      ..isEmpty = true;
    expect(await search(), 'backup');
    // Not enough to say that it is broken
    expect(music.broken, isEmpty);
    main.isEmpty = false;
    expect(await search(), 'main');
  });

  test('a broken reader no longer slows everything down', () async {
    main.failure = const YouTubeException('changed');
    for (int i = 0; i < SteadyMusic.tolerance; i++) {
      await search();
    }
    expect(music.broken, {'search'});
    main.asked = 0;
    expect(await search(), 'backup');
    expect(main.asked, 0);
    // The other pages are not concerned
    main.failure = null;
    expect(await music.suggestions('a'), ['main']);
    // Tried again later
    now = now.add(const Duration(minutes: 31));
    expect(await search(), 'main');
    expect(music.broken, isEmpty);
  });

  test('without a network, nobody else is asked', () async {
    main.failure = http.ClientException('no route');
    Object? error;
    try {
      await search();
    } catch (e) {
      error = e;
    }
    expect(error, isA<http.ClientException>());
    expect(backup.asked, 0);
  });

  test('no result at all is an answer, no answer at all is an error', () async {
    main.isEmpty = true;
    backup.isEmpty = true;
    expect(await search(), null);
    main.failure = const YouTubeException('changed');
    expect(await search(), null);
    backup.failure = const YouTubeException('changed too');
    Object? error;
    try {
      await search();
    } catch (e) {
      error = e;
    }
    expect('$error', contains('changed'));
  });
}
