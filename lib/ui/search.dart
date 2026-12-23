import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../api/cache.dart';
import '../api/deezer.dart';
import '../api/definitions.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/page_cache.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/network.dart';
import 'catcher_screen.dart';
import 'components.dart';
import 'elements.dart';
import 'home_screen.dart';
import 'item_lists.dart';
import 'phone_screen.dart';
import 'theme.dart';
import 'tiles.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  String _query = '';
  bool _isSearching = false;
  bool _hasFailed = false;
  InstantSearchResults? _results;

  /// Found among the files of the phone, whatever the network
  InstantSearchResults _phone = InstantSearchResults();

  /// Results found on the device only
  bool _isLocal = false;
  List<HomePageSection> _sections = cache.searchSections;

  @override
  void initState() {
    super.initState();
    _loadSections();
    _loadHistory();
    _loadForgotten();
    network.addListener(_onNetwork);
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    network.removeListener(_onNetwork);
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onNetwork() {
    if (!mounted) return;
    setState(() {});
    // The same search now has more to say, or less
    if (_query.isNotEmpty) _search(_query);
    if (network.isOnline && _sections.isEmpty) _loadSections();
  }

  Future<void> _loadSections() async {
    if (!await isConnected()) return;
    try {
      final List<HomePageSection> sections =
          await deezerAPI.getUserSearchPage();
      if (sections.isEmpty) return;
      cache.searchSections = sections;
      await cache.save();
      if (mounted) setState(() => _sections = sections);
    } catch (e) {
      Logger.root.info('Search page not loaded: $e');
    }
  }

  Future<void> _loadHistory() async {
    if (!await isConnected()) return;
    try {
      final List<SearchHistoryItem> history = await deezerAPI.getUserHistory();
      if (history.isEmpty) return;
      // The last one comes first there, and last here
      cache.searchHistory = [
        ...history.reversed,
        // Deezer does not know about these
        ...?cache.searchHistory?.where((i) => PhoneLibrary.owns(i.data?.id)),
      ];
      await cache.save();
      if (mounted) setState(() {});
    } catch (e) {
      Logger.root.info('Search history not loaded: $e');
    }
  }

  /// Identifies the latest search: a slow answer to a previous one is ignored,
  /// otherwise it would replace the results of what is now in the field.
  int _searchId = 0;

  void _onTyped(String text) {
    _debounce?.cancel();
    final String query = text.trim();
    if (query.isEmpty) {
      _searchId++;
      setState(() {
        _query = '';
        _results = null;
        _isSearching = false;
        _hasFailed = false;
      });
      return;
    }
    // The device answers at once: no need to wait for the end of the word
    _debounce = Timer(
      Duration(milliseconds: network.isOffline ? 60 : 280),
      () => _search(query),
    );
  }

  Future<void> _search(String query) async {
    _debounce?.cancel();
    final int id = ++_searchId;
    setState(() {
      _query = query;
      _isSearching = true;
      _hasFailed = false;
    });

    bool isCurrent() => mounted && id == _searchId;
    if (query.startsWith('https://') && network.isOnline) {
      return _openLink(query, isCurrent);
    }
    _phone = phoneLibrary.search(query, limit: 50);
    // What is on the device first, then replaced by the answer of the server
    final InstantSearchResults local = await offlineLibrary.search(query);
    if (!isCurrent()) return;
    if (network.isOffline || !local.empty) {
      setState(() {
        _results = local;
        _isLocal = true;
      });
    }
    if (network.isOffline) {
      setState(() => _isSearching = false);
      return;
    }

    InstantSearchResults? results;
    try {
      results = await deezerAPI.instantSearch(
        query,
        includeBestResult: true,
        count: 5,
        includeTracks: true,
        includeAlbums: true,
        includeArtists: true,
        includePlaylists: true,
        includeUsers: true,
        includeFlowConfigs: true,
        includeLivestreams: true,
        includePodcasts: true,
        includePodcastEpisodes: true,
        includeChannels: true,
      );
    } catch (e) {
      Logger.root.warning('Search failed: $e');
    }
    if (!isCurrent()) return;
    setState(() {
      _isSearching = false;
      if (results != null) {
        _results = results;
        _isLocal = false;
      } else {
        _hasFailed = true;
      }
    });
  }

  /// Opens the link of a track, an album... of Deezer or Spotify.
  Future<void> _openLink(String link, bool Function() isCurrent) async {
    bool isOpen = false;
    bool hasFailed = false;
    try {
      isOpen = await openScreenByURL(link);
    } catch (e) {
      Logger.root.info('Link not opened: $e');
      hasFailed = true;
    }
    if (!isCurrent()) return;
    if (isOpen) {
      _controller.clear();
      _focus.unfocus();
      return _onTyped('');
    }
    setState(() {
      _isSearching = false;
      _hasFailed = hasFailed;
      _phone = InstantSearchResults();
      _results = InstantSearchResults();
      _isLocal = false;
    });
  }

  /// Remembers what was found: it comes back in the recent searches.
  void _remember(Object item) {
    cache.addToSearchHistory(item);
    final SearchHistoryItem? added = cache.searchHistory?.lastOrNull;
    if (added != null && _forgotten.remove(_idOf(added))) {
      pageCache.write(_forgottenKey, _forgotten.toList());
    }
    if (network.isOnline && !_isFile(item)) {
      deezerAPI.logSuccessfullSearchResult(item).catchError((Object _) {});
    }
  }

  static bool _isFile(Object item) => PhoneLibrary.owns(switch (item) {
        Track(:final id) => id,
        Album(:final id) => id,
        Artist(:final id) => id,
        Playlist(:final id) => id,
        _ => null,
      });

  void _open(Object item) {
    _remember(item);
    openItem(context, item);
  }

  Future<void> _playTrack(Track track) async {
    _remember(track);
    Track complete = track;
    // Search results do not have what is needed to play them
    if (network.isOnline && !musicLibrary.isOnDevice(track.id)) {
      complete = await deezerAPI.track(track.id ?? '');
    }
    await GetIt.I<AudioPlayerHandler>().playFromTrackList(
      [complete],
      complete.id ?? '',
      QueueSource(id: complete.id, text: 'Search'.i18n, source: 'track'),
    );
  }

  Future<void> _playEpisode(ShowEpisode episode) async {
    final Show show = await musicLibrary
        .show(episode.show?.id ?? '')
        .firstWhere((s) => s.episodes?.isNotEmpty ?? false);
    final int index = show.episodes!.indexWhere((e) => e.id == episode.id);
    await GetIt.I<AudioPlayerHandler>().playShowEpisode(
      show,
      index < 0 ? [episode] : show.episodes!,
      index: index < 0 ? 0 : index,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              TabTitle('Search'.i18n),
              SearchField(
                controller: _controller,
                focusNode: _focus,
                hint: network.reason == OfflineReason.noAccount
                    ? 'Search in my files'.i18n
                    : network.isOffline
                        ? 'Search in my downloads'.i18n
                        : 'Title, artist, album'.i18nOr('Search'),
                onChanged: _onTyped,
                onSubmitted: (text) {
                  if (text.trim().isNotEmpty) _search(text.trim());
                },
                onClear: _focus.unfocus,
                action: network.isOffline
                    ? null
                    : CircleButton(
                        icon: LineIcons.song_catcher,
                        label: 'What is playing?'.i18n,
                        color: Theme.of(context).primaryColor,
                        iconColor: Theme.of(context).colorScheme.onPrimary,
                        onPressed: () =>
                            Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute<void>(
                            builder: (context) => const CatcherScreen(),
                          ),
                        ),
                      ),
              ),
              SizedBox(
                height: 12,
                child: _isSearching
                    ? const Padding(
                        padding: EdgeInsets.fromLTRB(36, 6, 36, 4),
                        child: LinearProgressIndicator(
                          minHeight: 2,
                          backgroundColor: Colors.transparent,
                        ),
                      )
                    : null,
              ),
              ..._content(),
              const MiniBarSpace(),
            ],
          ),
        ),
      );

  List<Widget> _content() {
    if (_query.isNotEmpty) return _resultRows();
    final List<SearchHistoryItem> history = [
      for (final SearchHistoryItem item
          in (cache.searchHistory ?? const []).reversed)
        if (!_forgotten.contains(_idOf(item))) item,
    ];
    if (_focus.hasFocus && history.isNotEmpty) {
      return _historyRows(history.take(12), isWhole: true);
    }
    return [
      if (history.isNotEmpty)
        ..._historyRows(history.take(network.isOffline ? 12 : 3),
            isWhole: network.isOffline || history.length <= 3)
      else if (network.isOffline)
        StatusView(
          icon: LineIcons.offline,
          title: network.reason == OfflineReason.noAccount
              ? 'Search in my files'.i18n
              : 'Search your downloads'.i18n,
          message:
              'Offline, the search looks through what is on this device.'.i18n,
        ),
      if (!network.isOffline)
        for (final HomePageSection section in _sections) HomeSection(section),
    ];
  }

  static String _idOf(SearchHistoryItem item) =>
      '${item.type.name} ${item.data?.id}';

  /// Deezer can only erase its whole history: what is removed one by one is
  /// remembered here, until it is searched again.
  Set<String> _forgotten = {};
  static const String _forgottenKey = 'search_forgotten';

  Future<void> _loadForgotten() async {
    final Object? ids = await pageCache.read(_forgottenKey);
    if (ids is List && mounted) {
      setState(() => _forgotten = ids.whereType<String>().toSet());
    }
  }

  void _forget(SearchHistoryItem item) {
    setState(() => _forgotten.add(_idOf(item)));
    pageCache.write(_forgottenKey, _forgotten.toList());
  }

  void _clearHistory() {
    if (network.isOnline) {
      deezerAPI.callPipeApi(params: {
        'operationName': 'ClearSearchSuccessResult',
        'variables': {},
        'query':
            'mutation ClearSearchSuccessResult { clearSearchSuccessResult { __typename status } }'
      }).catchError((Object _) => <String, dynamic>{});
    }
    cache.searchHistory = [];
    cache.save();
    setState(() {});
  }

  List<Widget> _historyRows(Iterable<SearchHistoryItem> history,
          {required bool isWhole}) =>
      [
        SectionTitle(
          'Recent searches'.i18n,
          trailing: isWhole
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _clearHistory,
                  child: Text(
                    'Clear'.i18n,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AlchemyPalette.of(context).secondaryText,
                    ),
                  ),
                )
              : null,
          onTap: isWhole ? null : _focus.requestFocus,
        ),
        for (final SearchHistoryItem item in history) _historyRow(item),
      ];

  Widget _historyRow(SearchHistoryItem item) {
    final Object? data = item.data;
    final (ImageDetails? image, String? title, String subtitle) =
        _describe(data);
    return MediaRow(
      key: ValueKey(_idOf(item)),
      image: image,
      isRound: data is Artist,
      title: title ?? '',
      subtitle: subtitle,
      height: 64,
      onTap: () {
        if (data is Track) {
          _playTrack(data);
        } else if (data != null) {
          _open(data);
        }
      },
      trailing: IconButton(
        icon: Icon(
          LineIcons.cross,
          size: 21,
          color: AlchemyPalette.of(context).secondaryText,
          semanticLabel: 'Remove'.i18n,
        ),
        onPressed: () => _forget(item),
      ),
    );
  }

  Widget _itemRow(Object? item) => switch (item) {
        Track() => TrackTile(item, onTap: () => _playTrack(item)),
        Album() => AlbumTile(item, onTap: () => _open(item)),
        Artist() => ArtistHorizontalTile(item, onTap: () => _open(item)),
        Playlist() => PlaylistTile(item, onTap: () => _open(item)),
        Show() => ShowTile(item, onTap: () => _open(item)),
        ShowEpisode() => ShowEpisodeTile(
            item,
            show: item.show,
            onTap: () => _playEpisode(item),
          ),
        _ => const SizedBox.shrink(),
      };

  /// The best of what the phone holds. The rest is one tap away.
  List<Widget> _phoneRows() {
    if (_phone.empty) return const [];
    final List<Track> tracks = _phone.tracks!;
    return [
      SectionTitle(
        'On this phone'.i18n,
        onTap: tracks.length > 4
            ? () => push(
                  context,
                  TrackListScreen(
                    tracks,
                    title: 'On this phone'.i18n,
                    queueSource:
                        QueueSource(text: 'Search'.i18n, source: 'phone'),
                  ),
                )
            : null,
      ),
      for (final Artist artist in _phone.artists!.take(1)) _itemRow(artist),
      for (final Album album in _phone.albums!.take(2)) _itemRow(album),
      for (final Track track in tracks.take(4))
        TrackTile(
          track,
          showOrigin: false,
          onTap: () {
            _remember(track);
            playPhoneTracks(tracks, track, title: 'Search'.i18n);
          },
        ),
    ];
  }

  List<Widget> _resultRows() {
    final InstantSearchResults? results = _results;
    if (results == null) {
      return [
        ..._phoneRows(),
        if (_hasFailed)
          StatusView.unavailable(onRetry: () => _search(_query))
        else
          const LoadingRows(count: 6),
      ];
    }
    if (results.empty) {
      return [
        ..._phoneRows(),
        if (_isSearching)
          const LoadingRows(count: 6)
        else if (_phone.empty)
          StatusView(
            icon: LineIcons.search,
            title: 'Nothing found'.i18n,
            message: network.isOffline
                ? 'Offline searches are only performed against your downloaded content.'
                    .i18n
                : "Oops, looks like we couldn't find what you are looking for."
                    .i18n,
          ),
      ];
    }
    final Object? best = results.bestResult;
    return [
      if (_isLocal && network.isOnline)
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 6, pageMargin, 0),
          child: Text(
            _hasFailed
                ? 'Deezer does not answer: here is what is on this device.'.i18n
                : 'On this device'.i18n,
            style: TextStyle(color: AlchemyPalette.of(context).secondaryText),
          ),
        ),
      if (best != null && best is! ShowEpisode) ...[
        SectionTitle('Top result'.i18n),
        _BestResult(
          best,
          onTap: () => best is Track ? _playTrack(best) : _open(best),
        ),
      ],
      ..._section<Track>(
        'Tracks'.i18n,
        results.tracks,
        () => TrackListScreen(
          results.tracks!,
          queueSource: QueueSource(
              id: _query, source: 'track', text: 'Search'.i18n),
          load: () async => deezerAPI.completeTracks((await deezerAPI
                      .instantSearch(_query, includeTracks: true, count: 100))
                  .tracks ??
              const []),
        ),
      ),
      ..._phoneRows(),
      ..._section<Artist>(
        'Artists'.i18n,
        results.artists,
        () => _all('Artists'.i18n, results.artists!,
            () => deezerAPI.instantSearch(_query, includeArtists: true, count: 50),
            (r) => r.artists),
      ),
      ..._section<Album>(
        'Albums'.i18n,
        results.albums,
        () => _all('Albums'.i18n, results.albums!,
            () => deezerAPI.instantSearch(_query, includeAlbums: true, count: 50),
            (r) => r.albums),
      ),
      ..._section<Playlist>(
        'Playlists'.i18n,
        results.playlists,
        () => _all(
            'Playlists'.i18n,
            results.playlists!,
            () => deezerAPI.instantSearch(_query,
                includePlaylists: true, count: 50),
            (r) => r.playlists),
      ),
      ..._section<Show>(
        'Podcasts'.i18n,
        results.shows,
        () => _all('Podcasts'.i18n, results.shows!,
            () => deezerAPI.instantSearch(_query, includePodcasts: true, count: 50),
            (r) => r.shows),
      ),
      ..._section<ShowEpisode>(
        'Episodes'.i18n,
        results.episodes,
        () => _all(
            'Episodes'.i18n,
            results.episodes!,
            () => deezerAPI.instantSearch(_query,
                includePodcastEpisodes: true, count: 50),
            (r) => r.episodes),
      ),
    ];
  }

  Widget _all<T extends Object>(
          String title,
          List<T> items,
          Future<InstantSearchResults> Function() load,
          List<T>? Function(InstantSearchResults results) pick) =>
      ItemListScreen<T>(
        title: title,
        items: items,
        load: () async => pick(await load()) ?? const [],
        builder: (context, items, i) => _itemRow(items[i]),
      );

  List<Widget> _section<T extends Object>(
      String title, List<T>? items, Widget Function() all) {
    if (items == null || items.isEmpty) return const [];
    return [
      SectionTitle(
        title,
        onTap: items.length > 3 ? () => push(context, all()) : null,
      ),
      for (final T item in items.take(_isLocal ? 6 : 4)) _itemRow(item),
    ];
  }
}

/// Image, name and nature of anything that can be found.
(ImageDetails?, String?, String) _describe(Object? item) => switch (item) {
      Track(:final image, :final title, :final artistString) => (
          image,
          title,
          'Track by %s'
              .i18nOr('%s')
              .replaceFirst('%s', artistString ?? ''),
        ),
      Album(:final image, :final title, :final artistString) => (
          image,
          title,
          'Album by %s'
              .i18nOr('%s')
              .replaceFirst('%s', artistString ?? ''),
        ),
      Artist(:final image, :final name) => (image, name, 'Artist'.i18n),
      Playlist(:final image, :final title) => (image, title, 'Playlist'.i18n),
      Show(:final image, :final name) => (image, name, 'Podcast'.i18n),
      _ => (null, '', ''),
    };

/// The match that is most likely the right one, larger than the others.
class _BestResult extends StatelessWidget {
  final Object item;
  final VoidCallback onTap;
  const _BestResult(this.item, {required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (ImageDetails? image, String? title, String subtitle) =
        _describe(item);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin),
      child: Material(
        color: AlchemyPalette.of(context).surface,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Cover(image, size: 84, isRound: item is Artist),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: displayStyle(16),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AlchemyPalette.of(context).secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
