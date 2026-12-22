import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../api/cache.dart';
import '../api/deezer.dart';
import '../api/definitions.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/text_search.dart';
import 'components.dart';
import 'detail_page.dart';
import 'elements.dart';
import 'menu.dart';
import 'tiles.dart';

/// Way a list is sorted, remembered from one visit to the next.
Sorting savedSorting(SortSourceTypes source, {String? id}) {
  final int? index = Sorting.index(source, id: id);
  return index == null ? Sorting(sourceType: source, id: id) : cache.sorts[index];
}

void saveSorting(Sorting sorting) {
  final int? index = Sorting.index(sorting.sourceType!, id: sorting.id);
  index == null ? cache.sorts.add(sorting) : cache.sorts[index] = sorting;
  cache.save();
}

/// Choosing the current order again reverses it.
Future<Sorting?> chooseSorting(BuildContext context, Sorting current,
    Map<SortType, String> choices) async {
  final SortType? type = await chooseOne<SortType>(
    context,
    title: 'Sort'.i18n,
    selected: current.type,
    choices: [
      for (final MapEntry(key: type, value: label) in choices.entries)
        Choice(
          type,
          label,
          subtitle: type != current.type || type == SortType.DEFAULT
              ? null
              : current.reverse
                  ? 'Reversed'.i18n
                  : 'Tap again to reverse'.i18n,
        ),
    ],
  );
  if (type == null) return null;
  final Sorting sorting = Sorting(
    sourceType: current.sourceType,
    id: current.id,
    type: type,
    reverse: type == current.type && type != SortType.DEFAULT
        ? !current.reverse
        : false,
  );
  saveSorting(sorting);
  return sorting;
}

/// How the library tab shows one kind of content, among its own.
@immutable
class LibraryPart {
  /// Search field and sorting
  final bool hasTools;

  /// Before the first item: downloads, top tracks...
  final List<Widget> first;
  const LibraryPart({this.hasTools = false, this.first = const []});
}

/// Everything of one kind in the library: search, sort, and only what is on the
/// device if asked. A page, or a sliver of the library tab with [part].
class _LibraryList<T> extends StatefulWidget {
  final String title;
  final Stream<List<T>> Function() open;
  final SortSourceTypes? source;
  final Map<SortType, String> sorts;
  final int Function(T a, T b, SortType type)? compare;
  final String Function(T item) textOf;
  final bool Function(T item)? isOnDevice;
  final Widget Function(T item, VoidCallback reload) builder;
  final IconData emptyIcon;
  final String emptyTitle;
  final String? emptyMessage;
  final bool isRound;
  final List<Widget> Function(VoidCallback reload)? actions;
  final LibraryPart? part;
  final void Function(List<T> items)? onItems;

  const _LibraryList({
    required this.title,
    required this.open,
    required this.textOf,
    required this.builder,
    required this.emptyIcon,
    required this.emptyTitle,
    this.emptyMessage,
    this.source,
    this.sorts = const {},
    this.compare,
    this.isOnDevice,
    this.isRound = false,
    this.actions,
    this.part,
    this.onItems,
    super.key,
  });

  @override
  State<_LibraryList<T>> createState() => _LibraryListState<T>();
}

class _LibraryListState<T> extends State<_LibraryList<T>>
    with PageLoader<List<T>, _LibraryList<T>> {
  final TextEditingController _filter = TextEditingController();
  late Sorting _sorting = widget.source == null
      ? Sorting()
      : savedSorting(widget.source!);
  bool _onlyDownloaded = false;

  /// What was there last time shows up at once, even while it is read again
  static final Map<String, List<Object?>> _last = {};
  String get _lastKey => '${deezerAPI.userId} ${widget.title}';

  @override
  void initState() {
    page = _last[_lastKey]?.cast<T>();
    super.initState();
  }

  @override
  void onPage(List<T> page) {
    _last[_lastKey] = page;
    widget.onItems?.call(page);
  }

  @override
  Stream<List<T>> open() => widget.open();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  List<T> get _shown {
    final String filter = normalizeText(_filter.text);
    final List<T> items = [
      for (final T item in page ?? <T>[])
        if ((!_onlyDownloaded || (widget.isOnDevice?.call(item) ?? true)) &&
            (filter.isEmpty ||
                matchScore(filter, normalizeText(widget.textOf(item))) > 0))
          item,
    ];
    final int Function(T, T, SortType)? compare = widget.compare;
    if (compare != null && _sorting.type != SortType.DEFAULT) {
      items.sort((a, b) => compare(a, b, _sorting.type));
    }
    return _sorting.reverse ? items.reversed.toList() : items;
  }

  Future<void> _sort() async {
    final Sorting? sorting =
        await chooseSorting(context, _sorting, widget.sorts);
    if (sorting != null && mounted) setState(() => _sorting = sorting);
  }

  @override
  Widget build(BuildContext context) {
    final List<T> all = page ?? <T>[];
    final List<T> shown = _shown;
    final LibraryPart? part = widget.part;
    if (part != null) {
      final List<Widget> first = [
        if (part.hasTools) _tools(),
        if (_filter.text.isEmpty) ...part.first,
      ];
      return SliverList.builder(
        itemCount: first.length + shown.length + 1,
        itemBuilder: (context, i) => i < first.length
            ? first[i]
            : i < first.length + shown.length
                ? widget.builder(shown[i - first.length], load)
                : shown.isEmpty
                    ? _empty(all.isEmpty)
                    : const SizedBox.shrink(),
      );
    }
    return Scaffold(
      appBar: FreezerAppBar(
        widget.title,
        actions: [
          ...?widget.actions?.call(load),
          if (widget.sorts.isNotEmpty)
            IconButton(
              icon: Icon(LineIcons.sort, semanticLabel: 'Sort'.i18n),
              onPressed: _sort,
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: Refreshable(
        load,
        child: ListView.builder(
          itemCount: shown.length + 2,
          itemBuilder: (context, i) {
            if (i == 0) return _header(all.length);
            if (i <= shown.length) {
              return widget.builder(shown[i - 1], load);
            }
            return Column(children: [
              if (shown.isEmpty) _empty(all.isEmpty),
              const MiniBarSpace(),
            ]);
          },
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(_LibraryList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.part?.hasTools == false && _filter.text.isNotEmpty) {
      _filter.clear();
    }
  }

  Widget _tools() => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 12),
        child: SearchField(
          controller: _filter,
          hint: 'Search'.i18n,
          onChanged: (_) => setState(() {}),
          action: widget.sorts.isEmpty
              ? null
              : CircleButton(
                  icon: LineIcons.sort,
                  label: 'Sort'.i18n,
                  onPressed: _sort,
                ),
        ),
      );

  Widget _header(int count) => Column(
        children: [
          if (count > 8)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 12),
              child: SearchField(
                controller: _filter,
                hint: 'Search'.i18n,
                onChanged: (_) => setState(() {}),
              ),
            ),
          if (widget.isOnDevice != null && count > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: ChipRow<bool>(
                selected: _onlyDownloaded,
                onSelected: (value) => setState(() => _onlyDownloaded = value),
                labels: {false: 'All'.i18n, true: 'Downloaded'.i18n},
              ),
            ),
        ],
      );

  Widget _empty(bool hasNothing) => !hasNothing
      ? StatusView(icon: LineIcons.search, title: 'Nothing found'.i18n)
      : isLoading
          ? LoadingRows(isRound: widget.isRound)
          : hasFailed
              ? StatusView.unavailable(onRetry: load)
              : StatusView(
                  icon: widget.emptyIcon,
                  title: widget.emptyTitle,
                  message: widget.emptyMessage,
                );
}

int _byText(String? a, String? b) =>
    normalizeText(a ?? '').compareTo(normalizeText(b ?? ''));

class LibraryAlbums extends StatelessWidget {
  final LibraryPart? part;
  const LibraryAlbums({this.part, super.key});

  @override
  Widget build(BuildContext context) => _LibraryList<Album>(
        title: 'Albums'.i18n,
        open: musicLibrary.albums,
        part: part,
        source: SortSourceTypes.ALBUMS,
        sorts: {
          SortType.DEFAULT: 'Recently added'.i18n,
          SortType.ALPHABETIC: 'Alphabetic'.i18n,
          SortType.ARTIST: 'Artist'.i18n,
          SortType.RELEASE_DATE: 'Release date'.i18n,
        },
        compare: (a, b, type) => switch (type) {
          SortType.ARTIST => _byText(a.artistString, b.artistString),
          SortType.RELEASE_DATE =>
            (b.releaseDate ?? '').compareTo(a.releaseDate ?? ''),
          _ => _byText(a.title, b.title),
        },
        textOf: (album) => '${album.title} ${album.artistString}',
        isOnDevice: (album) => offlineLibrary.hasAlbum(album.id),
        builder: (album, reload) => AlbumTile(
          album,
          key: ValueKey(album.id),
          isLarge: true,
          onHold: () => MenuSheet()
              .defaultAlbumMenu(album, context: context, onRemove: reload),
        ),
        emptyIcon: LineIcons.album,
        emptyTitle: 'No albums yet'.i18n,
        emptyMessage: 'Tap the heart of an album to find it here.'.i18n,
      );
}

class LibraryArtists extends StatelessWidget {
  final LibraryPart? part;
  const LibraryArtists({this.part, super.key});

  @override
  Widget build(BuildContext context) => _LibraryList<Artist>(
        title: 'Artists'.i18n,
        open: musicLibrary.artists,
        part: part,
        source: SortSourceTypes.ARTISTS,
        sorts: {
          SortType.DEFAULT: 'Recently added'.i18n,
          SortType.ALPHABETIC: 'Alphabetic'.i18n,
          SortType.POPULARITY: 'Popularity'.i18n,
        },
        compare: (a, b, type) => type == SortType.POPULARITY
            ? (b.fans ?? 0).compareTo(a.fans ?? 0)
            : _byText(a.name, b.name),
        textOf: (artist) => artist.name ?? '',
        builder: (artist, reload) => ArtistHorizontalTile(
          artist,
          key: ValueKey(artist.id),
          isLarge: true,
          onHold: () => MenuSheet()
              .defaultArtistMenu(artist, context: context, onRemove: reload),
        ),
        isRound: true,
        emptyIcon: LineIcons.human_circle,
        emptyTitle: 'No artists yet'.i18n,
        emptyMessage: 'Tap the heart of an artist to find them here.'.i18n,
      );
}

class LibraryPlaylists extends StatelessWidget {
  final LibraryPart? part;
  const LibraryPlaylists({this.part, super.key});

  @override
  Widget build(BuildContext context) => _LibraryList<Playlist>(
        title: 'Playlists'.i18n,
        open: musicLibrary.playlists,
        part: part,
        onItems: (items) => cache.favoritePlaylists = items,
        source: SortSourceTypes.PLAYLISTS,
        sorts: {
          SortType.DEFAULT: 'Recently added'.i18n,
          SortType.ALPHABETIC: 'Alphabetic'.i18n,
          SortType.USER: 'User'.i18n,
          SortType.TRACK_COUNT: 'Track count'.i18n,
        },
        compare: (a, b, type) => switch (type) {
          SortType.USER => _byText(a.user?.name, b.user?.name),
          SortType.TRACK_COUNT =>
            (b.trackCount ?? 0).compareTo(a.trackCount ?? 0),
          _ => _byText(a.title, b.title),
        },
        textOf: (playlist) => playlist.title ?? '',
        isOnDevice: (playlist) => offlineLibrary.hasPlaylist(playlist.id),
        builder: (playlist, reload) => PlaylistTile(
          playlist,
          key: ValueKey(playlist.id),
          isLarge: true,
          onHold: () => MenuSheet().defaultPlaylistMenu(playlist,
              context: context, onRemove: reload, onUpdate: reload),
        ),
        actions: (reload) => [
          IconButton(
            icon: Icon(
              LineIcons.plus,
              semanticLabel: 'Create new playlist'.i18n,
            ),
            onPressed: () async {
              await MenuSheet().createPlaylist(context);
              reload();
            },
          ),
        ],
        emptyIcon: LineIcons.note_list,
        emptyTitle: 'No playlists yet'.i18n,
        emptyMessage: 'Create one with the button above.'.i18n,
      );
}

class LibraryShows extends StatelessWidget {
  final LibraryPart? part;
  const LibraryShows({this.part, super.key});

  @override
  Widget build(BuildContext context) => _LibraryList<Show>(
        title: 'Podcasts'.i18n,
        open: musicLibrary.shows,
        part: part,
        textOf: (show) => show.name ?? '',
        builder: (show, _) => ShowTile(
          show,
          key: ValueKey(show.id),
          isLarge: true,
        ),
        emptyIcon: LineIcons.podcast,
        emptyTitle: 'No podcasts yet'.i18n,
        emptyMessage: 'Tap the heart of a podcast to find it here.'.i18n,
      );
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  Future<void> _clear() async {
    final bool isSure = await confirm(
      context,
      title: 'Clear the history'.i18n,
      message: 'The list of the tracks you played on this device is erased.'
          .i18n,
      action: 'Clear'.i18n,
    );
    if (!isSure) return;
    cache.history = [];
    await cache.save();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final List<Track> tracks = cache.history.reversed.toList();
    return Scaffold(
      appBar: FreezerAppBar(
        'History'.i18n,
        actions: [
          if (tracks.isNotEmpty)
            IconButton(
              icon: Icon(
                LineIcons.trash,
                semanticLabel: 'Clear the history'.i18n,
              ),
              onPressed: _clear,
            ),
        ],
      ),
      body: tracks.isEmpty
          ? StatusView(
              icon: LineIcons.arrow_time,
              title: 'Nothing played yet'.i18n,
            )
          : ListenableBuilder(
              // Tracks turn grey, or not, with the network
              listenable: network,
              builder: (context, _) => ListView.builder(
                itemCount: tracks.length + 1,
                itemBuilder: (context, i) => i == tracks.length
                    ? const MiniBarSpace()
                    : TrackTile(
                        tracks[i],
                        key: ValueKey('${tracks[i].id}_$i'),
                        onTap: () => GetIt.I<AudioPlayerHandler>()
                            .playFromTrackList(
                          tracks,
                          tracks[i].id ?? '',
                          QueueSource(text: 'History'.i18n, source: 'history'),
                        ),
                      ),
              ),
            ),
    );
  }
}
