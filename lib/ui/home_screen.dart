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
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../main.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/network.dart';
import 'blind_test.dart';
import 'cached_image.dart';
import 'components.dart';
import 'details_screens.dart';
import 'downloaded_screen.dart';
import 'elements.dart';
import 'flow_row.dart';
import 'library.dart';
import 'menu.dart';
import 'notification_screen.dart';
import 'phone_screen.dart';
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
  List<DeezerNotification> _notifications = const [];

  @override
  void initState() {
    super.initState();
    _load();
    network.addListener(_onNetwork);
  }

  @override
  void dispose() {
    network.removeListener(_onNetwork);
    super.dispose();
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
      await Future.wait([_refresh(), _loadNotifications(), _loadPlaylists()]);
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _refresh() async {
    for (int attempt = 0; attempt < 3 && mounted; attempt++) {
      // The network can still be waking up when the app opens
      if (attempt > 0) await Future<void>.delayed(Duration(seconds: attempt));
      try {
        final HomePage page = await deezerAPI.homePage();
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

  Future<void> _loadNotifications() async {
    try {
      final List<DeezerNotification> items = await deezerAPI.getNotifications();
      if (mounted) setState(() => _notifications = items);
    } catch (e) {
      Logger.root.info('Notifications not loaded: $e');
    }
  }

  /// First run: the shortcuts are made of the playlists of the user, and the
  /// library has not been opened yet.
  Future<void> _loadPlaylists() async {
    if (cache.favoritePlaylists.isNotEmpty) return;
    try {
      await for (final List<Playlist> items in musicLibrary.playlists()) {
        cache.favoritePlaylists = items;
        if (mounted) setState(() {});
      }
      await cache.save();
    } catch (e) {
      Logger.root.info('Playlists not loaded: $e');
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
                // What Deezer suggests cannot be played: this can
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
            Expanded(
              child: FittedText(
                cache.userName.isEmpty
                    ? _greeting
                    : '$_greeting,\n${cache.userName}',
                size: 25,
              ),
            ),
            const SizedBox(width: 6),
            if (!network.isOffline)
              IconButton(
                tooltip: 'Notifications'.i18n,
                onPressed: () async {
                  await push(context, NotificationScreen(_notifications));
                  await _loadNotifications();
                },
                icon: Badge(
                  isLabelVisible: _notifications.any((n) => n.read == false),
                  backgroundColor: AlchemyColors.gold,
                  smallSize: 9,
                  child: const Icon(LineIcons.bell),
                ),
              ),
            const SizedBox(width: 2),
            Semantics(
              button: true,
              label: 'Profile'.i18n,
              child: GestureDetector(
                onTap: () => selectedTab.value = 3,
                child: Cover(
                  ImageDetails.fromJson(cache.userPicture),
                  size: 44,
                  isRound: true,
                ),
              ),
            ),
          ],
        ),
      );
}

List<Widget> _sections(HomePage? page) => [
      if (page?.flowSection != null) HomeSection(page!.flowSection!),
      if (page?.mainSection != null)
        HomeSection(page!.mainSection!, cardSize: 210),
      for (final HomePageSection section in page?.sections ?? const [])
        HomeSection(section),
    ];

/// Page of a genre, a mood...
class ChannelScreen extends StatefulWidget {
  final DeezerChannel channel;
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
        page = await deezerAPI.getChannel(widget.channel.target ?? '');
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
        listenable:
            Listenable.merge([offlineLibrary, phoneLibrary, network]),
        builder: (context, _) => _build(context),
      );

  /// Albums, playlists and artists, the most useful first.
  List<Object> _items() {
    final bool isOffline = network.isOffline;
    if (network.reason == OfflineReason.noAccount) {
      return phoneLibrary.playlists.take(4).toList();
    }
    final List<Playlist> playlists = cache.favoritePlaylists
        .where((p) => p.id != null && p.id != cache.favoritesPlaylistId)
        .where((p) =>
            !isOffline ||
            PhoneLibrary.owns(p.id) ||
            offlineLibrary.hasPlaylist(p.id))
        .toList();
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
    final bool hasAccount = network.reason != OfflineReason.noAccount;
    if (hasAccount && cache.favoritesPlaylistId.isEmpty) {
      return const SizedBox.shrink();
    }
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
          PlaylistDetails(hasAccount
              ? Playlist(id: cache.favoritesPlaylistId)
              : phoneLibrary.favorites),
        ),
      ),
      if (network.isOffline && hasAccount)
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
      if (!hasAccount || (network.isOffline && !phoneLibrary.isEmpty))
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
          cover: CachedImage(
            url: switch (item) {
                  Playlist(:final image) => image,
                  Album(:final image) => image,
                  Artist(:final image) => image,
                  _ => null,
                }
                    ?.thumb ??
                '',
            width: 56,
            height: 56,
          ),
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
        await offlineLibrary.playlists(except: cache.favoritesPlaylistId);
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
      if (network.reason == OfflineReason.noAccount) {
        return StatusView(
          icon: LineIcons.phone,
          title: 'Your own music'.i18n,
          message:
              'Alchemy can play the music files of this phone. The files never leave it.'
                  .i18n,
          action: 'On this phone'.i18n,
          onAction: () => push(context, const PhoneScreen()),
        );
      }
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
        if (_playlists.isNotEmpty) ...[
          SectionTitle(
            'Your Playlists'.i18n,
            onTap: () => push(context, const LibraryPlaylists()),
          ),
          CardList(
            count: _playlists.length,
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
            builder: (context, i) => AlbumCard(files[i]),
          ),
        ],
        if (_albums.isNotEmpty) ...[
          SectionTitle('Albums'.i18n),
          CardList(
            count: _albums.length,
            builder: (context, i) => AlbumCard(_albums[i]),
          ),
        ],
        if (_artists.isNotEmpty) ...[
          SectionTitle('Artists'.i18n),
          CardList(
            count: _artists.length,
            size: 112,
            hasSubtitle: false,
            builder: (context, i) => ArtistCard(_artists[i], size: 112),
          ),
        ],
        if (_shows.isNotEmpty) ...[
          SectionTitle('Podcasts'.i18n),
          CardList(
            count: _shows.length,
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
            .playFromSmartTrackList(SmartTrackList(id: 'flow')),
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

/// A row, or a grid, of anything Deezer puts forward.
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
    final List<DeezerFlow> flows = [
      for (final HomePageItem item in items)
        if (item.value case final DeezerFlow flow) flow,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          section.title ?? '',
          onTap: section.hasMore ?? false
              ? () => push(
                    context,
                    ChannelScreen(DeezerChannel(
                      title: section.title,
                      target: section.pagePath,
                    )),
                  )
              : null,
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

  /// Rows only build what is visible, which needs a height known in advance.
  static double _heightOf(
      BuildContext context, List<HomePageItem> items, double size) {
    double height = 0;
    for (final HomePageItem item in items) {
      final (double cover, double text) = switch (item.type) {
        HomePageItemType.FLOW => (96, 40),
        HomePageItemType.CHANNEL || HomePageItemType.GAME => (
            ChannelTile.height + 10,
            0
          ),
        HomePageItemType.ARTIST => (size, 40),
        _ => (size, 62),
      };
      final double total = cover + MediaQuery.textScalerOf(context).scale(text);
      if (total > height) height = total;
    }
    return height;
  }

  Widget _grid(List<HomePageItem> items) => LayoutBuilder(
        builder: (context, constraints) {
          final bool isChannels = items.every((i) =>
              i.type == HomePageItemType.CHANNEL ||
              i.type == HomePageItemType.GAME);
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
        final DeezerFlow flow => FlowTrackListTile(
            flow,
            onTap: () => GetIt.I<AudioPlayerHandler>().playFromSmartTrackList(
                SmartTrackList(
                    id: 'flow', title: flow.title, flowType: flow.id)),
          ),
        final SmartTrackList list => SmartTrackListTile(
            list,
            size: size,
            onTap: () =>
                GetIt.I<AudioPlayerHandler>().playFromSmartTrackList(list),
          ),
        final Album album => AlbumCard(album, size: size),
        final Artist artist => ArtistCard(artist, size: size),
        final Playlist playlist => PlaylistCard(playlist, size: size),
        final Show show => ShowCard(show, size: size),
        final DeezerChannel channel => Padding(
            padding: const EdgeInsets.all(5),
            child: ChannelTile(
            channel,
            width: isCell ? double.infinity : 172,
            onTap: () => push(
              context,
              item.type == HomePageItemType.GAME
                  ? const GamePageScreen()
                  : ChannelScreen(channel),
            ),
          )),
        _ => const SizedBox.shrink(),
      };
}

class GamePageScreen extends StatefulWidget {
  const GamePageScreen({super.key});

  @override
  State<GamePageScreen> createState() => _GamePageScreenState();
}

class _GamePageScreenState extends State<GamePageScreen> {
  List<Playlist>? _mine;
  List<Playlist>? _quizzes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Future<List<Playlist>> read(Future<List<Playlist>> Function() get) async {
      try {
        return await isConnected() ? await get() : const [];
      } catch (e) {
        Logger.root.warning('Quizzes not loaded: $e');
        return const [];
      }
    }

    final (List<Playlist> mine, List<Playlist> quizzes) = await (
      read(deezerAPI.getUserGames),
      read(deezerAPI.getMusicQuizzes),
    ).wait;
    if (!mounted) return;
    setState(() {
      _mine = mine;
      _quizzes = [...quizzes]..shuffle();
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool isEmpty = (_mine?.isEmpty ?? false) &&
        (_quizzes?.isEmpty ?? false);
    return AlchemyPage(
      title: 'Music Quizzes'.i18n,
      onRefresh: _load,
      children: [
        if (_mine == null) const LoadingRows(),
        if (isEmpty) StatusView.unavailable(onRetry: _load),
        ..._row('Quizzes for you'.i18n, _mine),
        ..._row('Deezer quizzes'.i18n, _quizzes),
      ],
    );
  }

  List<Widget> _row(String title, List<Playlist>? games) => [
        if (games?.isNotEmpty ?? false) ...[
          SectionTitle(title),
          CardList(
            count: games!.length > 10 ? 10 : games.length,
            size: 190,
            builder: (context, i) => PlaylistCard(
              games[i],
              size: 190,
              onTap: () => Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(
                  builder: (context) => BlindTestChoiceScreen(games[i]),
                ),
              ),
            ),
          ),
        ],
      ];
}
