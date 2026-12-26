import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../api/cache.dart';
import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/music_pages.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../settings.dart';
import '../utils/connectivity.dart';
import '../utils/text_search.dart';
import '../utils/service_keys.dart';
import 'catcher_screen.dart';
import 'awaited.dart';
import 'components.dart';
import 'elements.dart';
import 'home_screen.dart';
import 'item_lists.dart';
import 'podcast_rows.dart';
import 'links.dart';
import 'phone_screen.dart';
import 'theme.dart';
import 'tiles.dart';

/// What the results are narrowed to. Only who has it is asked for it.
enum _Scope {
  all,
  music,
  podcasts;

  bool get hasMusic => this != podcasts;
  bool get hasPodcasts => this != music;
}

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
  SearchResults? _results;

  /// They come after the music, from somewhere else
  SearchResults _podcasts = SearchResults();
  bool _isSearchingPodcasts = false;
  bool _havePodcastsFailed = false;

  /// What each was last asked for
  String _musicFor = '';
  String _podcastsFor = '';

  _Scope _chosenScope = _Scope.all;

  /// The device has everything it has to say at once
  bool get _canChoose =>
      network.isOnline && !_staysHere && !_query.startsWith('https://');
  _Scope get _scope => _canChoose ? _chosenScope : _Scope.all;

  /// Found among the files of the phone, whatever the network
  SearchResults _phone = SearchResults();

  /// Results found on the device only
  bool _isLocal = false;

  /// Typed, and not sent to YouTube Music before the user says so
  bool _staysHere = false;
  List<HomePageSection> _sections = cache.searchSections;

  @override
  void initState() {
    super.initState();
    _loadSections();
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
          await catalog.explorePage();
      if (sections.isEmpty) return;
      cache.searchSections = sections;
      await cache.save();
      if (mounted) setState(() => _sections = sections);
    } catch (e) {
      Logger.root.info('Search page not loaded: $e');
    }
  }

  /// Identifies the latest search: a slow answer to a previous one is ignored,
  /// otherwise it would replace the results of what is now in the field.
  int _searchId = 0;

  void _onTyped(String text) {
    _debounce?.cancel();
    final String query = text.trim();
    _suggest(query);
    if (query.isEmpty) {
      _searchId++;
      setState(() {
        _query = '';
        _results = null;
        _isSearching = false;
        _hasFailed = false;
        _podcasts = SearchResults();
        _isSearchingPodcasts = false;
        _musicFor = _podcastsFor = '';
      });
      return;
    }
    // The device answers at once: no need to wait for the end of the word
    final bool isHere = network.isOffline || !settings.searchSuggestions;
    _debounce = Timer(
      Duration(milliseconds: isHere ? 60 : 280),
      () => _search(query, isTyped: true),
    );
  }

  /// What others search for that begins like this
  List<String> _suggestions = const [];
  String _suggestedFor = '';

  Future<void> _suggest(String query) async {
    _suggestedFor = query;
    if (query.length < 2 ||
        network.isOffline ||
        !settings.searchSuggestions ||
        query.startsWith('http')) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = const []);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (query != _suggestedFor) return;
    try {
      final List<String> found = await catalog.music.suggestions(query);
      if (!mounted || query != _suggestedFor) return;
      setState(() => _suggestions = found);
    } catch (e) {
      Logger.root.info('No suggestions: $e');
    }
  }

  void _take(String suggestion) {
    _controller.text = suggestion;
    _focus.unfocus();
    _search(suggestion);
  }

  /// [isTyped] when it may not be over: unless the user agrees, nothing leaves
  /// the phone before that.
  Future<void> _search(String query, {bool isTyped = false}) async {
    final bool staysHere = isTyped && !settings.searchSuggestions;
    _debounce?.cancel();
    final int id = ++_searchId;
    setState(() {
      _staysHere = staysHere;
      _query = query;
      _isSearching = true;
      _hasFailed = false;
      _isSearchingPodcasts = false;
      _musicFor = _podcastsFor = '';
    });

    bool isCurrent() => mounted && id == _searchId;
    if (query.startsWith('https://') && network.isOnline && !staysHere) {
      _podcasts = SearchResults();
      return _openLink(query, isCurrent);
    }
    _phone = musicLibrary.searchPhone(query, limit: 50);
    // What is on the device first, then replaced by the answer of the server
    final SearchResults local = await offlineLibrary.search(query);
    if (!isCurrent()) return;
    final bool isOver = network.isOffline || staysHere;
    if (isOver || !_scope.hasMusic || !local.empty) {
      setState(() {
        _results = local;
        _isLocal = true;
      });
    }
    if (isOver || !_scope.hasMusic) setState(() => _isSearching = false);
    if (isOver) {
      // Those on the device are among the others
      setState(() => _podcasts = SearchResults());
      return;
    }
    await Future.wait([
      // Unless a filter was touched meanwhile
      if (_scope.hasMusic && _musicFor != query) _searchMusic(query, id),
      if (_scope.hasPodcasts && _podcastsFor != query)
        _searchPodcasts(query, id, isTyped: isTyped),
    ]);
  }

  /// The part that was not asked for yet comes now.
  void _choose(_Scope scope) {
    _focus.unfocus();
    setState(() => _chosenScope = scope);
    if (scope.hasMusic && _musicFor != _query) {
      _searchMusic(_query, _searchId);
    }
    if (scope.hasPodcasts && _podcastsFor != _query) {
      _searchPodcasts(_query, _searchId);
    }
  }

  Future<void> _searchPodcasts(String query, int id,
      {bool isTyped = false}) async {
    setState(() {
      _podcastsFor = query;
      _isSearchingPodcasts = true;
      _havePodcastsFailed = false;
      // Next to the music of a search, not the podcasts of another
      if (_scope == _Scope.all) _podcasts = SearchResults();
    });
    // Not one request for each letter
    if (isTyped) await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted || id != _searchId) return;
    SearchResults? found;
    try {
      found = await catalog.searchPodcasts(query);
    } catch (e) {
      Logger.root.info('No podcasts: $e');
    }
    if (!mounted || id != _searchId) return;
    setState(() {
      _isSearchingPodcasts = false;
      _havePodcastsFailed = found == null;
      _podcasts = found ?? SearchResults();
    });
  }

  Future<void> _searchMusic(String query, int id) async {
    setState(() {
      _musicFor = query;
      _isSearching = true;
      _hasFailed = false;
    });
    SearchResults? results;
    try {
      results = await catalog.search(query);
    } catch (e) {
      Logger.root.warning('Search failed: $e');
    }
    if (!mounted || id != _searchId) return;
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

  /// Opens the link of a track, an album... of YouTube or Spotify, or of a
  /// podcast.
  Future<void> _openLink(String link, bool Function() isCurrent) async {
    bool isOpen = false;
    bool hasFailed = false;
    try {
      isOpen = await openLink(link);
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
      _phone = SearchResults();
      _results = SearchResults();
      _isLocal = false;
    });
  }

  /// Remembers what was found: it comes back in the recent searches.
  void _remember(Object item) {
    if (settings.keepSearches && !isListeningPrivately.value) {
      cache.addToSearchHistory(item);
    }
  }

  void _open(Object item) {
    _remember(item);
    openItem(context, item);
  }

  Future<void> _playTrack(Track track) async {
    _remember(track);
    // Goes on with what sounds like it, rather than stopping there
    if (network.isOnline && !PhoneLibrary.owns(track.id)) {
      return GetIt.I<AudioPlayerHandler>()
          .playMix(track);
    }
    await GetIt.I<AudioPlayerHandler>().playFromTrackList(
      [track],
      track.id ?? '',
      QueueSource(id: track.id, text: 'Search'.i18n, source: 'track'),
    );
  }

  Future<void> _playEpisode(ShowEpisode episode) async {
    if (!musicLibrary.isPlayable(episode.id)) return tellNotDownloaded();
    _remember(episode);
    if (episode.show case final Show show
        when network.isOnline && show.name != null) {
      return playEpisode(episode, show);
    }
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
                hint: network.isOffline
                    ? 'Search in my downloads'.i18n
                    : 'Title, artist, podcast'.i18nOr('Search'),
                onChanged: _onTyped,
                onSubmitted: (text) {
                  if (text.trim().isNotEmpty) _search(text.trim());
                },
                onClear: _focus.unfocus,
                action: network.isOffline || !ServiceKey.canRecognizeSongs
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
                child: _isSearching ||
                        (_isSearchingPodcasts && _scope == _Scope.podcasts)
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
    if (_query.isNotEmpty) {
      return [
        if (_canChoose)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: ChipRow<_Scope>(
              selected: _scope,
              onSelected: _choose,
              labels: {
                _Scope.all: 'All'.i18n,
                _Scope.music: 'Music'.i18nOr('Tracks'),
                _Scope.podcasts: 'Podcasts'.i18n,
              },
            ),
          ),
        if (_focus.hasFocus)
          for (final String text in _suggestions.take(4))
            if (text != _query)
              GroupRow(
                icon: LineIcons.search,
                title: text,
                trailing: const SizedBox.shrink(),
                onTap: () => _take(text),
              ),
        if (_staysHere && network.isOnline)
          GroupRow(
            icon: LineIcons.search,
            iconColor: Theme.of(context).primaryColor,
            title: 'Search online'.i18n,
            onTap: () {
              _focus.unfocus();
              _search(_query);
            },
          ),
        ..._resultRows(),
      ];
    }
    final List<SearchHistoryItem> history =
        (cache.searchHistory ?? const []).reversed.toList();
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
          title: 'Search your downloads'.i18n,
          message:
              'Offline, the search looks through what is on this device.'.i18n,
        ),
      if (!network.isOffline)
        for (final HomePageSection section in _sections) HomeSection(section),
    ];
  }

  static String _idOf(SearchHistoryItem item) =>
      '${item.type.name} ${item.data?.id}';

  void _forget(SearchHistoryItem item) {
    setState(() => cache.searchHistory?.remove(item));
    cache.save();
  }

  void _clearHistory() {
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
        } else if (data is ShowEpisode) {
          _playEpisode(data);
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
            namesShow: item.show?.name != null,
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
    final List<Widget> found = _foundRows();
    if (found.isEmpty) {
      final bool isPending = _scope.hasMusic && _isSearching ||
          _scope.hasPodcasts && _isSearchingPodcasts;
      final bool hasFailed = _scope.hasMusic && _hasFailed ||
          _scope.hasPodcasts && _havePodcastsFailed;
      return [
        if (_scope.hasMusic) ..._phoneRows(),
        if (isPending)
          const LoadingRows(count: 6)
        else if (hasFailed)
          StatusView.unavailable(onRetry: () => _search(_query))
        else if ((_phone.empty || !_scope.hasMusic) &&
            !(_staysHere && network.isOnline))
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
    return [
      if (_isLocal && network.isOnline && _scope.hasMusic)
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 12, pageMargin, 0),
          child: Text(
            _hasFailed
                ? 'No answer from the network: here is what is on this device.'.i18n
                : 'On this device'.i18n,
            style: TextStyle(color: AlchemyPalette.of(context).secondaryText),
          ),
        ),
      ...found,
    ];
  }

  /// Every section that has something. Without what is on the phone: it never
  /// makes up for what the network did not give.
  List<Widget> _foundRows() {
    final SearchResults results = _results ?? SearchResults();
    // Those of the device until the others come, or if they never do
    final bool isLocal = _podcasts.empty && _isLocal;
    final SearchResults podcasts = !_scope.hasPodcasts
        ? SearchResults()
        : isLocal
            ? results
            : _podcasts;
    final List<Show>? shows = podcasts.shows;
    final List<ShowEpisode>? episodes = podcasts.episodes;
    final bool isAlone = _scope == _Scope.podcasts;
    final List<Widget> podcastRows = _section<Show>(
      'Podcasts'.i18n,
      shows,
      isLocal
          ? null
          : () => ItemListScreen<Show>(
                title: 'Podcasts'.i18n,
                items: shows!,
                load: () => catalog.podcasts.search(_query, limit: 50),
                builder: (context, items, i) => _itemRow(items[i]),
              ),
      count: isLocal ? 6 : 4,
    );
    final List<Widget> episodeRows = _section<ShowEpisode>(
      'Episodes'.i18n,
      episodes,
      isLocal
          ? null
          : () => ItemListScreen<ShowEpisode>(
                title: 'Episodes'.i18n,
                items: episodes!,
                load: () => catalog.podcasts.searchEpisodes(_query, limit: 100),
                builder: (context, items, i) => _itemRow(items[i]),
              ),
      count: isAlone ? 20 : (isLocal ? 6 : 4),
    );
    if (isAlone) return [...podcastRows, ...episodeRows];

    // Asked for by its name: not under all the music that looks like it
    final String plain = normalizeText(_query);
    bool isNamed(String? name) =>
        matchScore(plain, normalizeText(name ?? '')) >= 90;
    final bool isPodcast = shows?.take(4).any((s) => isNamed(s.name)) ?? false;
    // A title of one or two words could be the one of any song
    final bool isEpisode = plain.split(' ').length > 2 &&
        (episodes?.take(4).any((e) => isNamed(e.title)) ?? false);
    final Object? best = results.bestResult;
    Widget Function()? more(Widget Function() all) => _isLocal ? null : all;
    final List<Widget> first = [
      if (best != null && best is! ShowEpisode) ...[
        SectionTitle('Top result'.i18n),
        if (best is Track)
          Awaited(
            best,
            builder: (context, track) =>
                _BestResult(track, onTap: () => _playTrack(track)),
          )
        else
          _BestResult(best, onTap: () => _open(best)),
      ],
      ..._section<Track>(
        'Tracks'.i18n,
        results.tracks,
        more(() => TrackListScreen(
              results.tracks!,
              queueSource: QueueSource(
                  id: _query, source: 'track', text: 'Search'.i18n),
              load: () =>
                  catalog.searchOnly<Track>(_query, MusicFilter.songs),
            )),
      ),
      if (isPodcast) ...podcastRows,
      if (isEpisode) ...episodeRows,
    ];
    final List<Widget> others = [
      ..._section<Artist>(
        'Artists'.i18n,
        results.artists,
        more(() =>
            _all('Artists'.i18n, results.artists!, MusicFilter.artists)),
      ),
      ..._section<Album>(
        'Albums'.i18n,
        results.albums,
        more(
            () => _all('Albums'.i18n, results.albums!, MusicFilter.albums)),
      ),
      ..._section<Playlist>(
        'Playlists'.i18n,
        results.playlists,
        more(() => _all(
            'Playlists'.i18n, results.playlists!, MusicFilter.playlists)),
      ),
      if (!isPodcast) ...podcastRows,
      if (!isEpisode) ...episodeRows,
    ];
    return first.isEmpty && others.isEmpty
        ? const []
        : [...first, ..._phoneRows(), ...others];
  }

  Widget _all<T extends Object>(
          String title, List<T> items, MusicFilter filter) =>
      ItemListScreen<T>(
        title: title,
        items: items,
        load: () => catalog.searchOnly<T>(_query, filter),
        builder: (context, items, i) => _itemRow(items[i]),
      );

  List<Widget> _section<T extends Object>(
      String title, List<T>? items, Widget Function()? all,
      {int? count}) {
    if (items == null || items.isEmpty) return const [];
    return [
      SectionTitle(
        title,
        // There may be more, whatever is shown here
        onTap: all == null ? null : () => push(context, all()),
      ),
      for (final T item in items.take(count ?? (_isLocal ? 6 : 4)))
        _itemRow(item),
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
      ShowEpisode(:final image, :final title, :final show) => (
          image ?? show?.image,
          title,
          show?.name ?? 'Podcast'.i18n,
        ),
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
