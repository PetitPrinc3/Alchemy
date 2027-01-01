import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/cache.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../api/library_finder.dart';
import '../api/music_library.dart';
import '../api/music_links.dart';
import '../api/offline_library.dart';
import '../api/other_versions.dart';
import '../api/phone_library.dart';
import '../api/playlist_cover.dart';
import '../api/user_library.dart';
import '../api/version_finder.dart';
import '../api/waiting.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/navigator_keys.dart';
import 'blind_test.dart';
import 'components.dart';
import 'details_screens.dart';
import 'elements.dart';
import 'episode_notes.dart';
import 'refused.dart';
import 'settings/equalizer_screen.dart';
import 'theme.dart';
import 'tiles.dart';
import 'versions_screen.dart';

void toast(String message) => Fluttertoast.showToast(
      msg: message,
      gravity: ToastGravity.BOTTOM,
      toastLength: Toast.LENGTH_SHORT,
    );

Future<void> copyToClipboard(String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  toast('Copied'.i18n);
}

/// What can be done with a track, an album... as bottom sheets.
///
/// Everything about the library works without a network.
class MenuSheet {
  /// Called when an option leaves for another page: closes the player, for one
  final Function navigateCallback;

  // Use no-op callback if not provided
  MenuSheet({Function? navigateCallback})
      : navigateCallback = navigateCallback ?? (() {});

  AudioPlayerHandler get _player => GetIt.I<AudioPlayerHandler>();

  void show(BuildContext context, List<Widget> options, {Widget? header}) =>
      showAlchemySheet<void>(context,
          header: header, children: (_) => options);

  /// Closes the sheet, then does the job.
  Widget _option(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    Color? iconColor,
    bool isDestructive = false,
    bool isEnabled = true,
    required FutureOr<void> Function() onTap,
  }) =>
      GroupRow(
        icon: icon,
        iconColor: iconColor,
        title: title,
        subtitle: subtitle,
        isDestructive: isDestructive,
        isEnabled: isEnabled,
        trailing: const SizedBox.shrink(),
        onTap: () async {
          _close(context);
          try {
            await onTap();
          } catch (e) {
            toast('Please check your connection and try again later...'.i18n);
          }
        },
      );

  void _close(BuildContext context) {
    final NavigatorState navigator =
        Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) navigator.pop();
  }

  void _go(Widget page) {
    navigateCallback();
    customNavigatorKey.currentState
        ?.push(MaterialPageRoute(builder: (context) => page));
  }

  static const String _needsNetwork = 'Needs a connection';
  String? get _offlineNote => network.isOffline ? _needsNetwork.i18n : null;

  //===================
  // TRACK
  //===================

  /// The song of a clip is known in a moment, with its album.
  Future<void> _songMenu(Track clip, BuildContext context, List<Widget> options,
      Function? onRemove) async {
    Track? song;
    try {
      song = await waiting.findTrack(clip);
    } catch (e) {
      Logger.root.info('No song for ${clip.title}: $e');
    }
    if (!context.mounted) return;
    defaultTrackMenu(song ?? Waiting.videoOf(clip),
        context: context, options: options, onRemove: onRemove);
  }

  //Default track options
  void defaultTrackMenu(
    Track track, {
    required BuildContext context,
    List<Widget> options = const [],
    Function? onRemove,
  }) {
    track = waiting.now(track);
    if (Waiting.isClip(track.id)) {
      unawaited(_songMenu(track, context, options, onRemove));
      return;
    }
    if (Waiting.owns(track.id)) {
      // Nothing can be done with it before it is found
      unawaited(chooseVersion(context, track));
      return;
    }
    final Album? album = track.album;
    final bool isFile = PhoneLibrary.owns(track.id);
    final Refused? refused = otherVersions.about(track.id);
    show(
      context,
      [
        if (refused != null) _refusedTrack(refused, context),
        addToQueueNext(track, context),
        addToQueue(track, context),
        musicLibrary.isTrackLoved(track)
            ? removeFavoriteTrack(track, context, onUpdate: onRemove)
            : addTrackFavorite(track, context),
        addToPlaylist(track, context),
        ...options,
        if (!isFile) ...[
          downloadTrack(track, context),
          playMix(track, context),
        ],
        if (album?.id != null) showAlbum(album!, context),
        for (final Artist artist in track.artists ?? const [])
          if (artist.id != null) showArtist(artist, context),
        // Of what YouTube refuses, it is with the rest
        if (!isFile && refused == null && userLibrary.hasTrack(track.id))
          _option(
            context,
            icon: LineIcons.arrows_top_down,
            title: 'Choose another version'.i18n,
            subtitle: _offlineNote,
            isEnabled: !network.isOffline,
            onTap: () => _go(VersionsScreen(track)),
          ),
        if (!isFile) shareTile(track),
      ],
      header: SheetHeader(
        image: track.image,
        title: track.title ?? '',
        subtitle: [track.artistString, track.durationString]
            .where((s) => s?.isNotEmpty ?? false)
            .join(', '),
      ),
    );
  }

  Widget _refusedTrack(Refused about, BuildContext context) {
    final Refused? replaced = replacementOf(about.original.id);
    return _option(
      context,
      icon: otherVersionIcon,
      title: replaced == null
          ? refusalName(about.reason)
          : 'Plays another version'.i18n,
      subtitle: replaced == null ? null : versionName(replaced),
      onTap: () => showRefused(
        mainNavigatorKey.currentContext!,
        about,
        onNavigate: () => navigateCallback(),
      ),
    );
  }

  Widget addToQueueNext(Track t, BuildContext context) => _option(
        context,
        icon: LineIcons.play_before,
        title: 'Play next'.i18n,
        //-1 = next
        onTap: () => _player.insertQueueItem(-1, t.toMediaItem()),
      );

  Widget addToQueue(Track t, BuildContext context) => _option(
        context,
        icon: LineIcons.add_to_queue,
        title: 'Add to queue'.i18n,
        onTap: () => _player.addQueueItem(t.toMediaItem()),
      );

  Widget addTrackFavorite(Track t, BuildContext context) => _option(
        context,
        icon: LineIcons.heart,
        title: 'Add track to favorites'.i18n,
        onTap: () async {
          await musicLibrary.loveTrack(t, true);
          toast('Added to library'.i18n);
        },
      );

  Widget removeFavoriteTrack(Track t, BuildContext context, {onUpdate}) =>
      _option(
        context,
        icon: LineIcons.heart_fill,
        iconColor: AlchemyColors.gold,
        title: 'Remove favorite'.i18n,
        onTap: () async {
          await musicLibrary.loveTrack(t, false);
          onUpdate?.call();
          toast('Track removed from library'.i18n);
        },
      );

  Widget downloadTrack(Track t, BuildContext context) =>
      offlineLibrary.hasTrack(t.id)
          ? _option(
              context,
              icon: LineIcons.trash,
              title: 'Remove from the device'.i18n,
              onTap: () =>
                  offlineLibrary.removeTracks([t.id!], force: true),
            )
          : _option(
              context,
              icon: LineIcons.download,
              title: 'Download'.i18n,
              subtitle: _offlineNote,
              isEnabled: !network.isOffline,
              onTap: () {
                unawaited(downloadManager.addOfflineTrack(t));
                showDownloadStartedToast();
              },
            );

  Widget addToPlaylist(Track t, BuildContext context) => _option(
        context,
        icon: LineIcons.note_plus,
        title: 'Add to playlist'.i18n,
        onTap: () => _choosePlaylist(t),
      );

  Future<void> _choosePlaylist(Track track) async {
    final BuildContext context = mainNavigatorKey.currentContext!;
    final Object? choice = await showAlchemySheet<Object>(
      context,
      title: 'Select playlist'.i18n,
      children: (context) => [
        GroupRow(
          icon: LineIcons.plus,
          title: 'Create new playlist'.i18n,
          onTap: () => Navigator.of(context).pop(true),
        ),
        for (final Playlist playlist in userLibrary.playlists)
          PlaylistTile(
            playlist,
            onTap: () => Navigator.of(context).pop(playlist),
            onHold: () {},
          ),
      ],
    );
    if (choice is Playlist) {
      await musicLibrary.addToPlaylist(track, choice);
      toast('${'Track added to'.i18n} ${choice.title}');
    } else if (choice == true) {
      _go(CreatePlaylistScreen(tracks: [track]));
    }
  }

  Widget removeFromPlaylist(
          Track t, Playlist p, BuildContext context, Function? onRemove) =>
      _option(
        context,
        icon: LineIcons.minus,
        title: 'Remove from playlist'.i18n,
        onTap: () async {
          await musicLibrary.removeFromPlaylist(t, p);
          onRemove?.call();
          toast('${'Track removed from'.i18n} ${p.title}');
        },
      );

  //Redirect to artist page (ie from track)
  Widget showArtist(Artist a, BuildContext context) => _option(
        context,
        icon: LineIcons.human_circle,
        title: '${'Go to'.i18n} ${a.name ?? ''}',
        onTap: () => _go(ArtistDetails(a)),
      );

  Widget showAlbum(Album a, BuildContext context) => _option(
        context,
        icon: LineIcons.album,
        title: (a.title?.isEmpty ?? true)
            ? 'Go to the album'.i18n
            : '${'Go to'.i18n} ${a.title}',
        onTap: () => _go(AlbumDetails(a)),
      );

  Widget playMix(Track track, BuildContext context) => _option(
        context,
        icon: LineIcons.wand,
        title: 'Play mix'.i18n,
        subtitle: network.isOffline
            ? 'Made from your downloads'.i18n
            : null,
        onTap: () => _player.playMix(track),
      );

  //===================
  // ALBUM
  //===================

  //Default album options
  void defaultAlbumMenu(
    Album album, {
    required BuildContext context,
    List<Widget> options = const [],
    Function? onRemove,
  }) {
    if (PhoneLibrary.owns(album.id)) return _phoneAlbumMenu(album, context);
    show(
      context,
      [
        _love(context, LibraryKind.albums, album.id,
            (value) => musicLibrary.loveAlbum(album, value), onRemove),
        _device(
          context,
          isThere: offlineLibrary.hasAlbum(album.id) ||
              downloadManager.isPreparing(album.id),
          add: () => downloadManager.addOfflineAlbum(album, private: true),
          remove: () => downloadManager.removeAlbum(album.id!),
        ),
        downloadAlbum(album, context),
        for (final Artist artist in album.artists ?? const [])
          if (artist.id != null) showArtist(artist, context),
        shareTile(album),
        ...options,
      ],
      header: SheetHeader(
        image: album.image,
        title: album.title ?? '',
        subtitle: album.artistString,
      ),
    );
  }

  void _phoneAlbumMenu(Album album, BuildContext context) {
    final List<Track> tracks =
        phoneLibrary.album(album.id!)?.tracks ?? const [];
    show(
      context,
      [
        _option(
          context,
          icon: LineIcons.add_to_queue,
          title: 'Add to queue'.i18n,
          isEnabled: tracks.isNotEmpty,
          onTap: () => _player.addQueueItems(
              [for (final Track t in tracks) t.toMediaItem()]),
        ),
        for (final Artist artist in album.artists ?? const [])
          if (artist.id != null) showArtist(artist, context),
      ],
      header: SheetHeader(
        image: album.image,
        title: album.title ?? '',
        subtitle: album.artistString,
      ),
    );
  }

  Widget _love(BuildContext context, LibraryKind kind, String? id,
      Future<void> Function(bool value) change, Function? onRemove) {
    final bool isLoved = musicLibrary.isLoved(kind, id);
    return _option(
      context,
      icon: isLoved ? LineIcons.heart_fill : LineIcons.heart,
      iconColor: isLoved ? AlchemyColors.gold : null,
      title: isLoved ? 'Remove from library'.i18n : 'Add to library'.i18n,
      onTap: () async {
        await change(!isLoved);
        if (isLoved) onRemove?.call();
        toast(isLoved ? 'Removed from library'.i18n : 'Added to library'.i18n);
      },
    );
  }

  Widget _device(
    BuildContext context, {
    required bool isThere,
    required Future<void> Function() add,
    required Future<void> Function() remove,
  }) =>
      isThere
          ? _option(
              context,
              icon: LineIcons.trash,
              title: 'Remove from the device'.i18n,
              onTap: remove,
            )
          : _option(
              context,
              icon: LineIcons.download,
              title: 'Make offline'.i18n,
              subtitle: _offlineNote,
              isEnabled: !network.isOffline,
              onTap: () async {
                showDownloadStartedToast();
                await add();
              },
            );

  Widget downloadAlbum(Album a, BuildContext context) => _option(
        context,
        icon: LineIcons.import_,
        title: 'Download as files'.i18n,
        subtitle: _offlineNote,
        isEnabled: !network.isOffline,
        onTap: () async {
          showDownloadStartedToast();
          await downloadManager.addOfflineAlbum(a, private: false);
        },
      );

  //===================
  // ARTIST
  //===================

  void defaultArtistMenu(
    Artist artist, {
    required BuildContext context,
    List<Widget> options = const [],
    Function? onRemove,
  }) {
    if (PhoneLibrary.owns(artist.id)) {
      final List<Track> tracks =
          phoneLibrary.artist(artist.id!)?.topTracks ?? const [];
      return show(
        context,
        [
          _option(
            context,
            icon: LineIcons.add_to_queue,
            title: 'Add to queue'.i18n,
            isEnabled: tracks.isNotEmpty,
            onTap: () => _player.addQueueItems(
                [for (final Track t in tracks) t.toMediaItem()]),
          ),
        ],
        header: SheetHeader(
          image: artist.image,
          isRound: true,
          title: artist.name ?? '',
        ),
      );
    }
    show(
      context,
      [
        _love(context, LibraryKind.artists, artist.id,
            (value) => musicLibrary.loveArtist(artist, value), onRemove),
        shareTile(artist),
        ...options,
      ],
      header: SheetHeader(
        image: artist.image,
        isRound: true,
        title: artist.name ?? '',
      ),
    );
  }

  //===================
  // PLAYLIST
  //===================

  void defaultPlaylistMenu(
    Playlist playlist, {
    required BuildContext context,
    List<Widget> options = const [],
    Function? onRemove,
    Function? onUpdate,
  }) {
    final String id = playlist.id ?? '';
    final bool isMine = UserLibrary.owns(id);
    final bool isFavorites = id == UserLibrary.favoritesId;
    show(
      context,
      [
        if (!isMine)
          _love(context, LibraryKind.playlists, id,
              (value) => musicLibrary.lovePlaylist(playlist, value), onRemove),
        _device(
          context,
          isThere: offlineLibrary.hasPlaylist(id) ||
              downloadManager.isPreparing(id),
          add: () =>
              downloadManager.addOfflinePlaylist(playlist, private: true),
          remove: () => downloadManager.removePlaylist(id),
        ),
        _option(
          context,
          icon: LineIcons.import_,
          title: 'Download as files'.i18n,
          subtitle: _offlineNote,
          isEnabled: !network.isOffline,
          onTap: () async {
            showDownloadStartedToast();
            await downloadManager.addOfflinePlaylist(playlist, private: false);
          },
        ),
        _option(
          context,
          icon: LineIcons.music_quiz,
          title: 'Play blind test'.i18n,
          subtitle:
              isMine || offlineLibrary.hasPlaylist(id) ? null : _offlineNote,
          isEnabled:
              isMine || !network.isOffline || offlineLibrary.hasPlaylist(id),
          onTap: () => mainNavigatorKey.currentState?.push(MaterialPageRoute(
              builder: (context) => BlindTestChoiceScreen(playlist))),
        ),
        if (!isMine) shareTile(playlist),
        if (isMine && !isFavorites) ...[
          _option(
            context,
            icon: LineIcons.pen,
            title: 'Edit playlist'.i18n,
            onTap: () async {
              navigateCallback();
              await customNavigatorKey.currentState?.push(MaterialPageRoute(
                  builder: (context) =>
                      CreatePlaylistScreen(playlist: playlist)));
              onUpdate?.call();
            },
          ),
          _option(
            context,
            icon: LineIcons.trash,
            title: 'Delete the playlist'.i18n,
            isDestructive: true,
            onTap: () async {
              final bool isSure = await confirm(
                mainNavigatorKey.currentContext!,
                title: 'Delete the playlist'.i18n,
                message: '"%s" will be deleted. The files stay on the phone.'
                    .i18n
                    .replaceFirst('%s', playlist.title ?? ''),
                action: 'Delete'.i18n,
              );
              if (!isSure) return;
              await musicLibrary.deletePlaylist(playlist);
              (onRemove ?? onUpdate)?.call();
            },
          ),
        ],
        ...options,
      ],
      header: SheetHeader(
        image: playlist.image,
        title: playlist.title ?? '',
        subtitle: describeTracks(playlist.trackCount, playlist.tracks),
      ),
    );
  }

  //===================
  // SHOW/EPISODE
  //===================

  void showMenu(Show show, {required BuildContext context}) => this.show(
        context,
        [
          _love(context, LibraryKind.shows, show.id,
              (value) => musicLibrary.loveShow(show, value), null),
          shareTile(show),
        ],
        header: SheetHeader(
          image: show.image,
          title: show.name ?? '',
          subtitle: show.authors,
        ),
      );

  dynamic defaultShowEpisodeMenu(Show s, ShowEpisode e,
      {required BuildContext context, List<Widget> options = const []}) {
    show(
      context,
      [
        EpisodeNotes(e, s),
        _device(
          context,
          isThere: offlineLibrary.hasTrack(e.id),
          add: () => downloadManager.addOfflineEpisode(e, show: s),
          remove: () => offlineLibrary.removeEpisodes([e.id!]),
        ),
        _option(
          context,
          icon: LineIcons.podcast,
          title: 'Go to the podcast'.i18n,
          onTap: () => _go(ShowScreen(s)),
        ),
        shareTile(e),
        if (e.url != null)
          _option(
            context,
            icon: LineIcons.open_new,
            title: 'Download externally'.i18n,
            onTap: () => launchUrlString(e.url!),
          ),
        ...options,
      ],
      header: SheetHeader(
        image: e.image ?? s.image,
        title: e.title ?? '',
        subtitle: s.name,
      ),
    );
  }

  //===================
  // OTHER
  //===================

  void showDownloadStartedToast() => toast('Downloads added!'.i18n);

  //Create playlist
  Future createPlaylist(BuildContext context, {List<Track>? tracks}) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => CreatePlaylistScreen(tracks: tracks)));

  Widget shareTile(Object item) => GroupRow(
        icon: LineIcons.share,
        title: 'Share'.i18n,
        trailing: const SizedBox.shrink(),
        onTap: () => SharePlus.instance
            .share(ShareParams(text: linkTo(item))),
      );

  Widget sleepTimer(BuildContext context) => _option(
        context,
        icon: LineIcons.moon,
        title: 'Sleep timer'.i18n,
        subtitle: cache.sleepTimerTime == null
            ? null
            : '${'Current timer ends at'.i18n} ${_clock(cache.sleepTimerTime!)}',
        onTap: _chooseSleepTimer,
      );

  static String _clock(DateTime time) =>
      '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';

  Future<void> _chooseSleepTimer() async {
    final int? minutes = await chooseOne<int>(
      mainNavigatorKey.currentContext!,
      title: 'Sleep timer'.i18n,
      selected: cache.sleepTimer == null ? 0 : null,
      choices: [
        Choice(0, 'Off'.i18n),
        for (final int m in [10, 20, 30, 45, 60, 90, 120])
          Choice(
            m,
            m < 60
                ? '$m min'
                : m % 60 == 0
                    ? '${m ~/ 60} h'
                    : '${m ~/ 60} h ${m % 60}',
          ),
      ],
    );
    if (minutes == null) return;
    await cache.sleepTimer?.cancel();
    cache.sleepTimer = null;
    cache.sleepTimerTime = null;
    if (minutes == 0) return;
    final Duration duration = Duration(minutes: minutes);
    cache.sleepTimerTime = DateTime.now().add(duration);
    cache.sleepTimer =
        Stream<void>.fromFuture(Future.delayed(duration)).listen((_) {
      _player.pause();
      cache.sleepTimer = null;
      cache.sleepTimerTime = null;
    });
  }

  Widget sound(BuildContext context) => _option(
        context,
        icon: LineIcons.equalizer,
        title: 'Equalizer'.i18n,
        onTap: () => mainNavigatorKey.currentState?.push(MaterialPageRoute<void>(
            builder: (context) => const EqualizerScreen())),
      );

  Widget wakelock(BuildContext context) => _option(
        context,
        icon: LineIcons.light_bulb,
        title: cache.wakelock
            ? 'Allow screen to turn off'.i18n
            : 'Keep the screen on'.i18n,
        onTap: () async {
          cache.wakelock = !cache.wakelock;
          await WakelockPlus.toggle(enable: cache.wakelock);
        },
      );
}

/// Creates a playlist, or edits one.
class CreatePlaylistScreen extends StatefulWidget {
  final List<Track>? tracks;
  final Playlist? playlist;
  const CreatePlaylistScreen({this.tracks, this.playlist, super.key});

  @override
  State<CreatePlaylistScreen> createState() => _CreatePlaylistScreenState();
}

class _CreatePlaylistScreenState extends State<CreatePlaylistScreen> {
  late final TextEditingController _title =
      TextEditingController(text: widget.playlist?.title);
  late final List<Track> _tracks =
      List.of(widget.playlist?.tracks ?? widget.tracks ?? const []);
  String? _error;

  bool get _isEditing => widget.playlist != null;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = "The playlist's title can't be empty.".i18n);
      return;
    }
    final Playlist? playlist = widget.playlist;
    if (playlist != null) {
      await userLibrary.renamePlaylist(playlist.id!, title);
      toast('Playlist updated!'.i18n);
    } else {
      await musicLibrary.createPlaylist(title, tracks: _tracks);
      toast('Playlist created!'.i18n);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: _isEditing ? 'Edit playlist'.i18n : 'Create playlist'.i18n,
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: PillButton('Save'.i18n, onPressed: _save),
          ),
        ],
        children: [
          const SizedBox(height: 16),
          Center(
            child: Cover(coverOf(_tracks, now: waiting.now), size: 168),
          ),
          SectionTitle('Name'.i18n),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin),
            child: TextField(
              controller: _title,
              autofocus: !_isEditing,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'Playlist name'.i18n,
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _save(),
            ),
          ),
          if (_tracks.isNotEmpty) SectionTitle('Tracks'.i18n),
          for (final Track track in _tracks)
            TrackTile(
              track,
              key: ValueKey(track.id),
              trailing: IconButton(
                icon: Icon(
                  LineIcons.minus,
                  size: 20,
                  semanticLabel: 'Remove from playlist'.i18n,
                ),
                onPressed: () {
                  setState(() => _tracks.remove(track));
                  final Playlist? playlist = widget.playlist;
                  if (playlist != null) {
                    musicLibrary.removeFromPlaylist(track, playlist);
                  }
                },
              ),
            ),
        ],
      );
}
