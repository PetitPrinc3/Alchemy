import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../api/definitions.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/text_search.dart';
import 'components.dart';
import 'downloads_screen.dart';
import 'elements.dart';
import 'tiles.dart';

enum _Kind { tracks, playlists, albums, artists, podcasts }

/// Everything that is on the device, and nothing else.
class DownloadedScreen extends StatefulWidget {
  const DownloadedScreen({super.key});

  @override
  State<DownloadedScreen> createState() => _DownloadedScreenState();
}

class _DownloadedScreenState extends State<DownloadedScreen> {
  final TextEditingController _filter = TextEditingController();
  _Kind _kind = _Kind.tracks;
  OfflineStats? _stats;
  Map<_Kind, List<Object>>? _content;

  @override
  void initState() {
    super.initState();
    _load();
    offlineLibrary.addListener(_load);
  }

  @override
  void dispose() {
    offlineLibrary.removeListener(_load);
    _filter.dispose();
    super.dispose();
  }

  bool _isLoading = false;
  bool _isOutdated = false;

  /// Downloads arrive one after the other: one reading at a time is enough.
  Future<void> _load() async {
    if (_isLoading) {
      _isOutdated = true;
      return;
    }
    _isLoading = true;
    final Map<_Kind, List<Object>> content = {
      _Kind.tracks: await offlineLibrary.tracks(),
      _Kind.playlists: await offlineLibrary.playlists(),
      _Kind.albums: await offlineLibrary.albums(withPartial: true),
      _Kind.artists: await offlineLibrary.artists(),
      _Kind.podcasts: await offlineLibrary.shows(),
    };
    final OfflineStats stats = await offlineLibrary.stats();
    _isLoading = false;
    if (!mounted) return;
    setState(() {
      _content = content;
      _stats = stats;
    });
    if (_isOutdated) {
      _isOutdated = false;
      await Future<void>.delayed(const Duration(seconds: 1));
      if (mounted) await _load();
    }
  }

  static String _textOf(Object item) => switch (item) {
        Track() => '${item.title} ${item.artistString}',
        Playlist() => item.title ?? '',
        Album() => '${item.title} ${item.artistString}',
        Artist() => item.name ?? '',
        Show() => item.name ?? '',
        _ => '',
      };

  List<Object> get _shown {
    final List<Object> items = _content?[_kind] ?? const [];
    final String filter = normalizeText(_filter.text);
    return filter.isEmpty
        ? items
        : items
            .where((i) => matchScore(filter, normalizeText(_textOf(i))) > 0)
            .toList();
  }

  Future<void> _shuffleAll() async {
    final List<Track> tracks = await musicLibrary.offlineFlow(length: 500);
    if (tracks.isEmpty) return;
    await GetIt.I<AudioPlayerHandler>().playFromTrackList(
      tracks,
      tracks.first.id ?? '',
      QueueSource(text: 'Downloads'.i18n, source: 'offline'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Map<_Kind, List<Object>>? content = _content;
    final List<Object> shown = _shown;
    final bool isEmpty =
        content != null && content.values.every((list) => list.isEmpty);
    return Scaffold(
      appBar: FreezerAppBar(
        'Downloads'.i18n,
        actions: [
          IconButton(
            icon: Icon(
              LineIcons.arrows_top_down,
              semanticLabel: 'In progress'.i18n,
            ),
            onPressed: () => push(context, const DownloadsScreen()),
          ),
        ],
      ),
      body: content == null
          ? ListView(children: const [LoadingRows()])
          : isEmpty
              ? StatusView(
                  icon: LineIcons.download,
                  title: 'Nothing downloaded yet'.i18n,
                  message:
                      'Tap the arrow of an album or a playlist: it will play here without a network.'
                          .i18n,
                )
              : ListView.builder(
                  itemCount: shown.length + 2,
                  itemBuilder: (context, i) {
                    if (i == 0) return _header(content);
                    if (i <= shown.length) return _row(shown[i - 1], shown);
                    return Column(children: [
                      if (shown.isEmpty)
                        StatusView(
                          icon: LineIcons.search,
                          title: 'Nothing found'.i18n,
                        ),
                      const MiniBarSpace(),
                    ]);
                  },
                ),
    );
  }

  Widget _header(Map<_Kind, List<Object>> content) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 18),
            child: StorageCard(stats: _stats, onShuffle: _shuffleAll),
          ),
          if (content.values.any((items) => items.length > 5))
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: SearchField(
                controller: _filter,
                hint: 'Search in my downloads'.i18n,
                onChanged: (_) => setState(() {}),
              ),
            ),
          ChipRow<_Kind>(
            selected: _kind,
            onSelected: (kind) => setState(() {
              _kind = kind;
              _filter.clear();
            }),
            labels: {
              for (final (_Kind kind, String label) in [
                (_Kind.tracks, 'Tracks'.i18n),
                (_Kind.playlists, 'Playlists'.i18n),
                (_Kind.albums, 'Albums'.i18n),
                (_Kind.artists, 'Artists'.i18n),
                (_Kind.podcasts, 'Podcasts'.i18n),
              ])
                if (content[kind]!.isNotEmpty) kind: label,
            },
          ),
          const SizedBox(height: 10),
        ],
      );

  Widget _row(Object item, List<Object> items) => switch (item) {
        Track() => TrackTile(
            item,
            key: ValueKey(item.id),
            onTap: () => GetIt.I<AudioPlayerHandler>().playFromTrackList(
              items.cast<Track>(),
              item.id ?? '',
              QueueSource(text: 'Downloads'.i18n, source: 'offline'),
            ),
          ),
        Playlist() => PlaylistTile(
            item.id == UserLibrary.favoritesId
                ? (item..title = 'Favorites'.i18n)
                : item,
            key: ValueKey(item.id),
          ),
        Album() => AlbumTile(item, key: ValueKey(item.id)),
        Artist() => ArtistHorizontalTile(item, key: ValueKey(item.id)),
        Show() => ShowTile(item, key: ValueKey(item.id)),
        _ => const SizedBox.shrink(),
      };
}

/// What is on the device, in the liquid of the app.
class StorageCard extends StatelessWidget {
  final OfflineStats? stats;
  final VoidCallback onShuffle;
  const StorageCard({required this.stats, required this.onShuffle, super.key});

  @override
  Widget build(BuildContext context) {
    final Color liquid = Theme.of(context).primaryColor;
    final Color onLiquid = Theme.of(context).colorScheme.onPrimary;
    final int tracks = (stats?.tracks ?? 0) + (stats?.episodes ?? 0);
    return HeroCard(
      height: 118,
      color: liquid,
      onColor: onLiquid,
      signColor: Color.lerp(liquid, Colors.white, 0.25)!,
      sign: LineIcons.drop_fill,
      signSize: 170,
      signEnd: 20,
      title: describeTracks(tracks, null),
      subtitle: stats == null
          ? ''
          : '%s on this device'
              .i18n
              .replaceFirst('%s', formatSize(stats!.bytes)),
      onShuffle: onShuffle,
    );
  }
}
