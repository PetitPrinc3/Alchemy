import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:share_plus/share_plus.dart';

import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../api/episode_progress.dart';
import '../api/library_finder.dart';
import '../api/made_lists.dart';
import '../api/music_library.dart';
import '../api/music_links.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/playlist_cover.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/text_search.dart';
import 'components.dart';
import 'detail_page.dart';
import 'elements.dart';
import 'item_lists.dart';
import 'made_cover.dart';
import 'menu.dart';
import 'settings/episode_alerts_screen.dart';
import 'theme.dart';
import 'tiles.dart';

AudioPlayerHandler get _player => GetIt.I<AudioPlayerHandler>();

Widget _shareButton(Object item) => IconButton(
      icon: Icon(
        LineIcons.share,
        semanticLabel: 'Share'.i18n,
      ),
      onPressed: () => SharePlus.instance
          .share(ShareParams(text: linkTo(item))),
    );

String _fans(int? count) => (count ?? 0) == 0
    ? ''
    : '${NumberFormat.compact(locale: I18n.locale.languageCode == 'fr' ? 'fr' : 'en').format(count)} '
        '${'Fans'.i18n.toLowerCase()}';

List<String> _facts(List<String?> facts) =>
    facts.whereType<String>().where((f) => f.isNotEmpty).toList();

/// Plays from the first track that can be: without a network, some cannot.
String _firstPlayable(List<Track> tracks) =>
    (tracks.where((t) => musicLibrary.isPlayable(t.id)).firstOrNull ??
            tracks.first)
        .id ??
    '';

Future<MediaItem?> _firstOf(List<Track> tracks) async => tracks
    .where((t) => musicLibrary.isPlayable(t.id))
    .firstOrNull
    ?.toMediaItem();

Future<void> _shuffle(List<Track> tracks, QueueSource source) async {
  final List<Track> shuffled = tracks
      .where((t) => musicLibrary.isPlayable(t.id))
      .toList()
    ..shuffle();
  if (shuffled.isEmpty) return tellNotDownloaded();
  await _player.playFromTrackList(shuffled, shuffled.first.id ?? '', source);
}

/// What takes the place of the list while there is none.
Widget _placeholder({
  required bool isLoading,
  required bool hasFailed,
  required VoidCallback onRetry,
  String? emptyTitle,
  IconData emptyIcon = LineIcons.double_note,
}) =>
    SliverToBoxAdapter(
      child: isLoading
          ? const LoadingRows()
          : hasFailed
              ? StatusView.unavailable(onRetry: onRetry)
              : StatusView(
                  icon: emptyIcon,
                  title: emptyTitle ?? 'Nothing here yet'.i18n,
                ),
    );

// ---- Album ----

class AlbumDetails extends StatefulWidget {
  final Album album;
  const AlbumDetails(this.album, {super.key});

  @override
  State<AlbumDetails> createState() => _AlbumDetailsState();
}

class _AlbumDetailsState extends State<AlbumDetails>
    with PageLoader<Album, AlbumDetails> {
  /// What is already known shows up at once: title, cover...
  Album get _album => page ?? widget.album;

  @override
  Stream<Album> open() => musicLibrary.album(widget.album.id ?? '');

  @override
  Future<MediaItem?> findFirst() => _firstOf(_tracks);

  List<Track> get _tracks => page?.tracks ?? const [];

  void _playFrom(String id) => _player.playFromAlbum(_album, id);

  bool get _isFile => PhoneLibrary.owns(widget.album.id);

  @override
  Widget build(BuildContext context) {
    final Album album = _album;
    final Artist? artist = album.artists?.firstOrNull;
    final bool hasDiscs = _tracks.any((t) => (t.diskNumber ?? 1) > 1);
    final String? date = album.releaseDate;
    return DetailPage(
      image: album.image ?? widget.album.image,
      title: album.title ?? widget.album.title ?? '',
      subtitle: album.artistString,
      onSubtitleTap:
          artist?.id == null ? null : () => openItem(context, artist),
      facts: _facts([
        if (date != null && date.length >= 4) date.substring(0, 4),
        describeTracks(null, page?.tracks),
        if (_tracks.isNotEmpty) formatLength(album.duration),
      ]),
      onMore: () => MenuSheet().defaultAlbumMenu(album, context: context),
      onRefresh: load,
      actions: [
        if (!_isFile) ...[
          LoveButton(
            isLoved: () =>
                musicLibrary.isLoved(LibraryKind.albums, album.id),
            onChanged: (value) => musicLibrary.loveAlbum(album, value),
          ),
          DownloadButton(
            isRequested: () =>
                offlineLibrary.hasAlbum(album.id) ||
                downloadManager.isPreparing(album.id),
            tracks: _tracks,
            name: album.title ?? '',
            onAdd: () => downloadManager.addOfflineAlbum(album, private: true),
            onRemove: () => downloadManager.removeAlbum(album.id!),
          ),
          _shareButton(album),
        ],
      ],
      onShuffle: _tracks.length < 2
          ? null
          : () => _shuffle(
                _tracks,
                QueueSource(
                    id: album.id, source: 'album', text: album.title ?? ''),
              ),
      onPlay:
          _tracks.isEmpty ? null : () => _playFrom(_firstPlayable(_tracks)),
      slivers: [
        if (_tracks.isEmpty)
          _placeholder(
              isLoading: isLoading, hasFailed: hasFailed, onRetry: load)
        else
          SliverList.builder(
            itemCount: _tracks.length,
            itemBuilder: (context, i) {
              final Track track = _tracks[i];
              final Widget tile = TrackTile(
                track,
                key: ValueKey('${track.id}_$i'),
                showOrigin: !_isFile,
                onTap: () => _playFrom(track.id ?? ''),
              );
              final int disc = track.diskNumber ?? 1;
              if (!hasDiscs ||
                  (i > 0 && (_tracks[i - 1].diskNumber ?? 1) == disc)) {
                return tile;
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [SectionTitle('${'Disc'.i18n} $disc'), tile],
              );
            },
          ),
      ],
    );
  }
}

// ---- Artist ----

class ArtistDetails extends StatefulWidget {
  final Artist artist;
  const ArtistDetails(this.artist, {super.key});

  @override
  State<ArtistDetails> createState() => _ArtistDetailsState();
}

class _ArtistDetailsState extends State<ArtistDetails>
    with PageLoader<Artist, ArtistDetails> {
  Artist get _artist => page ?? widget.artist;

  @override
  Stream<Artist> open() => musicLibrary.artist(widget.artist.id ?? '');

  @override
  Future<MediaItem?> findFirst() => _firstOf(page?.topTracks ?? const []);

  bool get _isFile => PhoneLibrary.owns(widget.artist.id);

  Future<void> _playRadio() =>
      _player.start('mix:${_artist.id}', _startRadio);

  Future<void> _startRadio() async {
    final Artist artist = _artist;
    try {
      final List<Track> tracks = network.isOffline || _isFile
          ? await musicLibrary.offlineMixAround(artist)
          : await catalog.artistMix(artist.id ?? '');
      if (tracks.isEmpty) return tellNotDownloaded();
      await _player.playFromTrackList(
        tracks,
        tracks.first.id ?? '',
        QueueSource(
          id: artist.id,
          text: '${'Radio'.i18n} ${artist.name ?? ''}',
          source: 'smartradio',
        ),
      );
    } catch (e) {
      Logger.root.warning('Could not play the mix of an artist: $e');
      toast('Please check your connection and try again later...'.i18n);
    }
  }

  void _openTopTracks() => push(
        context,
        TrackListScreen(
          _artist.topTracks,
          title: _isFile ? 'Tracks'.i18n : 'Top Tracks'.i18n,
          queueSource: QueueSource(
            id: _artist.id,
            text: '${'Top'.i18n} ${_artist.name}',
            source: 'topTracks',
          ),
          load: _isFile
              ? null
              : () => catalog.songsOf(_artist.id ?? ''),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final Artist artist = _artist;
    final List<Track> top = artist.topTracks;
    final Bio? biography = artist.biography;
    final List<Playlist> playlists = artist.playlists ?? const [];
    final List<Artist> related = artist.relatedArtists ?? const [];
    final List<Album> featured = artist.featuredIn ?? const [];
    return DetailPage(
      image: artist.image ?? widget.artist.image,
      isRound: true,
      title: artist.name ?? widget.artist.name ?? '',
      facts: _facts([_fans(artist.fans)]),
      onMore: () => MenuSheet().defaultArtistMenu(artist, context: context),
      onRefresh: load,
      actions: [
        if (!_isFile) ...[
          LoveButton(
            isLoved: () =>
                musicLibrary.isLoved(LibraryKind.artists, artist.id),
            onChanged: (value) => musicLibrary.loveArtist(artist, value),
          ),
          _shareButton(artist),
        ],
      ],
      onShuffle: page == null ? null : _playRadio,
      onPlay: top.isEmpty
          ? null
          : () => _player.playFromTopTracks(top, _firstPlayable(top), artist),
      slivers: [
        if (page == null)
          _placeholder(
              isLoading: isLoading, hasFailed: hasFailed, onRetry: load)
        else
          SliverList.list(
            children: [
              if (top.isNotEmpty) ...[
                SectionTitle(_isFile ? 'Tracks'.i18n : 'Top Tracks'.i18n,
                    onTap: top.length > 3 ? _openTopTracks : null),
                for (final Track track in top.take(4))
                  TrackTile(
                    track,
                    showOrigin: !_isFile,
                    onTap: () =>
                        _player.playFromTopTracks(top, track.id ?? '', artist),
                  ),
              ],
              if (artist.albums.isNotEmpty) ...[
                SectionTitle(
                  _isFile ? 'Albums'.i18n : 'Discography'.i18n,
                  onTap: () =>
                      push(context, DiscographyScreen(artist: artist)),
                ),
                CardList(
                  count: artist.albums.length.clamp(0, 15),
                  titles: artist.albums.take(15).map((item) => item.title),
                  builder: (context, i) => AlbumCard(artist.albums[i]),
                ),
              ],
              if (biography?.summary?.isNotEmpty ?? false) ...[
                SectionTitle(
                  'Biography'.i18n,
                  onTap: () =>
                      push(context, BiographyScreen(biography: biography!)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: pageMargin),
                  child: Text(
                    biography!.summary!,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      height: 1.5,
                      color: AlchemyPalette.of(context).secondaryText,
                    ),
                  ),
                ),
              ],
              if (playlists.isNotEmpty) ...[
                SectionTitle('Playlists'.i18n),
                CardList(
                  count: playlists.length,
                  titles: playlists.map((item) => item.title),
                  builder: (context, i) => PlaylistCard(playlists[i]),
                ),
              ],
              if (featured.isNotEmpty) ...[
                SectionTitle('Featured in'.i18n),
                CardList(
                  count: featured.length,
                  titles: featured.map((item) => item.title),
                  builder: (context, i) => AlbumCard(featured[i]),
                ),
              ],
              if (related.isNotEmpty) ...[
                SectionTitle('Similar Artists'.i18n),
                CardList(
                  count: related.length,
                  titles: related.map((item) => item.name),
                  size: 116,
                  hasSubtitle: false,
                  builder: (context, i) => ArtistCard(related[i], size: 116),
                ),
              ],
            ],
          ),
      ],
    );
  }
}

class BiographyScreen extends StatelessWidget {
  final Bio biography;
  const BiographyScreen({required this.biography, super.key});

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Biography'.i18n,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 12, pageMargin, 20),
            child: Text(
              biography.full ?? biography.summary ?? '',
              style: const TextStyle(fontSize: 16, height: 1.6),
            ),
          ),
          if (biography.source != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: pageMargin),
              child: Text(
                '© ${biography.source}',
                style: TextStyle(
                    color: AlchemyPalette.of(context).secondaryText),
              ),
            ),
        ],
      );
}

class DiscographyScreen extends StatefulWidget {
  final Artist artist;
  const DiscographyScreen({required this.artist, super.key});

  @override
  State<DiscographyScreen> createState() => _DiscographyScreenState();
}

class _DiscographyScreenState extends State<DiscographyScreen> {
  final TextEditingController _filter = TextEditingController();
  late final List<Album> _albums = List.of(widget.artist.albums);
  late final Set<String?> _ids = _albums.map((a) => a.id).toSet();
  AlbumType? _type;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    List<Album> albums = const [];
    try {
      if (!PhoneLibrary.owns(widget.artist.id) && await isConnected()) {
        albums = await catalog.discography(widget.artist.id ?? '');
      }
    } catch (e) {
      Logger.root.warning('Discography not loaded: $e');
    }
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _albums.addAll(albums.where((a) => _ids.add(a.id)));
    });
  }

  @override
  Widget build(BuildContext context) {
    final String filter = normalizeText(_filter.text);
    final List<Album> shown = _albums
        .where((a) => _type == null || a.type == _type)
        .where((a) =>
            filter.isEmpty || matchScore(filter, normalizeText(a.title ?? '')) > 0)
        .toList()
      ..sort((a, b) => (b.releaseDate ?? '').compareTo(a.releaseDate ?? ''));
    return Scaffold(
      appBar: FreezerAppBar(widget.artist.name ?? 'Discography'.i18n),
      body: Column(
        children: [
          const SizedBox(height: 6),
          SearchField(
            controller: _filter,
            hint: 'Search in the discography'.i18n,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          ChipRow<AlbumType?>(
            selected: _type,
            onSelected: (type) => setState(() => _type = type),
            labels: {
              null: 'All'.i18n,
              AlbumType.ALBUM: 'Albums'.i18n,
              AlbumType.EP: 'EPs'.i18n,
              AlbumType.SINGLE: 'Singles'.i18n,
            },
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown.isEmpty && !_isLoading
                ? StatusView(
                    icon: LineIcons.album,
                    title: 'Nothing found'.i18n,
                  )
                : ListView.builder(
                    itemCount: shown.length + 1,
                    itemBuilder: (context, i) {
                      if (i < shown.length) {
                        final Album album = shown[i];
                        return MediaRow(
                          image: album.image,
                          title: album.title ?? '',
                          subtitle: album.releaseDate,
                          onTap: () => openItem(context, album),
                          onHold: () => MenuSheet()
                              .defaultAlbumMenu(album, context: context),
                        );
                      }
                      return Column(children: [
                        if (_isLoading) const LoadingRows(count: 3),
                        const MiniBarSpace(),
                      ]);
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ---- Playlist ----

class PlaylistDetails extends StatefulWidget {
  final Playlist playlist;
  const PlaylistDetails(this.playlist, {super.key});

  @override
  State<PlaylistDetails> createState() => _PlaylistDetailsState();
}

class _PlaylistDetailsState extends State<PlaylistDetails>
    with PageLoader<Playlist, PlaylistDetails> {
  final TextEditingController _filter = TextEditingController();
  bool _isSearching = false;
  bool _onlyDownloaded = false;

  Playlist get _playlist => page ?? widget.playlist;
  bool get _isMine => UserLibrary.owns(widget.playlist.id);
  bool get _isLoved => widget.playlist.id == UserLibrary.favoritesId;
  bool get _isMade => MadeLists.owns(widget.playlist.id);

  /// This one changes: what is in it today becomes a playlist of the user.
  Future<void> _keep() async {
    await musicLibrary.createPlaylist(
      '${_playlist.title}, ${MaterialLocalizations.of(context).formatShortDate(DateTime.now())}',
      tracks: [for (final Track track in _tracks) waiting.now(track)],
    );
    toast('Playlist created'.i18n);
  }

  @override
  Stream<Playlist> open() {
    // Lists made here, like the top tracks, only exist in memory
    final String id = widget.playlist.id ?? '';
    return id.length < 3 && (widget.playlist.tracks?.isNotEmpty ?? false)
        ? Stream.value(widget.playlist)
        : musicLibrary.playlist(id);
  }

  @override
  void onPage(Playlist page) {
    // Follows what was changed elsewhere, if it is on the device
    if (network.isOnline && offlineLibrary.hasPlaylist(page.id)) {
      unawaited(downloadManager.updateOfflinePlaylist(page));
    }
  }

  /// The tracks give their covers to a playlist of the user, as they are found.
  ImageDetails? get _image {
    final ImageDetails? image = _playlist.image ?? widget.playlist.image;
    return _isMine || image?.full == null
        ? coverOf(_playlist.tracks ?? const [], now: waiting.now) ??
            image
        : image;
  }

  String? _shownImage;

  static String? _keyOf(ImageDetails? image) =>
      (image?.parts ?? [?image]).map((part) => part.full).join(' ');

  void _onFound() {
    if (_keyOf(_image) != _shownImage) setState(() {});
  }

  int _merged = userLibrary.merged;

  /// Two tracks were the same one, or another device changed the playlist.
  void _onMerged() {
    if (_merged == userLibrary.merged) return;
    _merged = userLibrary.merged;
    if (_isMine) load();
  }

  @override
  void initState() {
    super.initState();
    waiting.addListener(_onFound);
    userLibrary.addListener(_onMerged);
  }

  @override
  void dispose() {
    waiting.removeListener(_onFound);
    userLibrary.removeListener(_onMerged);
    _filter.dispose();
    super.dispose();
  }

  List<Track> get _tracks => page?.tracks ?? const [];

  @override
  Future<MediaItem?> findFirst() => _firstOf(_shown);

  List<Track> get _shown {
    final String filter = normalizeText(_filter.text);
    if (filter.isEmpty && !_onlyDownloaded) return _tracks;
    return _tracks
        .where((t) => !_onlyDownloaded || musicLibrary.isOnDevice(t.id))
        .where((t) =>
            filter.isEmpty ||
            matchScore(filter, normalizeText(t.title ?? ''),
                    normalizeText(t.artistString ?? '')) >
                0)
        .toList();
  }

  void _play(List<Track> tracks, String id) => _player.playFromPlaylist(
        Playlist(id: _playlist.id, title: _playlist.title, tracks: tracks),
        id,
      );

  void _removed(Track track) => setState(() {
        page!
          ..tracks = _tracks.where((t) => t.id != track.id).toList()
          ..trackCount = (page!.trackCount ?? _tracks.length) - 1;
      });

  @override
  Widget build(BuildContext context) {
    final Playlist playlist = _playlist;
    final List<Track> shown = _shown;
    final ImageDetails? image = _image;
    _shownImage = _keyOf(image);
    return DetailPage(
      image: image,
      cover: _isMade
          ? (size) => MadeCover(widget.playlist.id!, size: size)
          : null,
      isLoved: _isLoved,
      title: _isLoved
          ? 'Favorites'.i18n
          : playlist.title ?? widget.playlist.title ?? '',
      subtitle: _isMine || (playlist.user?.name?.isEmpty ?? true)
              ? null
              : 'By %s'.i18nOr('%s').replaceFirst('%s', playlist.user!.name!),
      facts: _facts([
        describeTracks(playlist.trackCount, page?.tracks),
        formatLength(playlist.duration),
        if (!_isMine) _fans(playlist.fans),
      ]),
      description: playlist.description,
      onMore: () => MenuSheet().defaultPlaylistMenu(
        playlist,
        context: context,
        onUpdate: load,
        onRemove: () => Navigator.of(context).maybePop(),
      ),
      onRefresh: load,
      actions: [
        if (_isMade && _tracks.isNotEmpty)
          IconButton(
            icon: Icon(
              LineIcons.bookmark,
              semanticLabel: 'Keep this playlist'.i18n,
            ),
            onPressed: _keep,
          ),
        if (!_isMine && !_isMade)
          LoveButton(
            isLoved: () =>
                musicLibrary.isLoved(LibraryKind.playlists, playlist.id),
            onChanged: (value) => musicLibrary.lovePlaylist(playlist, value),
          ),
        if (_tracks.any((t) => !PhoneLibrary.owns(t.id)))
          DownloadButton(
            isRequested: () =>
                offlineLibrary.hasPlaylist(playlist.id) ||
                downloadManager.isPreparing(playlist.id),
            tracks: _tracks,
            total: playlist.trackCount,
            name: playlist.title ?? '',
            onAdd: () =>
                downloadManager.addOfflinePlaylist(playlist, private: true),
            onRemove: () => downloadManager.removePlaylist(playlist.id!),
          ),
        if (_tracks.length > 10)
          IconButton(
            isSelected: _isSearching,
            icon: Icon(
              LineIcons.search,
              semanticLabel: 'Search'.i18n,
            ),
            onPressed: () => setState(() {
              _isSearching = !_isSearching;
              if (!_isSearching) _filter.clear();
            }),
          ),
      ],
      onShuffle: _tracks.length < 2
          ? null
          : () => _shuffle(
                shown,
                QueueSource(
                    id: playlist.id,
                    source: 'shuffle',
                    text: playlist.title ?? ''),
              ),
      onPlay: shown.isEmpty ? null : () => _play(shown, _firstPlayable(shown)),
      slivers: [
        if (_isSearching)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 10),
              child: SearchField(
                controller: _filter,
                hint: 'Search in the playlist'.i18n,
                onChanged: (_) => setState(() {}),
              ),
            ),
          ),
        if (network.isOffline &&
            _tracks.any((t) => !PhoneLibrary.owns(t.id)))
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ChipRow<bool>(
                selected: _onlyDownloaded,
                onSelected: (value) => setState(() => _onlyDownloaded = value),
                labels: {false: 'All'.i18n, true: 'Downloaded'.i18n},
              ),
            ),
          ),
        if (shown.isEmpty)
          _placeholder(
            isLoading: isLoading && _tracks.isEmpty,
            hasFailed: hasFailed,
            onRetry: load,
            emptyTitle:
                _tracks.isEmpty ? 'No tracks yet'.i18n : 'Nothing found'.i18n,
          )
        else
          SliverList.builder(
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final Track track = shown[i];
              return TrackTile(
                track,
                key: ValueKey('${track.id}_$i'),
                onTap: () => _play(shown, track.id ?? ''),
                onHold: () {
                  final MenuSheet menu = MenuSheet();
                  menu.defaultTrackMenu(
                    track,
                    context: context,
                    options: [
                      if (_isMine && !_isLoved)
                        menu.removeFromPlaylist(track, playlist, context,
                            () => _removed(track)),
                    ],
                    onRemove: _isLoved ? () => _removed(track) : null,
                  );
                },
              );
            },
          ),
        // The end of a long playlist arrives a bit later
        if (isLoading &&
            _tracks.isNotEmpty &&
            _tracks.length < (playlist.trackCount ?? 0))
          const SliverToBoxAdapter(child: LoadingRows(count: 3)),
      ],
    );
  }
}

// ---- Podcast ----

class ShowScreen extends StatefulWidget {
  final Show show;
  const ShowScreen(this.show, {super.key});

  @override
  State<ShowScreen> createState() => _ShowScreenState();
}

class _ShowScreenState extends State<ShowScreen>
    with PageLoader<Show, ShowScreen> {
  Show get _show => page ?? widget.show;
  List<ShowEpisode> get _episodes => page?.episodes ?? const [];

  @override
  Stream<Show> open() => musicLibrary.show(widget.show.id ?? '',
      known: widget.show.feed == null ? null : widget.show);

  @override
  Future<MediaItem?> findFirst() async {
    final List<ShowEpisode> episodes = _episodes;
    if (episodes.isEmpty) return null;
    return episodes[await _player.episodeToPlay(episodes)].toMediaItem(_show);
  }

  @override
  void onPage(Show page) {
    // Left unfinished before the home screen could show it
    for (final ShowEpisode episode in page.episodes ?? const []) {
      episodeProgress.describe(episode, page);
    }
  }

  @override
  void initState() {
    super.initState();
    episodeProgress.addListener(_onProgress);
  }

  @override
  void dispose() {
    episodeProgress.removeListener(_onProgress);
    super.dispose();
  }

  void _onProgress() {
    if (mounted) setState(() {});
  }

  /// Goes on with the episode left unfinished, if there is one.
  void _play([int? index]) =>
      _player.playShowEpisode(_show, _episodes, index: index);

  @override
  Widget build(BuildContext context) {
    final Show show = _show;
    return DetailPage(
      image: show.image ?? widget.show.image,
      title: show.name ?? widget.show.name ?? '',
      subtitle: show.authors,
      facts: _facts([
        if (_episodes.isNotEmpty) '${_episodes.length} ${'Episodes'.i18n.toLowerCase()}',
        _fans(show.fans),
      ]),
      description: show.description ?? widget.show.description,
      onMore: () => MenuSheet().showMenu(show, context: context),
      onRefresh: load,
      actions: [
        LoveButton(
          isLoved: () =>
              musicLibrary.isLoved(LibraryKind.shows, show.id),
          onChanged: (value) => musicLibrary.loveShow(show, value),
        ),
        EpisodeBell(show),
        _shareButton(show),
      ],
      playLabel: episodeProgress.lastUnfinished(_episodes
                  .map((e) => e.id)
                  .where(musicLibrary.isPlayable)) ==
              null
          ? null
          : 'Resume'.i18nOr('Play'),
      onPlay: _episodes.isEmpty ? null : _play,
      slivers: [
        if (_episodes.isEmpty)
          _placeholder(
            isLoading: isLoading,
            hasFailed: hasFailed,
            onRetry: load,
            emptyIcon: LineIcons.podcast,
          )
        else
          SliverList.builder(
            itemCount: _episodes.length,
            itemBuilder: (context, i) => ShowEpisodeTile(
              _episodes[i],
              key: ValueKey(_episodes[i].id),
              show: show,
              onTap: () => _play(i),
            ),
          ),
      ],
    );
  }
}
