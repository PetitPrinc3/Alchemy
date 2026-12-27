import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:get_it/get_it.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../api/cache.dart';
import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/library_finder.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/user_library.dart';
import '../api/waiting.dart';
import '../service/audio_service.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/cover_url.dart';
import '../utils/text_search.dart';
import 'cached_image.dart';
import 'phone_screen.dart';

/// What the car shows. Works without a network, and without the app being open.
class AndroidAuto {
  // Prefix for "playable" MediaItem
  static const String prefix = '_aa_';

  AudioPlayerHandler get _player => GetIt.I<AudioPlayerHandler>();

  String _package = 'definitely.not.refreezer';

  /// Get media items for parent id
  Future<List<MediaItem>> getScreen(String parentId) async {
    // The car may be the one starting the app
    await localLibraryReady;
    _package = (await PackageInfo.fromPlatform()).packageName;

    if (parentId.startsWith('${prefix}artist')) {
      return _artist(parentId.substring('${prefix}artist'.length));
    }
    return switch (parentId) {
      // Four tabs at most, the others would be hidden
      AudioService.browsableRootId => [
          _tab('home', 'Home'.i18n, 'ic_home'),
          _tab('library', 'Library'.i18n, 'ic_library'),
          _tab('downloads', 'Downloads'.i18n, 'ic_offline'),
          _tab('recent', 'Recents'.i18n, 'ic_history'),
        ],
      'home' => _home(),
      'library' => [
          _folder('playlists', 'Playlists'.i18n, 'ic_playlist'),
          _folder('albums', 'Albums'.i18n, 'ic_album'),
          _folder('artists', 'Artists'.i18n, 'ic_artist'),
          _folder('shows', 'Podcasts'.i18n, 'ic_podcast'),
          if (!phoneLibrary.isEmpty)
            _folder('phone', 'On this phone'.i18n, 'ic_phone'),
        ],
      'phone' => _phone(),
      'playlists' => (await _latest(musicLibrary.playlists()))
          .where(_isUsefulPlaylist)
          .map(_playlist)
          .toList(),
      'albums' => (await _latest(musicLibrary.albums())).map(_album).toList(),
      'artists' =>
        (await _latest(musicLibrary.artists())).map(_artistFolder).toList(),
      'shows' => (await _latest(musicLibrary.shows())).map(_show).toList(),
      'downloads' => _downloads(),
      'recent' => _recent(),
      _ => const [],
    };
  }

  /// Without a network, a playlist with nothing on the device is a dead end.
  bool _isUsefulPlaylist(Playlist list) =>
      network.isOnline ||
      offlineLibrary.hasPlaylist(list.id) ||
      (list.tracks?.any((t) => musicLibrary.isOnDevice(t.id)) ?? false);

  /// Last version of a page. What is known if it takes too long: a driver does
  /// not wait.
  Future<List<T>> _latest<T>(Stream<List<T>> pages) async {
    List<T> last = const [];
    try {
      await for (final List<T> page
          in pages.timeout(const Duration(seconds: 6))) {
        last = page;
      }
    } catch (_) {
      // Offline, and never seen: an empty folder
    }
    return last;
  }

  // ---- Screens ----

  Future<List<MediaItem>> _home() async {
    final int loved = userLibrary.count(LibraryKind.tracks);
    final List<MediaItem> out = [
      _item(
        'flow',
        network.isOffline ? 'Offline Flow'.i18n : 'Flow'.i18n,
        subtitle: 'An endless mix, just for you'.i18n,
        icon: 'ic_flow_auto',
        group: 'Your music'.i18n,
      ),
      _item(
        'tracks',
        'Favorites'.i18n,
        subtitle: '$loved ${'Songs'.i18n}',
        icon: 'ic_loved_auto',
        group: 'Your music'.i18n,
      ),
    ];
    HomePage? page;
    try {
      page = network.isOnline
          ? await catalog.homePage().timeout(const Duration(seconds: 6))
          : await HomePage().load();
    } catch (_) {
      // The rest is enough
    }
    if (network.isOffline) {
      return [
        ...out,
        ...await _downloads(withShuffle: false),
        for (final Album album in phoneLibrary.recentAlbums())
          _album(album, group: 'On this phone'.i18n),
      ];
    }
    for (final HomePageSection section in [
      if (page?.mainSection != null) page!.mainSection!,
      ...?page?.sections,
    ].take(6)) {
      for (final HomePageItem? item in (section.items ?? const []).take(8)) {
        final MediaItem? media = _homeItem(item, section.title);
        if (media != null) out.add(media);
      }
    }
    return out;
  }

  MediaItem? _homeItem(HomePageItem? item, String? group) =>
      switch (item?.type) {
        HomePageItemType.PLAYLIST => _playlist(item!.value, group: group),
        HomePageItemType.ALBUM => _album(item!.value, group: group),
        HomePageItemType.ARTIST => _artistFolder(item!.value, group: group),
        HomePageItemType.SHOW => _show(item!.value, group: group),
        HomePageItemType.TRACK => _track(item!.value, group: group),
        HomePageItemType.MIX => _mix(item!.value as Mix, group),
        _ => null,
      };

  Future<List<MediaItem>> _downloads({bool withShuffle = true}) async => [
        if (withShuffle && !offlineLibrary.isEmpty)
          _item(
            'offline',
            'Shuffle my downloads'.i18n,
            subtitle: '${offlineLibrary.trackCount} ${'Songs'.i18n}',
            icon: 'ic_offline_auto',
            group: 'Downloads'.i18n,
          ),
        for (final Playlist list in await offlineLibrary.playlists())
          _playlist(list, group: 'Playlists'.i18n),
        for (final Album album in await offlineLibrary.albums())
          _album(album, group: 'Albums'.i18n),
        for (final Show show in await offlineLibrary.shows())
          _show(show, group: 'Podcasts'.i18n),
      ];

  /// Files of the phone. Albums rather than tracks: a driver does not scroll
  /// through thousands of titles.
  List<MediaItem> _phone() => [
        _item(
          'phoneshuffle',
          'Shuffle'.i18n,
          subtitle: '${phoneLibrary.trackCount} ${'Songs'.i18n}',
          icon: 'ic_offline_auto',
          group: 'On this phone'.i18n,
        ),
        for (final Album album in phoneLibrary.recentAlbums(count: 100))
          _album(album, group: 'Albums'.i18n),
      ];

  List<MediaItem> _recent() => [
        for (final Track track in cache.history.reversed)
          if (musicLibrary.isPlayable(track.id)) _track(track),
      ].take(60).toList();

  Future<List<MediaItem>> _artist(String id) async {
    Artist? artist;
    try {
      await for (final Artist page
          in musicLibrary.artist(id).timeout(const Duration(seconds: 6))) {
        artist = page;
      }
    } catch (_) {}
    return [
      _item(
        'radio$id',
        'Mix'.i18n,
        subtitle: artist?.name,
        icon: 'ic_flow_auto',
      ),
      for (final Album album in artist?.albums ?? const <Album>[])
        _album(album),
    ];
  }

  // ---- Items ----

  Uri _icon(String name) =>
      Uri.parse('android.resource://$_package/drawable/$name');

  /// Address of a cover that the car can read. Web ones are not allowed there.
  Uri? _cover(ImageDetails? image) {
    final String url = image?.full ?? '';
    if (ImagesDatabase.isPhoneCover(url)) {
      return Uri.parse('content://$_package.covers/phone/${url.split('/').last}');
    }
    if (!url.startsWith('https://')) return null;
    // Its name if it was downloaded, then where to get it
    return Uri(
      scheme: 'content',
      host: '$_package.covers',
      pathSegments: [
        'web',
        CoverUrl.keyOf(url),
        base64Url.encode(utf8.encode(CoverUrl.sized(url, 500))),
      ],
    );
  }

  MediaItem _tab(String id, String title, String icon) =>
      MediaItem(id: id, title: title, playable: false, artUri: _icon(icon));

  MediaItem _folder(String id, String title, String icon) => MediaItem(
        id: id,
        title: title,
        playable: false,
        artUri: _icon(icon),
        extras: const {
          AndroidContentStyle.browsableHintKey:
              AndroidContentStyle.categoryListItemHintValue,
        },
      );

  MediaItem _item(
    String id,
    String title, {
    String? subtitle,
    String? icon,
    ImageDetails? image,
    String? group,
    bool isFolder = false,
    bool isExplicit = false,
    String? trackId,
  }) =>
      MediaItem(
        id: '$prefix$id',
        title: title,
        displayTitle: title,
        displaySubtitle: subtitle,
        playable: !isFolder,
        artUri: icon == null ? _cover(image) : _icon(icon),
        extras: {
          if (group != null && group.isNotEmpty)
            'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT': group,
          if (isExplicit) 'android.media.IS_EXPLICIT': 1,
          if (trackId != null && musicLibrary.isOnDevice(trackId))
            'android.media.extra.DOWNLOAD_STATUS': 2,
        },
      );

  MediaItem _playlist(Playlist list, {String? group}) => _item(
        'playlist${list.id}',
        list.title ?? '',
        subtitle: list.trackCount == null
            ? list.user?.name
            : '${list.trackCount} ${'Tracks'.i18n}',
        image: list.image,
        group: group,
      );

  MediaItem _album(Album album, {String? group}) => _item(
        'album${album.id}',
        album.title ?? '',
        subtitle: album.artistString,
        image: album.image,
        group: group,
      );

  MediaItem _artistFolder(Artist artist, {String? group}) => _item(
        'artist${artist.id}',
        artist.name ?? '',
        image: artist.image,
        group: group,
        isFolder: true,
      );

  MediaItem _show(Show show, {String? group}) => _item(
        'show${show.id}',
        show.name ?? '',
        subtitle: show.authors,
        image: show.image,
        group: group,
      );

  MediaItem _mix(Mix list, String? group) => _item(
        'mix${list.id}',
        list.title ?? '',
        subtitle: list.subtitle,
        image: list.image,
        group: group,
      );

  MediaItem _track(Track item, {String? group}) {
    final Track track = waiting.now(item);
    return _item(
        'track${track.id}',
        track.title ?? '',
        subtitle: track.artistString,
        image: track.image,
        group: group,
        isExplicit: track.explicit ?? false,
        trackId: track.id,
      );
  }

  // ---- Playing ----

  /// First version of a page with something in it: starts sooner.
  Future<T> _first<T>(Stream<T> pages, bool Function(T page) hasTracks) =>
      pages.firstWhere(hasTracks).timeout(const Duration(seconds: 12));

  static bool _hasTracks(List<Track>? tracks) => tracks?.isNotEmpty ?? false;

  /// Load virtual mediaItem
  Future<void> playItem(String id) async {
    await localLibraryReady;
    await network.ready.timeout(const Duration(seconds: 8), onTimeout: () {});
    final String item = id.substring(prefix.length);
    String? after(String kind) =>
        item.startsWith(kind) ? item.substring(kind.length) : null;

    if (item == 'flow') {
      return _player.playFromMix(Mix(id: 'flow', title: 'Flow'));
    }
    if (item == 'offline') return _playDownloads();
    if (item == 'phoneshuffle') return shufflePhone();
    if (item == 'tracks') return _playLoved();
    if (after('playlist') case final String listId) {
      final Playlist list = await _first(
          musicLibrary.playlist(listId), (p) => _hasTracks(p.tracks));
      return _player.playFromPlaylist(list, _firstPlayable(list.tracks!));
    }
    if (after('album') case final String albumId) {
      final Album album = await _first(
          musicLibrary.album(albumId), (a) => _hasTracks(a.tracks));
      return _player.playFromAlbum(album, _firstPlayable(album.tracks!));
    }
    if (after('radio') case final String artistId) {
      return _playArtist(Artist(id: artistId));
    }
    if (after('show') case final String showId) {
      final Show show = await _first(musicLibrary.show(showId),
          (s) => s.episodes?.isNotEmpty ?? false);
      return _player.playShowEpisode(show, show.episodes!);
    }
    if (after('mix') case final String mixId) {
      return _player.playFromMix(Mix(id: mixId));
    }
    if (after('track') case final String trackId) {
      final List<Track> recent = cache.history.reversed.toList();
      if (recent.any((t) => t.id == trackId)) {
        return _player.playFromTrackList(recent, trackId,
            QueueSource(text: 'History'.i18n, source: 'history'));
      }
      final Track track = phoneLibrary.track(trackId) ??
          await offlineLibrary.track(trackId) ??
          (Waiting.owns(trackId)
              ? await waiting.findTrack(Track(id: trackId))
              : await catalog.track(trackId)) ??
          (throw const PageUnavailable());
      return _player.playFromTrackList([track], track.id!,
          QueueSource(id: track.id, text: 'Search'.i18n, source: 'track'));
    }
  }

  static String _firstPlayable(List<Track> tracks) =>
      tracks
          .where((t) => musicLibrary.isPlayable(t.id))
          .firstOrNull
          ?.id ??
      tracks.first.id ??
      '';

  Future<void> _playDownloads() async {
    final List<Track> tracks = await musicLibrary.offlineFlow(length: 500);
    if (tracks.isEmpty) throw const PageUnavailable();
    await _player.playFromTrackList(tracks, tracks.first.id!,
        QueueSource(text: 'Downloads'.i18n, source: 'offline'));
  }

  Future<void> _playLoved() async {
    final Playlist list = await _first(
        musicLibrary.lovedTracks(), (p) => _hasTracks(p.tracks));
    await _player.playFromPlaylist(list, _firstPlayable(list.tracks!));
  }

  Future<void> _playArtist(Artist artist) async {
    final List<Track> tracks = network.isOnline && !PhoneLibrary.owns(artist.id)
        ? await catalog.artistMix(artist.id ?? '')
        : await musicLibrary.offlineMixAround(artist);
    if (tracks.isEmpty) throw const PageUnavailable();
    await _player.playFromTrackList(
      tracks,
      tracks.first.id ?? '',
      QueueSource(
        id: artist.id,
        text: '${'Radio'.i18n} ${artist.name ?? ''}'.trim(),
        source: 'smartradio',
      ),
    );
  }

  // ---- Search, typed or spoken ----

  Future<SearchResults> _find(String query) async {
    await localLibraryReady;
    if (!await isConnected()) return offlineLibrary.search(query);
    // Less time for them: the music does not wait for long
    final Future<SearchResults> podcasts = catalog
        .searchPodcasts(query)
        .timeout(const Duration(seconds: 4))
        .then((results) => results, onError: (Object _) => SearchResults());
    final SearchResults results =
        await catalog.search(query).timeout(const Duration(seconds: 8));
    return results..shows = (await podcasts).shows;
  }

  Future<List<MediaItem>> search(String query) async {
    final SearchResults results = await _find(query);
    return [
      for (final Track t in (results.tracks ?? const <Track>[]).take(8))
        _track(t, group: 'Tracks'.i18n),
      for (final Artist a in (results.artists ?? const <Artist>[]).take(6))
        _artistFolder(a, group: 'Artists'.i18n),
      for (final Album a in (results.albums ?? const <Album>[]).take(6))
        _album(a, group: 'Albums'.i18n),
      for (final Playlist p in (results.playlists ?? const <Playlist>[]).take(6))
        _playlist(p, group: 'Playlists'.i18n),
      for (final Show s in (results.shows ?? const <Show>[]).take(6))
        _show(s, group: 'Podcasts'.i18n),
      for (final Track t in phoneLibrary.search(query, limit: 8).tracks!)
        _track(t, group: 'On this phone'.i18n),
    ];
  }

  Future<void> playSearch(String text) async {
    // "Play some music"
    if (text.trim().isEmpty) return playItem('${prefix}flow');
    final SearchResults results = await _find(text);
    final SearchResults files = phoneLibrary.search(text, limit: 1);
    final String query = normalizeText(text);
    int score(String? name, [String? context]) =>
        matchScore(query, normalizeText(name ?? ''), normalizeText(context ?? ''));

    final Track? track = results.tracks?.firstOrNull;
    final Artist? artist = results.artists?.firstOrNull;
    final Album? album = results.albums?.firstOrNull;
    final Playlist? playlist = results.playlists?.firstOrNull;
    final Show? show = results.shows?.firstOrNull;
    // Artists win ties: their name alone usually means "play something by them"
    final List<(int, Future<void> Function())> choices = [
      if (artist != null) (score(artist.name) + 3, () => _playArtist(artist)),
      if (track != null)
        (
          score(track.title, track.artistString) + 2,
          () => playItem('${prefix}track${track.id}'),
        ),
      if (album != null)
        (
          score(album.title, album.artistString) + 1,
          () => playItem('${prefix}album${album.id}'),
        ),
      if (playlist != null)
        (
          score(playlist.title),
          () => playItem('${prefix}playlist${playlist.id}'),
        ),
      if (show != null)
        (score(show.name), () => playItem('${prefix}show${show.id}')),
      // Files of the phone: when nothing else fits as well
      if (files.artists?.firstOrNull case final Artist artist)
        (score(artist.name), () => _playArtist(artist)),
      if (files.albums?.firstOrNull case final Album album)
        (
          score(album.title, album.artistString) - 1,
          () => playItem('${prefix}album${album.id}'),
        ),
      if (files.tracks?.firstOrNull case final Track track)
        (
          score(track.title, track.artistString),
          () => playItem('${prefix}track${track.id}'),
        ),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    if (choices.isEmpty) throw const PageUnavailable();
    await choices.first.$2();
  }
}
