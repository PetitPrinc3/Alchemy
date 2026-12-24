import 'package:flutter/material.dart';

import '../api/library_finder.dart';

/// Shows an item of another service, and looks for it on YouTube Music as long
/// as it is on the screen: what is known first, then its cover and the rest.
///
/// Costs nothing for the items that are already there.
class Awaited<T extends Object> extends StatefulWidget {
  const Awaited(this.item, {required this.builder, super.key});

  final T item;
  final Widget Function(BuildContext context, T item) builder;

  @override
  State<Awaited<T>> createState() => _AwaitedState<T>();
}

class _AwaitedState<T extends Object> extends State<Awaited<T>> {
  late T _item = waiting.now(widget.item);

  @override
  void initState() {
    super.initState();
    waiting
      ..show(widget.item)
      ..addListener(_refresh);
  }

  @override
  void didUpdateWidget(Awaited<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.item, oldWidget.item)) {
      waiting
        ..hide(oldWidget.item)
        ..show(widget.item);
    }
    _item = waiting.now(widget.item);
  }

  @override
  void dispose() {
    waiting
      ..removeListener(_refresh)
      ..hide(widget.item);
    super.dispose();
  }

  void _refresh() {
    final T item = waiting.now(widget.item);
    if (!identical(item, _item)) setState(() => _item = item);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _item);
}
