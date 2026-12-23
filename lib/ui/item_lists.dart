import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../api/definitions.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'elements.dart';
import 'tiles.dart';

/// List opened by a "see all": starts with what is known, then completes it.
class ItemListScreen<T> extends StatefulWidget {
  final String title;
  final List<T> items;
  final Future<List<T>> Function()? load;
  final Widget Function(BuildContext context, List<T> items, int index) builder;

  const ItemListScreen({
    required this.title,
    required this.items,
    required this.builder,
    this.load,
    super.key,
  });

  @override
  State<ItemListScreen<T>> createState() => _ItemListScreenState<T>();
}

class _ItemListScreenState<T> extends State<ItemListScreen<T>> {
  late List<T> _items = widget.items;
  late bool _isLoading = widget.load != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final Future<List<T>> Function()? load = widget.load;
    if (load == null) return;
    List<T> items = const [];
    try {
      if (await isConnected()) items = await load();
    } catch (e) {
      Logger.root.warning('List not completed: $e');
    }
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (items.isNotEmpty) _items = items;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: FreezerAppBar(widget.title),
        body: _items.isEmpty && !_isLoading
            ? StatusView.unavailable()
            : ListView.builder(
                itemCount: _items.length + 1,
                itemBuilder: (context, i) => i < _items.length
                    ? widget.builder(context, _items, i)
                    : Column(children: [
                        if (_isLoading) const LoadingRows(count: 4),
                        const MiniBarSpace(),
                      ]),
              ),
      );
}

class TrackListScreen extends StatelessWidget {
  final List<Track> tracks;
  final String? title;
  final QueueSource queueSource;
  final Future<List<Track>> Function()? load;
  const TrackListScreen(
    this.tracks, {
    required this.queueSource,
    this.title,
    this.load,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ItemListScreen<Track>(
        title: title ?? 'Tracks'.i18n,
        items: tracks,
        load: load,
        builder: (context, tracks, i) => TrackTile(
          tracks[i],
          key: ValueKey('${tracks[i].id}_$i'),
          showOrigin: queueSource.source != 'phone',
          onTap: () => GetIt.I<AudioPlayerHandler>()
              .playFromTrackList(tracks, tracks[i].id ?? '', queueSource),
        ),
      );
}
