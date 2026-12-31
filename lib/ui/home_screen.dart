import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../api/cache.dart';
import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/importer.dart';
import '../api/made_lists.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../settings.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/data_use.dart';
import 'components.dart';
import 'details_screens.dart';
import 'downloaded_screen.dart';
import 'elements.dart';
import 'flow_row.dart';
import 'item_lists.dart';
import 'library.dart';
import 'made_cover.dart';
import 'menu.dart';
import 'phone_screen.dart';
import 'podcast_rows.dart';
import 'settings/privacy_screen.dart';
import 'theme.dart';
import 'tiles.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HomePage? _page;
  bool _isLoading = true;
  bool _isFresh = false;

  @override
  void initState() {
    super.initState();
    _load();
    network.addListener(_onNetwork);
    importer.addListener(_onImport);
    userLibrary.addListener(_onLibrary);
  }

  @override
  void dispose() {
    network.removeListener(_onNetwork);
    importer.removeListener(_onImport);
    userLibrary.removeListener(_onLibrary);
    _ahead?.cancel();
    super.dispose();
  }

  int _podcasts = userLibrary.count(LibraryKind.shows);

  /// Another podcast is followed: its episodes come too
  void _onLibrary() {
    final int count = userLibrary.count(LibraryKind.shows);
    if (count > _podcasts && network.isOnline) _refreshPodcasts();
    _podcasts = count;
  }

  void _refreshPodcasts() => inBackground(
      'podcasts',
      () => podcastNews.refresh(
          isFrugal: dataUse.level == DataSaving.most));

  Object? _imported = importer.library;

  /// The mixes have a lot more to start from
  void _onImport() {
    if (importer.isBusy || identical(importer.library, _imported)) return;
    _imported = importer.library;
    if (mounted) _load();
  }

  void _onNetwork() {
    if (!mounted) return;
    setState(() {});
    if (network.isOnline && !_isFresh && !_isLoading) _load();
  }

  /// The saved page at once, then the one of the day.
  Future<void> _load() async {
    _isLoading = true;
    if (_page == null) {
      try {
        final HomePage saved = await HomePage().load();
        if (mounted) setState(() => _page = saved);
      } catch (_) {
        // First run
      }
    }
    if (await isConnected()) {
      // On their own: feeds are slow, and the music does not wait for them
      _refreshPodcasts();
      await _refresh();
      _ahead?.cancel();
      // Once the covers are there
      _ahead = Timer(const Duration(milliseconds: 1500), _prepareMixes);
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Timer? _ahead;

  /// Flow and the first mixes start at once: they are looked for while the page
  /// is read.
  Future<void> _prepareMixes() async {
    try {
      final DataSaving saving = await dataUse.check();
      if (saving == DataSaving.most) return;
      final Track? first =
          await catalog.prepareFlow(isRefreshed: saving == DataSaving.off);
      if (first != null) {
        await GetIt.I<AudioPlayerHandler>().getReady(first.toMediaItem());
      }
      if (saving != DataSaving.off) return;
      final List<String> mixes = [
        for (final HomePageSection section in [
          ?_page?.mainSection,
          ...?_page?.sections,
        ])
          for (final HomePageItem? item in section.items ?? const [])
            if (item?.value case Mix(:final String id)) id,
      ];
      for (final String id in mixes.take(3)) {
        if (!mounted || network.isOffline) return;
        await catalog.prepareMix(id);
      }
    } catch (e) {
      Logger.root.info('Mixes not ready: $e');
    }
  }

  Future<void> _refresh() async {
    for (int attempt = 0; attempt < 3 && mounted; attempt++) {
      // The network can still be waking up when the app opens
      if (attempt > 0) await Future<void>.delayed(Duration(seconds: attempt));
      try {
        final HomePage page = await catalog.homePage();
        // Only what is made here: nothing came from the network
        if (page.sections.isEmpty) continue;
        _isFresh = true;
        if (mounted) setState(() => _page = page);
        await page.save();
        return;
      } catch (e) {
        Logger.root.info('Home page not refreshed: $e');
      }
      if (network.isOffline) return;
    }
  }

  /// Greeting that matches the time of day
  String get _greeting {
    final int hour = DateTime.now().hour;
    if (hour < 5 || hour >= 18) return 'Good evening'.i18n;
    if (hour < 12) return 'Good morning'.i18n;
    return 'Good afternoon'.i18n;
  }

  @override
  Widget build(BuildContext context) {
    final HomePage? page = _page;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Refreshable(
          _load,
          child: ListView(
            children: [
              _header(context),
              _QuickAccess(page),
              if (network.isOffline)
                // What comes from the network cannot be played: this can
                const _OfflineHome()
              else ...[
                if (page == null && _isLoading) ...[
                  const SizedBox(height: 20),
                  const LoadingRows(count: 5),
                ] else if (page == null)
                  StatusView.unavailable(onRetry: _load),
                ..._sections(page),
              ],
              const MiniBarSpace(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 20, pageMargin, 26),
        child: Row(
          children: [
            Expanded(child: FittedText(_greeting, size: 25)),
            // Never on without it being seen
            ValueListenableBuilder(
              valueListenable: isListeningPrivately,
              builder: (context, isPrivate, _) => isPrivate
                  ? CircleButton(
                      icon: LineIcons.eye_hidden,
                      label: 'Private listening'.i18n,
                      color: Theme.of(context).primaryColor,
                      iconColor: Theme.of(context).colorScheme.onPrimary,
                      onPressed: () {
                        setPrivateListening(false);
                        toast('Private listening is off'.i18n);
                      },
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
}

List<Widget> _sections(HomePage? page) => [
      if (page?.flowSection != null) HomeSection(page!.flowSection!),
      const ResumeRow(),
      if (page?.mainSection != null)
        HomeSection(page!.mainSection!, cardSize: 210),
      const NewEpisodesRow(),
      for (final HomePageSection section in page?.sections ?? const [])
        HomeSection(section),
    ];

/// Page of a genre, a mood...
class ChannelScreen extends StatefulWidget {
  final Channel channel;
  const ChannelScreen(this.channel, {super.key});

  @override
  State<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends State<ChannelScreen> {
  HomePage? _page;
  bool _hasFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _hasFailed = false);
    HomePage? page;
    try {
      if (await isConnected()) {
        page = await catalog.page(widget.channel.target ?? '');
      }
    } catch (e) {
      Logger.root.warning('Channel not loaded: $e');
    }
    if (!mounted) return;
    setState(() {
      _page = page ?? _page;
      _hasFailed = page == null;
    });
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: widget.channel.title ?? '',
        onRefresh: _load,
        children: _page != null
            ? _sections(_page)
            : [
                if (_hasFailed)
                  StatusView.unavailable(onRetry: _load)
                else
                  const LoadingRows(),
              ],
      );
}

/// Six things one tap away: what is loved, what was played lately, the first
/// playlists. Everything comes from the cache: it is there on the first frame.
class _QuickAccess extends StatelessWidget {
  final HomePage? page;
  const _QuickAccess(this.page);

  static const int _count = 6;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
            [offlineLibrary, phoneLibrary, userLibrary, network]),
        builder: (context, _) => _build(context),
      );

  /// Albums, playlists and artists, the most useful first.
  List<Object> _items() {
    final bool isOffline = network.isOffline;
    final List<Playlist> playlists = [
      for (final Playlist p in [
        ...userLibrary.playlists,
        ...userLibrary.lovedPlaylists,
      ])
        if (!isOffline ||
            offlineLibrary.hasPlaylist(p.id) ||
            musicLibrary.countOnDevice(p.tracks) > 0)
          p,
    ];
    if (isOffline) {
      return playlists.take(phoneLibrary.isEmpty ? 4 : 3).toList();
    }

    final List<Album> albums = [];
    final List<Artist> artists = [];
    final Set<String?> seen = {null, ''};
    for (final Track track in cache.history.reversed.take(200)) {
      final Album? album = track.album;
      if (album?.title != null && seen.add(album!.id)) {
        albums.add(Album(
          id: album.id,
          title: album.title,
          image: album.image?.thumb == null ? track.image : album.image,
          artists: track.artists,
        ));
      }
      final Artist? artist = track.artists?.firstOrNull;
      if (artist?.image?.thumb != null && seen.add(artist!.id)) {
        artists.add(artist);
      }
    }
    final List<Object> suggested = [
      for (final HomePageSection? section in [
        page?.mainSection,
        ...?page?.sections,
      ])
        for (final HomePageItem? item in section?.items ?? const [])
          if (item?.value case final Object value
              when value is Playlist || value is Album)
            value,
    ];
    // A mix first, then whatever is left. A name comes once: an album and its
    // playlist, side by side, look like a mistake
    final Set<String> names = {};
    return [
      ...albums.take(2),
      ...playlists.take(2),
      ...artists.take(1),
      ...playlists.skip(2),
      ...albums.skip(2),
      ...suggested,
    ].where((item) => names.add(_nameOf(item))).take(_count - 1).toList();
  }

  static String _nameOf(Object item) =>
      switch (item) {
        Playlist(:final title) => title,
        Album(:final title) => title,
        Artist(:final name) => name,
        _ => null,
      } ??
      '';

  Widget _build(BuildContext context) {
    final List<Widget> tiles = [
      _tile(
        context,
        title: 'Favorites'.i18n,
        cover: const ColoredBox(
          color: AlchemyColors.gold,
          child: Icon(
            LineIcons.heart_fill,
            color: AlchemyColors.onGold,
            size: 32,
          ),
        ),
        onTap: () => push(
          context,
          PlaylistDetails(userLibrary.favorites),
        ),
      ),
      if (network.isOffline)
        _tile(
          context,
          title: 'Downloads'.i18n,
          cover: ColoredBox(
            color: Theme.of(context).primaryColor,
            child: Icon(
              LineIcons.download,
              color: Theme.of(context).colorScheme.onPrimary,
              size: 26,
            ),
          ),
          onTap: () => push(context, const DownloadedScreen()),
        ),
      if (network.isOffline && !phoneLibrary.isEmpty)
        _tile(
          context,
          title: 'On this phone'.i18n,
          cover: const ColoredBox(
            color: PhoneColors.mint,
            child: Icon(LineIcons.phone, color: PhoneColors.onMint, size: 26),
          ),
          onTap: () => push(context, const PhoneScreen()),
        ),
      for (final Object item in _items())
        _tile(
          context,
          title: _nameOf(item),
          cover: switch (item) {
            Playlist(:final String id) when MadeLists.owns(id) =>
              MadeCover(id, size: 56, radius: 0),
            Playlist() =>
              CoverOf(item, builder: _cover),
            Album(:final image) => _cover(context, image),
            Artist(:final image) => _cover(context, image),
            _ => _cover(context, null),
          },
          onTap: () => openItem(context, item),
          onHold: () => switch (item) {
            Playlist() =>
              MenuSheet().defaultPlaylistMenu(item, context: context),
            Album() => MenuSheet().defaultAlbumMenu(item, context: context),
            Artist() => MenuSheet().defaultArtistMenu(item, context: context),
            _ => null,
          },
        ),
    ];
    // No hole at the end
    if (tiles.length.isOdd && tiles.length > 1) tiles.removeLast();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin),
      child: Column(
        children: [
          for (int i = 0; i < tiles.length; i += 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(child: tiles[i]),
                  if (i + 1 < tiles.length) ...[
                    const SizedBox(width: 10),
                    Expanded(child: tiles[i + 1]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  static Widget _cover(BuildContext context, ImageDetails? image) =>
      Cover.pictureOf(context, image, 56);

  Widget _tile(
    BuildContext context, {
    required String title,
    required Widget cover,
    required VoidCallback onTap,
    VoidCallback? onHold,
  }) =>
      Material(
        color: AlchemyPalette.of(context).tile,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onHold,
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                SizedBox.square(dimension: 56, child: cover),
                const SizedBox(width: 10),
                Expanded(
                  child: FittedText(
                    title,
                    size: 14,
                    style: (size) => TextStyle(
                      fontSize: size,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      );
}

/// Home without a network: only things that play.
class _OfflineHome extends StatefulWidget {
  const _OfflineHome();

  @override
  State<_OfflineHome> createState() => _OfflineHomeState();
}

class _OfflineHomeState extends State<_OfflineHome> {
  List<Playlist> _playlists = const [];
  List<Album> _albums = const [];
  List<Artist> _artists = const [];
  List<Show> _shows = const [];
  bool _isReady = false;

  @override
  void initState() {
    super.initState();
    _load();
    offlineLibrary.addListener(_load);
    phoneLibrary.addListener(_load);
  }

  @override
  void dispose() {
    offlineLibrary.removeListener(_load);
    phoneLibrary.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final List<Playlist> playlists =
        await offlineLibrary.playlists(except: UserLibrary.favoritesId);
    final List<Album> albums = await offlineLibrary.albums(withPartial: true);
    final List<Artist> artists = await offlineLibrary.artists();
    final List<Show> shows = await offlineLibrary.shows();
    if (!mounted) return;
    setState(() {
      _playlists = playlists;
      _albums = albums;
      _artists = artists;
      _shows = shows;
      _isReady = true;
    });
  }

  /// Last tracks played, without repeats, that are on the device
  List<Track> get _recents {
    final Set<String> seen = {};
    return cache.history.reversed
        .where((t) => musicLibrary.isOnDevice(t.id) && seen.add(t.id!))
        .take(5)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isReady) return const LoadingRows(count: 4);
    if (offlineLibrary.isEmpty && phoneLibrary.isEmpty) {
      return StatusView(
        icon: LineIcons.download,
        title: 'Nothing downloaded yet'.i18n,
        message:
            'Tap the arrow of an album or a playlist: it will play here without a network.'
                .i18n,
      );
    }
    final List<Track> recents = _recents;
    final List<Album> files = phoneLibrary.recentAlbums();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
          child: _OfflineFlowCard(),
        ),
        const ResumeRow(),
        if (_playlists.isNotEmpty) ...[
          SectionTitle(
            'Your Playlists'.i18n,
            onTap: () => push(context, const LibraryPlaylists()),
          ),
          CardList(
            count: _playlists.length,
            titles: _playlists.map((item) => item.title),
            builder: (context, i) => PlaylistCard(_playlists[i]),
          ),
        ],
        if (recents.isNotEmpty) ...[
          SectionTitle(
            'Recently played'.i18n,
            onTap: () => push(context, const HistoryScreen()),
          ),
          for (final Track track in recents)
            TrackTile(
              track,
              key: ValueKey(track.id),
              onTap: () => GetIt.I<AudioPlayerHandler>().playFromTrackList(
                recents,
                track.id ?? '',
                QueueSource(text: 'History'.i18n, source: 'history'),
              ),
            ),
        ],
        if (files.isNotEmpty) ...[
          SectionTitle(
            'On this phone'.i18n,
            onTap: () => push(context, const PhoneScreen()),
          ),
          CardList(
            count: files.length,
            titles: files.map((item) => item.title),
            builder: (context, i) => AlbumCard(files[i]),
          ),
        ],
        if (_albums.isNotEmpty) ...[
          SectionTitle('Albums'.i18n),
          CardList(
            count: _albums.length,
            titles: _albums.map((item) => item.title),
            builder: (context, i) => AlbumCard(_albums[i]),
          ),
        ],
        if (_artists.isNotEmpty) ...[
          SectionTitle('Artists'.i18n),
          CardList(
            count: _artists.length,
            titles: _artists.map((item) => item.name),
            size: 112,
            hasSubtitle: false,
            builder: (context, i) => ArtistCard(_artists[i], size: 112),
          ),
        ],
        if (_shows.isNotEmpty) ...[
          SectionTitle('Podcasts'.i18n),
          CardList(
            count: _shows.length,
            titles: _shows.map((item) => item.name),
            builder: (context, i) => ShowCard(_shows[i]),
          ),
        ],
      ],
    );
  }
}

/// Endless mix of what is on the device.
class _OfflineFlowCard extends StatelessWidget {
  const _OfflineFlowCard();

  @override
  Widget build(BuildContext context) {
    final Color liquid = Theme.of(context).primaryColor;
    final Color onLiquid = Theme.of(context).colorScheme.onPrimary;
    return Material(
      color: liquid,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => GetIt.I<AudioPlayerHandler>()
            .playFromMix(Mix(id: 'flow')),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 18, 20),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Offline Flow'.i18n,
                      style: displayStyle(19, color: onLiquid),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      offlineLibrary.isEmpty
                          ? 'A mix of your files, led by what you love.'.i18n
                          : 'A mix of your downloads, led by what you love.'
                              .i18n,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: onLiquid,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              CircleAvatar(
                radius: 27,
                backgroundColor: onLiquid,
                child: Icon(LineIcons.play, size: 24, color: liquid),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row, a grid, or a few tracks.
class HomeSection extends StatelessWidget {
  final HomePageSection section;

  /// Of the covers
  final double cardSize;
  const HomeSection(this.section, {this.cardSize = 136, super.key});

  @override
  Widget build(BuildContext context) {
    final List<HomePageItem> items = [
      for (final HomePageItem? item in section.items ?? const [])
        if (item != null) item,
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final List<FlowMood> flows = [
      for (final HomePageItem item in items)
        if (item.value case final FlowMood flow) flow,
    ];
    final List<Track> tracks = [
      for (final HomePageItem item in items)
        if (item.value case final Track track) track,
    ];
    if (tracks.length == items.length) return _tracks(context, tracks);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          section.title ?? '',
          onTap: section.hasMore ?? false ? () => _openAll(context) : null,
        ),
        if (flows.length == items.length)
          FlowRow(flows)
        else if (section.layout == HomePageSectionLayout.GRID)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin - 5),
            child: _grid(items),
          )
        else
          SizedBox(
            height: _heightOf(context, items, cardSize),
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: pageMargin - 5),
              itemCount: items.length,
              // Each at its own height: a row may mix several kinds
              itemBuilder: (context, i) => Align(
                alignment: Alignment.topCenter,
                widthFactor: 1,
                child: HomeItem(items[i], size: cardSize),
              ),
            ),
          ),
      ],
    );
  }

  /// Everything there is: a playlist, or a page of its own.
  void _openAll(BuildContext context) {
    final String target = section.pagePath ?? '';
    push(
      context,
      switch (target) {
        _ when target.startsWith('VL') => PlaylistDetails(
            Playlist(id: target.substring(2), title: section.title)),
        _ when target.startsWith('UC') =>
          ArtistDetails(Artist(id: target.split('|').first)),
        _ when target.startsWith('MPRE') => AlbumDetails(Album(id: target)),
        _ => ChannelScreen(Channel(title: section.title, target: target)),
      },
    );
  }

  /// The first ones. The rest is one tap away.
  Widget _tracks(BuildContext context, List<Track> tracks) {
    final QueueSource source =
        QueueSource(text: section.title ?? '', source: 'track');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          section.title ?? '',
          onTap: (section.pagePath ?? '').startsWith('VL')
              ? () => _openAll(context)
              : tracks.length <= 5
                  ? null
                  : () => push(
                        context,
                        TrackListScreen(
                          tracks,
                          title: section.title ?? '',
                          queueSource: source,
                        ),
                      ),
        ),
        for (final Track track in tracks.take(5))
          TrackTile(
            track,
            key: ValueKey(track.id),
            onTap: () => GetIt.I<AudioPlayerHandler>()
                .playFromTrackList(tracks, track.id ?? '', source),
          ),
      ],
    );
  }

  static String? _titleOf(HomePageItem item) => switch (item.value) {
        Mix(:final title) => title,
        Track(:final title) => title,
        Album(:final title) => title,
        Playlist(:final title) => title,
        Artist(:final name) => name,
        Show(:final name) => name,
        _ => null,
      };

  /// Rows only build what is visible, which needs a height known in advance.
  static double _heightOf(
      BuildContext context, List<HomePageItem> items, double size) {
    double height = 0;
    for (final HomePageItem item in items) {
      final (double cover, double text) = switch (item.type) {
        HomePageItemType.FLOW => (96, 40),
        HomePageItemType.CHANNEL => (ChannelTile.height + 10, 0),
        HomePageItemType.ARTIST => (size, 40),
        _ => (size, 62),
      };
      final double total = cover + MediaQuery.textScalerOf(context).scale(text);
      if (total > height) height = total;
    }
    final int lines =
        MediaCard.linesFor(context, items.map(_titleOf), size);
    return height + MediaQuery.textScalerOf(context).scale((lines - 1) * 18);
  }

  Widget _grid(List<HomePageItem> items) => LayoutBuilder(
        builder: (context, constraints) {
          final bool isChannels =
              items.every((i) => i.type == HomePageItemType.CHANNEL);
          final int columns =
              (constraints.maxWidth / (isChannels ? 178 : 150)).floor();
          return Wrap(
            children: [
              for (final HomePageItem item in items)
                SizedBox(
                  width: constraints.maxWidth / (columns < 1 ? 1 : columns),
                  child: Center(child: HomeItem(item, isCell: true)),
                ),
            ],
          );
        },
      );
}

class HomeItem extends StatelessWidget {
  final HomePageItem item;
  final double size;

  /// Takes the width of its cell in a grid
  final bool isCell;
  const HomeItem(this.item, {this.size = 136, this.isCell = false, super.key});

  @override
  Widget build(BuildContext context) => switch (item.value) {
        final Mix mix => MixCard(
            mix,
            size: size,
            onTap: () => GetIt.I<AudioPlayerHandler>().playFromMix(mix),
          ),
        // Among other things: as a cover, like them
        final Track track => MediaCard(
            image: track.image,
            cover: StartingCover(
              track.id,
              child: Cover(track.image, size: size),
            ),
            title: track.title ?? '',
            subtitle: track.artistString,
            size: size,
            onTap: () => GetIt.I<AudioPlayerHandler>()
                .playMix(track),
            onHold: () =>
                MenuSheet().defaultTrackMenu(track, context: context),
          ),
        final Album album => AlbumCard(album, size: size),
        final Artist artist => ArtistCard(artist, size: size),
        final Playlist playlist => PlaylistCard(playlist, size: size),
        final Show show => ShowCard(show, size: size),
        final Channel channel => Padding(
            padding: const EdgeInsets.all(5),
            child: ChannelTile(
              channel,
              width: isCell ? double.infinity : 172,
              onTap: () => push(context, ChannelScreen(channel)),
            ),
          ),
        _ => const SizedBox.shrink(),
      };
}
