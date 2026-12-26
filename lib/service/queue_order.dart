import 'package:just_audio/just_audio.dart';

/// The random order of the queue, where a track can also be moved by hand.
class QueueOrder extends DefaultShuffleOrder {
  QueueOrder({super.random});

  List<int>? _next;

  /// Prepares the move of a track, from and to a place in the random order.
  /// The player applies it when asked to shuffle.
  void move(int from, int to) {
    final List<int> next = List.of(indices);
    next.insert(to, next.removeAt(from));
    take(next);
  }

  /// Prepares this order, to apply instead of a random one the next time that the
  /// player shuffles. It also does when it loads a queue.
  void take(List<int> order) => _next = List.of(order);

  @override
  void shuffle({int? initialIndex}) {
    final List<int>? next = _next;
    _next = null;
    if (next != null && next.length == indices.length) {
      indices.setAll(0, next);
    } else {
      super.shuffle(initialIndex: initialIndex);
    }
  }
}
