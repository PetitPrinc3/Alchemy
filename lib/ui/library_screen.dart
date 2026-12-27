import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../api/definitions.dart';
import '../api/library_finder.dart';
import '../api/listening.dart';
import '../api/made_lists.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/playlist_cover.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../main.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'details_screens.dart';
import 'downloaded_screen.dart';
import 'elements.dart';
import 'library.dart';
import 'made_cover.dart';
import 'menu.dart';
import 'phone_screen.dart';
import 'recap_screen.dart';
import 'theme.dart';
import 'tiles.dart';
import 'versions_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

enum _Kind { playlists, albums, artists, shows }

class _LibraryScreenState extends State<LibraryScreen> {
  static const int _tabIndex = 2;

  _Kind _kind = _Kind.playlists;
  bool _isSearching = false;
  List<Track> _topTracks = musicLibrary.topTracks();
  DateTime _lastLoad = DateTime.now();

  /// Changes to read the current list again
  int _version = 0;
  Timer? _later;

  @override
  void initState() {
    super.initState();
    selectedTab.addListener(_onTabSelected);
    network.addListener(_refreshLater);
    musicLibrary.addListener(_refreshLater);
  }

  @override
  void dispose() {
    selectedTab.removeListener(_onTabSelected);
    network.removeListener(_refreshLater);
    musicLibrary.removeListener(_refreshLater);
    _later?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    _lastLoad = DateTime.now();
    if (!mounted) return;
    setState(() {
      _version++;
      _topTracks = musicLibrary.topTracks();
    });
  }

  /// Something was loved or created elsewhere: catch up, without rush.
  void _refreshLater() {
    _later?.cancel();
    if (selectedTab.value != _tabIndex) {
      // Out of sight: wait until it is opened
      _lastLoad = DateTime.fromMillisecondsSinceEpoch(0);
      return;
    }
    _later = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _refresh();
    });
  }

  /// The tab stays alive when hidden: catch up with what changed meanwhile,
  /// under the content already on screen.
  void _onTabSelected() {
    if (selectedTab.value == _tabIndex &&
        DateTime.now().difference(_lastLoad) > const Duration(seconds: 30)) {
      _refresh();
    }
  }

  Future<void> _shuffleLoved() async {
    try {
      final Playlist loved = await musicLibrary
          .lovedTracks()
          .firstWhere((list) => list.tracks?.isNotEmpty ?? false);
      final List<Track> tracks = loved.tracks!
          .where((t) => musicLibrary.isPlayable(t.id))
          .toList()
        ..shuffle();
      if (tracks.isEmpty) return tellNotDownloaded();
      await GetIt.I<AudioPlayerHandler>().playFromTrackList(
        tracks,
        tracks.first.id ?? '',
        QueueSource(
            id: loved.id, source: 'shuffle', text: 'Library shuffle'.i18n),
      );
    } catch (_) {
      tellNotDownloaded();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Refreshable(
            _refresh,
            child: CustomScrollView(
              slivers: [
                SliverList.list(
                  children: [
                    TabTitle(
                      'Library'.i18n,
                      actions: [
                        IconButton(
                          isSelected: _isSearching,
                          icon: Icon(
                            _isSearching ? LineIcons.cross : LineIcons.search,
                            semanticLabel: 'Search'.i18n,
                          ),
                          onPressed: () =>
                              setState(() => _isSearching = !_isSearching),
                        ),
                        IconButton(
                          icon: Icon(
                            LineIcons.plus,
                            semanticLabel: 'Create new playlist'.i18n,
                          ),
                          onPressed: () => MenuSheet().createPlaylist(context),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          pageMargin, 4, pageMargin, 22),
                      child: ListenableBuilder(
                        listenable: musicLibrary,
                        builder: (context, _) => HeroCard(
                          color: AlchemyColors.gold,
                          onColor: AlchemyColors.onGold,
                          signColor: const Color(0xFFFFDB8C),
                          sign: LineIcons.heart_fill,
                          title: 'Favorites'.i18n,
                          subtitle: describeTracks(
                              userLibrary.count(LibraryKind.tracks), null),
                          onTap: () => push(
                            context,
                            PlaylistDetails(userLibrary.favorites),
                          ),
                          onShuffle: _shuffleLoved,
                        ),
                      ),
                    ),
                    ChipRow<_Kind>(
                      selected: _kind,
                      onSelected: (kind) => setState(() => _kind = kind),
                      labels: {
                        _Kind.playlists: 'Playlists'.i18n,
                        _Kind.albums: 'Albums'.i18n,
                        _Kind.artists: 'Artists'.i18n,
                        _Kind.shows: 'Podcasts'.i18n,
                      },
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
                _list(),
                const SliverToBoxAdapter(child: MiniBarSpace()),
              ],
            ),
          ),
        ),
      );

  Widget _list() {
    final Key key = ValueKey((_kind, _version));
    final LibraryPart part = LibraryPart(
      hasTools: _isSearching,
      first: _kind == _Kind.playlists ? _specials() : const [],
    );
    return switch (_kind) {
      _Kind.playlists => LibraryPlaylists(key: key, part: part),
      _Kind.albums => LibraryAlbums(key: key, part: part),
      _Kind.artists => LibraryArtists(key: key, part: part),
      _Kind.shows => LibraryShows(key: key, part: part),
    };
  }

  /// Lists that Alchemy makes itself
  List<Widget> _specials() => [
        ListenableBuilder(
          listenable: offlineLibrary,
          builder: (context, _) => offlineLibrary.trackCount == 0
              ? const SizedBox.shrink()
              : MediaRow(
                  image: null,
                  size: 56,
                  height: 72,
                  cover: SignCover(
                    icon: LineIcons.download,
                    color: Theme.of(context).primaryColor,
                    iconColor: Theme.of(context).colorScheme.onPrimary,
                  ),
                  title: 'Downloads'.i18n,
                  subtitle: describeTracks(offlineLibrary.trackCount, null),
                  onTap: () => push(context, const DownloadedScreen()),
                ),
        ),
        ListenableBuilder(
          listenable: phoneLibrary,
          builder: (context, _) => MediaRow(
            image: null,
            size: 56,
            height: 72,
            cover: const SignCover(
              icon: LineIcons.phone,
              color: PhoneColors.mint,
              iconColor: PhoneColors.onMint,
            ),
            title: 'On this phone'.i18n,
            subtitle: phoneLibrary.isEmpty
                ? 'Play your own files'.i18n
                : describeTracks(phoneLibrary.trackCount, null),
            onTap: () => push(context, const PhoneScreen()),
          ),
        ),
        ListenableBuilder(
          listenable: waiting,
          builder: (context, _) {
            final int missing = userLibrary.missingIds.length;
            return missing == 0
                ? const SizedBox.shrink()
                : MediaRow(
                    image: null,
                    size: 56,
                    height: 72,
                    cover: SignCover(
                      icon: LineIcons.search,
                      color: AlchemyPalette.of(context).raised,
                      iconColor: AlchemyPalette.of(context).text,
                    ),
                    title: 'Tracks not found'.i18n,
                    subtitle: describeTracks(missing, null),
                    onTap: () => push(context, const MissingTracksScreen()),
                  );
          },
        ),
        if (listening.years.isNotEmpty)
          MediaRow(
            image: null,
            size: 56,
            height: 72,
            cover: MadeCover(MadeLists.topOf(listening.years.first), size: 56),
            title: 'My year in music'.i18n,
            subtitle: 'Hours, artists, tracks'.i18n,
            onTap: () => push(context, const RecapScreen()),
          )
        else if (_topTracks.isNotEmpty)
          MediaRow(
            image: null,
            size: 56,
            height: 72,
            cover: const SignCover(
              icon: LineIcons.audio_setting,
              color: Color(0xFFB9A5F5),
              iconColor: Color(0xFF241552),
            ),
            title: 'Your Top Tracks'.i18n,
            subtitle: describeTracks(_topTracks.length, null),
            onTap: () => push(
              context,
              PlaylistDetails(Playlist(
                id: '1',
                title: 'Your Top Tracks'.i18n,
                image: coverOf(_topTracks),
                tracks: _topTracks,
              )),
            ),
          ),
      ];
}
