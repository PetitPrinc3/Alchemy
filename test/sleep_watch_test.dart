import 'package:alchemy/service/sleep_watch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime time;
  late SleepWatch watch;

  setUp(() {
    time = DateTime(2026, 12, 28, 17);
    watch = SleepWatch(now: () => time);
  });

  DateTime? after(Duration duration) {
    time = time.add(duration);
    return watch.check();
  }

  test('says nothing while the app is awake', () {
    watch.start();
    for (int i = 0; i < 100; i++) {
      expect(after(SleepWatch.beat), isNull);
    }
    expect(after(const Duration(seconds: 25)), isNull); // Only late
  });

  test('says since when the app was asleep, once', () {
    watch.start();
    after(SleepWatch.beat);
    final DateTime last = time;
    expect(after(const Duration(minutes: 29)), last);
    expect(after(SleepWatch.beat), isNull);
  });

  test('a pause is not a sleep', () {
    watch.start();
    watch.stop();
    expect(after(const Duration(hours: 1)), isNull);
    watch.start();
    expect(after(SleepWatch.beat), isNull);
  });
}
