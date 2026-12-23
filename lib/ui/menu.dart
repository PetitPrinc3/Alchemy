import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:get_it/get_it.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/cache.dart';
import '../api/deezer.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../api/pending_actions.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/navigator_keys.dart';
import '../utils/network.dart';
import 'blind_test.dart';
import 'cached_image.dart';
import 'components.dart';
import 'details_screens.dart';
import 'elements.dart';
import 'theme.dart';
import 'tiles.dart';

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
/// Everything here works without a network when it makes sense: the change is
/// applied at once, and sent later.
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

  //Default track options
  void defaultTrackMenu(
    Track track, {
    required BuildContext context,
    List<Widget> options = const [],
    Function? onRemove,
  }) {
    final Album? album = track.album;
    final bool isFile = PhoneLibrary.owns(track.id);
    show(
      context,
      [
        addToQueueNext(track, context),
        addToQueue(track, context),
        cache.checkTrackFavorite(track)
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
        if (!isFile) shareTile('track', track.id ?? ''),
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
                unawaited(downloadManager.addOfflineTrack(t,
                    private: true, isSingleton: true));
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
        StreamBuilder<List<Playlist>>(
          // A file of the phone cannot go to Deezer
          stream: PhoneLibrary.owns(track.id)
              ? Stream.value(phoneLibrary.playlists)
              : musicLibrary.playlists(),
          builder: (context, snapshot) => Column(
            children: [
              if (!snapshot.hasData && !snapshot.hasError)
                const LoadingRows(count: 4),
              for (final Playlist playlist in snapshot.data ?? const [])
                if (_isMine(playlist))
                  PlaylistTile(
                    playlist,
                    onTap: () => Navigator.of(context).pop(playlist),
                    onHold: () {},
                  ),
            ],
          ),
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

  static bool _isMine(Playlist playlist) =>
      PhoneLibrary.owns(playlist.id) ||
      MusicLibrary.isLocalPlaylist(playlist.id) ||
      playlist.user?.id == null ||
      deezerAPI.userId == null || // Offline since the start
      playlist.user!.id!.trim() == deezerAPI.userId;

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
        onTap: () => _player.playMix(track.id!, track.title ?? ''),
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
        _love(context, PendingKind.favoriteAlbum, album.id,
            (value) => musicLibrary.loveAlbum(album, value), onRemove),
        _device(
          context,
          isThere: offlineLibrary.hasAlbum(album.id),
          add: () => downloadManager.addOfflineAlbum(album, private: true),
          remove: () => offlineLibrary.removeAlbum(album.id!),
        ),
        downloadAlbum(album, context),
        for (final Artist artist in album.artists ?? const [])
          if (artist.id != null) showArtist(artist, context),
        shareTile('album', album.id ?? ''),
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

  Widget _love(BuildContext context, PendingKind kind, String? id,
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
          if (await downloadManager.addOfflineAlbum(a, private: false) !=
              false) {
            showDownloadStartedToast();
          }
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
        _love(context, PendingKind.favoriteArtist, artist.id,
            (value) => musicLibrary.loveArtist(artist, value), onRemove),
        shareTile('artist', artist.id ?? ''),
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
    // Kept by Alchemy, unlike those that will be sent to Deezer
    final bool isOwn = PhoneLibrary.owns(id);
    final bool isLocal = isOwn || MusicLibrary.isLocalPlaylist(id);
    final bool isMine = isLocal ||
        playlist.user?.id != null && _isMine(playlist) && deezerAPI.userId != null;
    final bool isFavorites =
        id == cache.favoritesPlaylistId || id == PhoneLibrary.favoritesId;
    show(
      context,
      [
        if (!isMine && !isFavorites)
          _love(context, PendingKind.favoritePlaylist, id,
              (value) => musicLibrary.lovePlaylist(playlist, value), onRemove),
        if (!isLocal)
          _device(
            context,
            isThere: offlineLibrary.hasPlaylist(id),
            add: () =>
                downloadManager.addOfflinePlaylist(playlist, private: true),
            remove: () => offlineLibrary.removePlaylist(id),
          ),
        if (!isLocal)
          _option(
            context,
            icon: LineIcons.import_,
            title: 'Download as files'.i18n,
            subtitle: _offlineNote,
            isEnabled: !network.isOffline,
            onTap: () async {
              await downloadManager.addOfflinePlaylist(playlist,
                  private: false);
              showDownloadStartedToast();
            },
          ),
        _option(
          context,
          icon: LineIcons.music_quiz,
          title: 'Play blind test'.i18n,
          subtitle:
              isOwn || offlineLibrary.hasPlaylist(id) ? null : _offlineNote,
          isEnabled:
              isOwn || !network.isOffline || offlineLibrary.hasPlaylist(id),
          onTap: () => mainNavigatorKey.currentState?.push(MaterialPageRoute(
              builder: (context) => BlindTestChoiceScreen(playlist))),
        ),
        if (!isLocal) shareTile('playlist', id),
        if (isMine && !isFavorites) ...[
          _option(
            context,
            icon: LineIcons.pen,
            title: 'Edit playlist'.i18n,
            subtitle: isOwn ? null : _offlineNote,
            isEnabled: isOwn || !network.isOffline,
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
            isEnabled: isLocal || !network.isOffline,
            onTap: () async {
              final bool isSure = await confirm(
                mainNavigatorKey.currentContext!,
                title: 'Delete the playlist'.i18n,
                message: (isOwn
                        ? '"%s" will be deleted. The files stay on the phone.'
                            .i18n
                        : '"%s" will be deleted from your account, on all your devices.'
                            .i18n)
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
          _love(context, PendingKind.favoriteShow, show.id,
              (value) => musicLibrary.loveShow(show, value), null),
          shareTile('show', show.id ?? ''),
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
        shareTile('episode', e.id ?? ''),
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
  Future createPlaylist(BuildContext context,
          {List<Track>? tracks, bool isOnPhone = false}) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (context) =>
              CreatePlaylistScreen(tracks: tracks, isOnPhone: isOnPhone)));

  Widget shareTile(String type, String id) => GroupRow(
        icon: LineIcons.share,
        title: 'Share'.i18n,
        trailing: const SizedBox.shrink(),
        onTap: () => SharePlus.instance
            .share(ShareParams(text: 'https://deezer.com/$type/$id')),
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

  /// Kept by Alchemy instead of the account. The user can change it.
  final bool isOnPhone;
  const CreatePlaylistScreen({
    this.tracks,
    this.playlist,
    this.isOnPhone = false,
    super.key,
  });

  @override
  State<CreatePlaylistScreen> createState() => _CreatePlaylistScreenState();
}

class _CreatePlaylistScreenState extends State<CreatePlaylistScreen> {
  late final TextEditingController _title =
      TextEditingController(text: widget.playlist?.title);
  late final List<Track> _tracks =
      List.of(widget.playlist?.tracks ?? widget.tracks ?? const []);
  bool _isPrivate = true;
  bool _isCollaborative = false;
  bool _isSaving = false;
  String? _error;
  Uint8List? _picture;

  /// Cover of a new playlist until a picture is chosen
  final Color _color = HSLColor.fromAHSL(
          1, Random().nextDouble() * 360, 0.55, 0.5)
      .toColor();

  bool get _isEditing => widget.playlist != null;

  /// Files of the phone cannot go to Deezer, and an account is needed there
  bool get _mustBeOnPhone =>
      PhoneLibrary.owns(widget.playlist?.id) ||
      network.reason == OfflineReason.noAccount ||
      _tracks.any((t) => PhoneLibrary.owns(t.id));
  late bool _wantsOnPhone = widget.isOnPhone;
  bool get _isOnPhone => _mustBeOnPhone || _wantsOnPhone;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<Uint8List> _plainPicture() async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    const Rect square = Rect.fromLTWH(0, 0, 500, 500);
    Canvas(recorder, square).drawRect(square, Paint()..color = _color);
    final ui.Image image = await recorder.endRecording().toImage(500, 500);
    final ByteData? bytes =
        await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }

  Future<void> _choosePicture() async {
    final XFile? file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1000,
      maxHeight: 1000,
    );
    final Uint8List? bytes = await file?.readAsBytes();
    if (bytes != null && mounted) setState(() => _picture = bytes);
  }

  Future<void> _save() async {
    final String title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = "The playlist's title can't be empty.".i18n);
      return;
    }
    setState(() => _isSaving = true);
    try {
      final Playlist? playlist = widget.playlist;
      if (playlist != null && PhoneLibrary.owns(playlist.id)) {
        await phoneLibrary.renamePlaylist(playlist.id!, title);
        toast('Playlist updated!'.i18n);
      } else if (_isOnPhone) {
        await musicLibrary.createPlaylist(
            title: title, isOnPhone: true, tracks: _tracks);
        toast('Playlist created!'.i18n);
      } else if (playlist != null) {
        await deezerAPI.updatePlaylist(
          title: title,
          playlistId: playlist.id!,
          isPrivate: _isPrivate,
          isCollaborative: _isCollaborative,
          pictureData: _picture,
        );
        toast('Playlist updated!'.i18n);
      } else {
        await musicLibrary.createPlaylist(
          title: title,
          isPrivate: _isPrivate,
          isCollaborative: _isCollaborative,
          picture: network.isOffline ? null : _picture ?? await _plainPicture(),
          tracks: _tracks,
        );
        toast(network.isOffline
            ? 'Playlist created. It will be sent once online.'.i18n
            : 'Playlist created!'.i18n);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      toast('Please check your connection and try again later...'.i18n);
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: _isEditing ? 'Edit playlist'.i18n : 'Create playlist'.i18n,
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: PillButton('Save'.i18n, onPressed: _isSaving ? null : _save),
          ),
        ],
        children: [
          const SizedBox(height: 16),
          Center(
            child: _picture != null || widget.playlist?.image == null
                ? EditablePicture(
                    onTap: network.isOffline || _isOnPhone
                        ? null
                        : _choosePicture,
                    child: _picture == null
                        ? ColoredBox(
                            color: _color,
                            child: const Icon(
                              LineIcons.double_note,
                              size: 56,
                              color: Colors.white,
                            ),
                          )
                        : Image.memory(_picture!, fit: BoxFit.cover),
                  )
                : EditablePicture(
                    onTap: _isOnPhone ? null : _choosePicture,
                    child: CachedImage(
                      url: widget.playlist?.image?.full ?? '',
                      width: 168,
                      height: 168,
                    ),
                  ),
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
          if (!_isEditing || !_isOnPhone)
            Group(
              title: 'Preferences'.i18n,
              children: [
                if (!_isEditing)
                  SwitchRow(
                    icon: LineIcons.phone,
                    title: 'Keep it on this phone'.i18n,
                    subtitle:
                        'Can mix your files and tracks from Deezer. Not sent to your account.'
                            .i18n,
                    value: _isOnPhone,
                    isEnabled: !_mustBeOnPhone,
                    onChanged: (v) => setState(() => _wantsOnPhone = v),
                  ),
                if (!_isOnPhone) ...[
                  SwitchRow(
                    icon: LineIcons.mask,
                    title: 'Private'.i18n,
                    subtitle: 'Only you can see it'.i18n,
                    value: _isPrivate,
                    onChanged: (v) => setState(() {
                      _isPrivate = v;
                      if (v) _isCollaborative = false;
                    }),
                  ),
                  SwitchRow(
                    icon: LineIcons.humans,
                    title: 'Collaborative'.i18n,
                    subtitle: 'Others can add tracks'.i18n,
                    value: _isCollaborative,
                    onChanged: (v) => setState(() {
                      _isCollaborative = v;
                      if (v) _isPrivate = false;
                    }),
                  ),
                ],
              ],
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

/// Picture with a pen on it: a playlist, the profile...
class EditablePicture extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool isRound;
  final double size;
  const EditablePicture({
    required this.child,
    required this.onTap,
    this.isRound = false,
    this.size = 168,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        label: 'Change the picture'.i18n,
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox.square(
            dimension: size,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(isRound ? size / 2 : 28),
                  child: child,
                ),
                if (onTap != null)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: CircleAvatar(
                      radius: 20,
                      backgroundColor: Theme.of(context).primaryColor,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      child: const Icon(LineIcons.pen, size: 18),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}
