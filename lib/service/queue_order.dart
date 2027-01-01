import 'package:just_audio/just_audio.dart';

/// The random order of the queue, where a track can also be moved by hand. It only
/// changes when it is asked to: just_audio also shuffles each time that it stops or
/// loads, and the queue changed on the screen for no reason.
class QueueOrder extends DefaultShuffleOrder {
  QueueOrder({super.random});

  List<int>? _next;
  bool _isToDraw = false;

  /// Draws lots the next time that the player shuffles.
  void draw() => _isToDraw = true;

  /// Prepares the move of a track, from and to a place in the random order.
  /// The player applies it when asked to shuffle.
  void move(int from, int to) {
    final List<int> next = List.of(indices);
    next.insert(to, next.removeAt(from));
    take(next);
  }

  /// Prepares this order, to apply the next time that the player shuffles, loading
  /// a queue included.
  void take(List<int> order) => _next = List.of(order);

  @override
  void shuffle({int? initialIndex}) {
    final List<int>? next = _next;
    final bool isToDraw = _isToDraw;
    _next = null;
    _isToDraw = false;
    if (next != null && next.length == indices.length) {
      indices.setAll(0, next);
    } else if (isToDraw) {
      super.shuffle(initialIndex: initialIndex);
    }
  }
}
