import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../api/deezer.dart';
import '../api/definitions.dart';
import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'elements.dart';
import 'tiles.dart';

class NotificationScreen extends StatefulWidget {
  final List<DeezerNotification> notifications;
  const NotificationScreen(this.notifications, {super.key});

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  late final List<DeezerNotification> _items = List.of(widget.notifications);
  bool _isLoading = false;
  bool _isComplete = false;
  bool _hasFailed = false;

  @override
  void initState() {
    super.initState();
    if (_items.isEmpty) {
      _loadMore();
    } else {
      _markAllAsRead();
    }
  }

  Future<void> _loadMore() async {
    if (_isLoading || _isComplete) return;
    setState(() {
      _isLoading = true;
      _hasFailed = false;
    });
    List<DeezerNotification> items = const [];
    bool hasFailed = false;
    try {
      if (await isConnected()) {
        items = await deezerAPI.getNotifications(lastId: _items.lastOrNull?.id);
      } else {
        hasFailed = true;
      }
    } catch (e) {
      Logger.root.info('Notifications not loaded: $e');
      hasFailed = true;
    }
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _hasFailed = hasFailed;
      _isComplete = !hasFailed && items.isEmpty;
      _items.addAll(items);
    });
    if (!hasFailed) await _markAllAsRead();
  }

  Future<void> _markAllAsRead() async {
    try {
      await deezerAPI.callGwApi('appnotif_markAllAsRead');
    } catch (_) {
      // Next time
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: FreezerAppBar('Notifications'.i18n),
        body: _items.isEmpty && !_isLoading
            ? _hasFailed
                ? StatusView.unavailable(onRetry: _loadMore)
                : StatusView(
                    icon: LineIcons.bell,
                    title: 'No notifications'.i18n,
                    message:
                        'New releases of the artists you love show up here.'
                            .i18n,
                  )
            : NotificationListener<ScrollNotification>(
                onNotification: (scroll) {
                  if (scroll.metrics.extentAfter < 500) _loadMore();
                  return false;
                },
                child: ListView.builder(
                  itemCount: _items.length + 1,
                  itemBuilder: (context, i) => i < _items.length
                      ? NotificationTile(
                          _items[i],
                          onTap: () => openScreenByURL(_items[i].url ?? ''),
                        )
                      : Column(children: [
                          if (_isLoading) const LoadingRows(count: 4),
                          const MiniBarSpace(),
                        ]),
                ),
              ),
      );
}
