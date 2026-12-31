/// Notices that Android put the app to sleep while it played: its timers stop
/// then, but not the clock.
class SleepWatch {
  SleepWatch({this.now = DateTime.now});

  final DateTime Function() now;

  /// How often [check] is to be called.
  static const Duration beat = Duration(seconds: 10);

  /// A busy phone can be late, not that much
  static const Duration tolerance = Duration(seconds: 20);

  DateTime? _last;

  /// When it starts to play.
  void start() => _last = now();

  /// When it stops to.
  void stop() => _last = null;

  /// Since when it was asleep, if it just woke up.
  DateTime? check() {
    final DateTime? last = _last;
    if (last == null) return null;
    final DateTime time = _last = now();
    return time.difference(last) > beat + tolerance ? last : null;
  }
}
