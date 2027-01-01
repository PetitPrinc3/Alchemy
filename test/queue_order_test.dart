import 'package:alchemy/service/queue_order.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('moves a track in the random order, and nothing else', () {
    final QueueOrder order = QueueOrder()..insert(0, 8);
    order
      ..draw()
      ..shuffle(initialIndex: 3);
    expect(order.indices.first, 3);

    final List<int> before = List.of(order.indices);
    order
      ..move(6, 1)
      ..shuffle(initialIndex: 3);
    expect(order.indices, [
      before[0],
      before[6],
      ...before.sublist(1, 6),
      before[7],
    ]);
    order
      ..move(1, 6)
      ..shuffle(initialIndex: 3);
    expect(order.indices, before);
  });

  test('only draws lots when it is asked to', () {
    final QueueOrder order = QueueOrder()..insert(0, 40);
    order
      ..draw()
      ..shuffle(initialIndex: 0)
      ..move(5, 9)
      ..shuffle(initialIndex: 0);
    final List<int> moved = List.of(order.indices);
    // The player stops, or loads its queue again
    order.shuffle(initialIndex: 12);
    expect(order.indices, moved);
    order
      ..draw()
      ..shuffle(initialIndex: 0);
    expect(order.indices.join(',') == moved.join(','), false);
    expect(List.of(order.indices)..sort(), List.generate(40, (i) => i));
  });

  test('takes the order of another player', () {
    final QueueOrder first = QueueOrder()
      ..insert(0, 12)
      ..draw()
      ..shuffle(initialIndex: 4);
    final QueueOrder second = QueueOrder()
      ..insert(0, 12)
      ..take(first.indices)
      ..shuffle(initialIndex: 7);
    expect(second.indices, first.indices);
  });

  test('forgets a move that no longer fits the queue', () {
    final QueueOrder order = QueueOrder()..insert(0, 5);
    order
      ..move(0, 4)
      ..insert(5, 1)
      ..draw()
      ..shuffle(initialIndex: 2);
    expect(order.indices.first, 2);
    expect(order.indices.length, 6);
  });
}
