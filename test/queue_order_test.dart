import 'package:alchemy/service/queue_order.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('moves a track in the random order, and nothing else', () {
    final QueueOrder order = QueueOrder()..insert(0, 8);
    order.shuffle(initialIndex: 3);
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

  test('draws lots again after a move', () {
    final QueueOrder order = QueueOrder()..insert(0, 40);
    order
      ..shuffle(initialIndex: 0)
      ..move(5, 9)
      ..shuffle(initialIndex: 0);
    final List<int> moved = List.of(order.indices);
    order.shuffle(initialIndex: 0);
    expect(order.indices.join(',') == moved.join(','), false);
    expect(List.of(order.indices)..sort(), List.generate(40, (i) => i));
  });

  test('takes the order of another player', () {
    final QueueOrder first = QueueOrder()
      ..insert(0, 12)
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
      ..shuffle(initialIndex: 2);
    expect(order.indices.first, 2);
    expect(order.indices.length, 6);
  });
}
