import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:get_it/get_it.dart';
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
import '../api/user_library.dart';
import '../api/version_finder.dart';
import '../api/waiting.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'awaited.dart';
import 'cached_image.dart';
import 'components.dart';
import 'detail_page.dart';
import 'details_screens.dart';
import 'made_cover.dart';
import 'menu.dart';
import 'phone_screen.dart';
import 'refused.dart';
import 'theme.dart';
import 'versions_screen.dart';

/// Opens an album, a playlist, an artist or a podcast.
void openItem(BuildContext context, Object? item) {
  if (item != null) item = waiting.now(item);
  final Widget? page = switch (item) {
    Album() => AlbumDetails(item),
    Playlist() => PlaylistDetails(item),
    Artist() => ArtistDetails(item),
    Show() => ShowScreen(item),
    _ => null,
  };
  if (page != null) push(context, page);
}

// ---- State of a track, live ----

enum PlayingState { NONE, PLAYING, PAUSED }

/// Follows a track: is it playing, downloading, playable now?
///
/// Every visible row listens to the same events. Only the ones for which the
/// answer changes are rebuilt.
mixin LiveTrack<T extends StatefulWidget> on State<T> {
  String? get liveId;

  PlayingState playing = PlayingState.NONE;

  /// Between 0 and 1 while it downloads
  double? progress;
  bool isOnDevice = false;
  bool isPlayable = true;
  bool isLoved = false;

  /// From another service, and not on YouTube Music
  bool isMissing = false;

  /// Refused by YouTube, and heard from another video
  bool isReplaced = false;
  String? _id;

  StreamSubscription<void>? _item;
  StreamSubscription<void>? _state;
  late final Listenable _others = Listenable.merge(
      [
        offlineLibrary,
        network,
        downloadManager.progress,
        musicLibrary,
        waiting,
        otherVersions,
      ]);

  @override
  void initState() {
    super.initState();
    _read();
    final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
    _item = player.mediaItem.listen((_) => _refresh());
    _state = player.playbackState
        .map((state) => state.playing)
        .distinct()
        .listen((_) => _refresh());
    _others.addListener(_refresh);
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    _read(); // Rows are reused for other tracks
  }

  @override
  void dispose() {
    _item?.cancel();
    _state?.cancel();
    _others.removeListener(_refresh);
    super.dispose();
  }

  Object get _live => (
        _id,
        playing,
        progress,
        isOnDevice,
        isPlayable,
        isLoved,
        isMissing,
        isReplaced,
      );

  void _read() {
    final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
    _id = liveId;
    isMissing = waiting.isMissing(liveId);
    isReplaced = replacementOf(liveId) != null;
    playing = liveId == null || player.mediaItem.value?.id != liveId
        ? PlayingState.NONE
        : player.playbackState.value.playing
            ? PlayingState.PLAYING
            : PlayingState.PAUSED;
    progress = downloadManager.progress.value[liveId];
    isOnDevice = musicLibrary.isOnDevice(liveId);
    isPlayable = musicLibrary.isPlayable(liveId);
    isLoved = musicLibrary.isLoved(LibraryKind.tracks, liveId);
  }

  void _refresh() {
    if (!mounted) return;
    final Object before = _live;
    _read();
    if (_live != before) setState(() {});
  }
}

/// Small sign that something is on the device.
class DownloadedIcon extends StatelessWidget {
  const DownloadedIcon({super.key});

  @override
  Widget build(BuildContext context) => Icon(
        LineIcons.download_fill,
        size: 14,
        color: Theme.of(context).primaryColor,
        semanticLabel: 'Downloaded'.i18n,
      );
}

/// Its sound comes from another video than the one it is known by.
class OtherVersionIcon extends StatelessWidget {
  const OtherVersionIcon({super.key});

  @override
  Widget build(BuildContext context) => Icon(
        otherVersionIcon,
        size: 14,
        color: AlchemyPalette.of(context).text,
        semanticLabel: 'Other version'.i18n,
      );
}

void tellNotDownloaded() => Fluttertoast.showToast(
      msg: 'Not downloaded: available again once online.'.i18n,
      gravity: ToastGravity.BOTTOM,
    );

/// Says why a track does nothing.
void tellNotPlayable(String? id) => PhoneLibrary.owns(id)
    ? Fluttertoast.showToast(
        msg: 'This file is no longer on the phone.'.i18n,
        gravity: ToastGravity.BOTTOM,
      )
    : tellNotDownloaded();

// ---- Rows ----

/// Row of a list: cover, two lines, and what goes at the end.
class MediaRow extends StatelessWidget {
  final ImageDetails? image;

  /// Takes the place of the image
  final Widget? cover;
  final bool isRound;
  final Widget? overlay;
  final String title;
  final Color? titleColor;
  final String? subtitle;

  /// Before the subtitle: downloaded, explicit...
  final List<Widget> badges;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final EdgeInsetsGeometry? padding;

  /// Of the cover, then of the row
  final double size;
  final double height;

  const MediaRow({
    required this.image,
    required this.title,
    this.cover,
    this.isRound = false,
    this.overlay,
    this.titleColor,
    this.subtitle,
    this.badges = const [],
    this.trailing,
    this.onTap,
    this.onHold,
    this.padding,
    this.size = 48,
    this.height = 66,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool hasSubtitle =
        badges.isNotEmpty || (subtitle?.isNotEmpty ?? false);
    return InkWell(
      onTap: onTap,
      onLongPress: onHold,
      child: Padding(
        padding: padding ??
            EdgeInsets.fromLTRB(pageMargin, (height - size) / 2,
                trailing == null ? pageMargin : 9, (height - size) / 2),
        child: Row(
          children: [
            cover ??
                Cover(image, size: size, isRound: isRound, overlay: overlay),
            SizedBox(width: size > 50 ? 14 : 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: titleColor ?? palette.text,
                    ),
                  ),
                  if (hasSubtitle)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          for (final Widget badge in badges)
                            Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: badge,
                            ),
                          Expanded(
                            child: Text(
                              subtitle ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                color: palette.secondaryText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// Button at the end of a row that opens its menu.
class RowMenuButton extends StatelessWidget {
  final VoidCallback onPressed;
  const RowMenuButton(this.onPressed, {super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(
          LineIcons.more_vert,
          size: 20,
          color: AlchemyPalette.of(context).secondaryText,
          semanticLabel: 'Options'.i18n,
        ),
        onPressed: onPressed,
      );
}

class TrackTile extends StatefulWidget {
  final Track track;
  final VoidCallback? onTap;

  /// Opens the menu of the track by default
  final VoidCallback? onHold;

  /// Replaces the length and the heart
  final Widget? trailing;
  final EdgeInsetsGeometry? padding;

  /// Whether to tell what is a file of the phone. Not where everything is one.
  final bool showOrigin;

  /// Whether a long press opens the menu. Not where it moves the track.
  final bool holdOpensMenu;

  const TrackTile(
    this.track, {
    this.showOrigin = true,
    this.holdOpensMenu = true,
    this.onTap,
    this.onHold,
    this.trailing,
    this.padding,
    super.key,
  });

  @override
  State<TrackTile> createState() => _TrackTileState();
}

class _TrackTileState extends State<TrackTile> with LiveTrack {
  /// What it turned out to be, if it comes from another service
  Track get _track => waiting.now(widget.track);

  @override
  String? get liveId => _track.id;

  @override
  void initState() {
    super.initState();
    waiting.show(widget.track);
  }

  @override
  void didUpdateWidget(TrackTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.track, oldWidget.track)) return;
    waiting
      ..hide(oldWidget.track)
      ..show(widget.track);
  }

  @override
  void dispose() {
    waiting.hide(widget.track);
    super.dispose();
  }

  void _openMenu() => widget.onHold != null
      ? widget.onHold!()
      : MenuSheet().defaultTrackMenu(_track, context: context);

  /// Length and heart. The menu opens with a long press.
  Widget _end(Track track) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool isLoved = this.isLoved;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (track.duration > Duration.zero)
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Text(
              track.durationString ?? '',
              style: TextStyle(
                fontSize: 14,
                color: palette.secondaryText,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        const SizedBox(width: 2),
        if (isMissing)
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            padding: EdgeInsets.zero,
            icon: Icon(
              LineIcons.search,
              size: 20,
              semanticLabel: 'Choose the version'.i18n,
            ),
            onPressed: () => chooseVersion(context, track),
          )
        else
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            padding: EdgeInsets.zero,
            icon: Icon(
              isLoved ? LineIcons.heart_fill : LineIcons.heart,
              size: 21,
              color: isLoved ? AlchemyColors.gold : palette.secondaryText,
              semanticLabel: isLoved ? 'Unlove'.i18n : 'Love'.i18n,
            ),
            onPressed: () => musicLibrary.loveTrack(track, !isLoved),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final Track track = _track;
    // From the playlists of YouTube Music, only the address is known at first
    final String title = track.title ?? '';
    return Opacity(
      // Still readable: it shows what the album or the playlist is made of
      opacity: isPlayable ? 1 : isMissing ? 0.6 : 0.42,
      child: Stack(
        children: [
          MediaRow(
            image: track.image,
            title: title.isEmpty && Waiting.owns(track.id) ? '…' : title,
            titleColor: playing == PlayingState.NONE
                ? null
                : Theme.of(context).primaryColor,
            subtitle: [
              track.artistString ?? '',
              if (isMissing) 'not found'.i18n,
              if (isReplaced) 'other version'.i18n,
            ].where((s) => s.isNotEmpty).join(', '),
            badges: [
              if (isReplaced) const OtherVersionIcon(),
              if (PhoneLibrary.owns(track.id)) ...[
                if (widget.showOrigin) const PhoneIcon(),
              ] else if (isOnDevice)
                const DownloadedIcon(),
              if (track.explicit ?? false)
                Icon(
                  LineIcons.explicit,
                  size: 15,
                  color: AlchemyPalette.of(context).secondaryText,
                  semanticLabel: 'Explicit'.i18n,
                ),
            ],
            padding: widget.padding,
            onTap: isPlayable
                ? widget.onTap
                : isMissing
                    ? () => chooseVersion(context, track)
                    : () => tellNotPlayable(track.id),
            onHold: widget.holdOpensMenu ? _openMenu : null,
            trailing: widget.trailing ?? _end(track),
          ),
          if (progress != null)
            Positioned(
              left: pageMargin + 64,
              right: pageMargin,
              bottom: 0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(1),
                child: LinearProgressIndicator(
                  value: progress == 0 ? null : progress,
                  minHeight: 2,
                  backgroundColor: AlchemyPalette.of(context).raised,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Number of tracks of an album or a playlist, and how many can be played now.
String describeTracks(int? total, List<Track>? tracks) {
  final int count = total ?? tracks?.length ?? 0;
  if (count == 0) return '';
  final int here = musicLibrary.countOnDevice(tracks);
  return network.isOffline && here > 0 && here < count
      ? '%a of %b tracks'
          .i18n
          .replaceFirst('%a', '$here')
          .replaceFirst('%b', '$count')
      : '$count ${(count == 1 ? 'Track'.i18nOr('Tracks') : 'Tracks'.i18n).toLowerCase()}';
}

class AlbumTile extends StatelessWidget {
  final Album album;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final Widget? trailing;

  /// In the library, where it is the main content
  final bool isLarge;
  final EdgeInsetsGeometry? padding;

  const AlbumTile(this.album,
      {super.key,
      this.onTap,
      this.onHold,
      this.trailing,
      this.padding,
      this.isLarge = false});

  @override
  Widget build(BuildContext context) => Awaited(album, builder: _build);

  Widget _build(BuildContext context, Album album) => ListenableBuilder(
        listenable: offlineLibrary,
        builder: (context, _) => MediaRow(
          size: isLarge ? 56 : 48,
          height: isLarge ? 72 : 66,
          image: album.image,
          title: album.title ?? '',
          subtitle: [
            album.artistString,
            if (isLarge && (album.releaseDate?.length ?? 0) >= 4)
              album.releaseDate!.substring(0, 4),
            if (network.isOffline) describeTracks(null, album.tracks),
          ].where((s) => s?.isNotEmpty ?? false).join(', '),
          badges: [
            if (offlineLibrary.hasAlbum(album.id)) const DownloadedIcon(),
          ],
          padding: padding,
          trailing: trailing,
          onTap: onTap ?? () => openItem(context, album),
          onHold: onHold ??
              () => MenuSheet().defaultAlbumMenu(album, context: context),
        ),
      );
}

class PlaylistTile extends StatelessWidget {
  final Playlist playlist;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final Widget? trailing;

  /// In the library, where it is the main content
  final bool isLarge;
  final EdgeInsetsGeometry? padding;

  const PlaylistTile(this.playlist,
      {super.key,
      this.onHold,
      this.onTap,
      this.trailing,
      this.padding,
      this.isLarge = false});

  String get _subtitle {
    final String owner = playlist.user?.name ?? '';
    return [
      describeTracks(playlist.trackCount, playlist.tracks),
      owner,
    ].where((s) => s.isNotEmpty).join(', ');
  }

  @override
  Widget build(BuildContext context) => CoverOf(playlist, builder: _build);

  Widget _build(BuildContext context, ImageDetails? image) => ListenableBuilder(
        listenable: offlineLibrary,
        builder: (context, _) => MediaRow(
          size: isLarge ? 56 : 48,
          height: isLarge ? 72 : 66,
          image: image,
          cover: MadeLists.owns(playlist.id)
              ? MadeCover(playlist.id!, size: isLarge ? 56 : 48)
              : null,
          title: playlist.title ?? '',
          subtitle: _subtitle,
          badges: [
            if (PhoneLibrary.owns(playlist.id))
              const PhoneIcon()
            else if (offlineLibrary.hasPlaylist(playlist.id))
              const DownloadedIcon(),
          ],
          padding: padding,
          trailing: trailing,
          onTap: onTap ?? () => openItem(context, playlist),
          onHold: onHold ??
              () => MenuSheet().defaultPlaylistMenu(playlist, context: context),
        ),
      );
}

/// The cover of a playlist of the user comes from its tracks, which may all still
/// have to be found: the first one is enough to begin with.
class CoverOf extends StatelessWidget {
  final Playlist playlist;
  final Widget Function(BuildContext context, ImageDetails? image) builder;
  const CoverOf(this.playlist, {required this.builder, super.key});

  @override
  Widget build(BuildContext context) {
    final Track? first =
        playlist.image?.full == null ? playlist.tracks?.firstOrNull : null;
    return first == null
        ? builder(context, playlist.image)
        : Awaited(first, builder: (context, track) => builder(context, track.image));
  }
}

class ArtistHorizontalTile extends StatelessWidget {
  final Artist artist;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final Widget? trailing;

  /// In the library, where it is the main content
  final bool isLarge;
  final EdgeInsetsGeometry? padding;

  const ArtistHorizontalTile(this.artist,
      {super.key,
      this.onHold,
      this.onTap,
      this.trailing,
      this.padding,
      this.isLarge = false});

  @override
  Widget build(BuildContext context) => Awaited(artist, builder: _build);

  Widget _build(BuildContext context, Artist artist) => MediaRow(
        size: isLarge ? 56 : 48,
        height: isLarge ? 72 : 66,
        image: artist.image,
        isRound: true,
        title: artist.name ?? '',
        subtitle: 'Artist'.i18n,
        padding: padding,
        trailing: trailing,
        onTap: onTap ?? () => openItem(context, artist),
        onHold: onHold ??
            () => MenuSheet().defaultArtistMenu(artist, context: context),
      );
}

class ShowTile extends StatelessWidget {
  final Show show;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final EdgeInsetsGeometry? padding;
  final Widget? trailing;

  /// In the library, where it is the main content
  final bool isLarge;

  const ShowTile(this.show,
      {super.key,
      this.onTap,
      this.onHold,
      this.padding,
      this.trailing,
      this.isLarge = false});

  @override
  Widget build(BuildContext context) => Awaited(show, builder: _build);

  Widget _build(BuildContext context, Show show) => MediaRow(
        size: isLarge ? 56 : 48,
        height: isLarge ? 72 : 66,
        image: show.image,
        title: show.name ?? '',
        subtitle: (show.authors ?? '').isEmpty ? show.description : show.authors,
        padding: padding,
        trailing: trailing,
        onTap: onTap ?? () => openItem(context, show),
        onHold: onHold ?? () => MenuSheet().showMenu(show, context: context),
      );
}

class ShowEpisodeTile extends StatefulWidget {
  final ShowEpisode episode;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final Widget? trailing;
  final Show? show;

  /// Away from its page: tells which podcast it is from, and leads there
  final bool namesShow;
  final EdgeInsetsGeometry? padding;

  const ShowEpisodeTile(
    this.episode, {
    super.key,
    this.onTap,
    this.onHold,
    this.trailing,
    this.show,
    this.namesShow = false,
    this.padding,
  });

  @override
  State<ShowEpisodeTile> createState() => _ShowEpisodeTileState();
}

class _ShowEpisodeTileState extends State<ShowEpisodeTile> with LiveTrack {
  @override
  String? get liveId => widget.episode.id;

  void _openDetails() {
    final ShowEpisode episode = widget.episode;
    showAlchemySheet<void>(
      context,
      header: SheetHeader(
        image: episode.image,
        title: episode.title ?? '',
        subtitle: _details,
      ),
      children: (context) => [
        if (episode.description?.isNotEmpty ?? false)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: Text(
              episode.description!,
              style: const TextStyle(height: 1.45),
            ),
          ),
        if (episodeProgress.startOf(episode.id) > Duration.zero &&
            isPlayable &&
            widget.onTap != null)
          GroupRow(
            icon: LineIcons.replay,
            title: 'Start from the beginning'.i18n,
            onTap: () {
              Navigator.of(context).pop();
              if (playing != PlayingState.NONE) {
                final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
                player.seek(Duration.zero);
                player.play();
              } else {
                episodeProgress.restart(episode.id!);
                widget.onTap!();
              }
            },
          ),
        GroupRow(
          icon: isOnDevice ? LineIcons.trash : LineIcons.download,
          title:
              isOnDevice ? 'Remove from the device'.i18n : 'Download'.i18n,
          onTap: () {
            Navigator.of(context).pop();
            _toggleDownload();
          },
        ),
        if (widget.namesShow && widget.show != null)
          GroupRow(
            icon: LineIcons.podcast,
            title: 'Go to the podcast'.i18n,
            onTap: () {
              Navigator.of(context).pop();
              openItem(this.context, widget.show);
            },
          ),
        GroupRow(
          icon: LineIcons.share,
          title: 'Share'.i18n,
          onTap: () => SharePlus.instance
              .share(ShareParams(text: linkTo(episode))),
        ),
      ],
    );
  }

  String get _details => [
        _length,
        widget.episode.publishedDate,
        if (widget.namesShow) widget.show?.name,
      ].where((s) => s?.isNotEmpty ?? false).join(', ');

  /// What is left to listen to matters more than the length once it is started
  String get _length {
    final Listened? listened = episodeProgress.of(widget.episode.id);
    if (listened == null) return formatLength(widget.episode.duration);
    if (listened.isDone) return 'Listened to'.i18n;
    if (listened.left <= Duration.zero) return formatLength(widget.episode.duration);
    final Duration left =
        Duration(minutes: (listened.left.inSeconds / 60).ceil());
    return '%s left'.i18n.replaceFirst('%s', formatLength(left));
  }

  Future<void> _toggleDownload() async {
    if (isOnDevice) {
      await offlineLibrary.removeEpisodes([widget.episode.id!]);
    } else {
      MenuSheet().showDownloadStartedToast();
      await downloadManager.addOfflineEpisode(widget.episode,
          show: widget.show);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: episodeProgress,
        builder: (context, _) => Stack(
          children: [
            _row(),
            if (episodeProgress.of(widget.episode.id)
                case Listened(isDone: false, :final double fraction))
              PositionedDirectional(
                start: pageMargin + 61,
                end: pageMargin + 38,
                bottom: 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(1.5),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 3,
                    backgroundColor: AlchemyPalette.of(context).raised,
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _row() => Opacity(
        opacity: isPlayable ? 1 : 0.42,
        child: MediaRow(
          image: widget.episode.image ?? widget.show?.image,
          title: widget.episode.title ?? '',
          titleColor: playing == PlayingState.NONE
              ? null
              : Theme.of(context).primaryColor,
          subtitle: _details,
          badges: [if (isOnDevice) const DownloadedIcon()],
          padding: widget.padding,
          onTap: isPlayable ? widget.onTap : tellNotDownloaded,
          onHold: widget.onHold ?? _openDetails,
          trailing: widget.trailing ??
              (progress != null
                  ? Padding(
                      padding: const EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          value: progress == 0 ? null : progress,
                          strokeWidth: 2.5,
                        ),
                      ),
                    )
                  : RowMenuButton(_openDetails)),
        ),
      );
}

/// Top of a bottom sheet: what it is about.
class SheetHeader extends StatelessWidget {
  final ImageDetails? image;
  final String title;
  final String? subtitle;
  final bool isRound;
  final Widget? trailing;
  const SheetHeader({
    required this.image,
    required this.title,
    this.subtitle,
    this.isRound = false,
    this.trailing,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 12, 12),
        child: Row(
          children: [
            Cover(image, size: 60, isRound: isRound),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle?.isNotEmpty ?? false)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: AlchemyPalette.of(context).secondaryText,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

// ---- Cards, for horizontal lists and grids ----

class MediaCard extends StatelessWidget {
  final ImageDetails? image;

  /// Takes the place of the image
  final Widget? cover;
  final String title;

  /// Episodes have long ones
  final int titleLines;
  final String? subtitle;
  final bool isRound;
  final double size;
  final VoidCallback? onTap;
  final VoidCallback? onHold;

  const MediaCard({
    required this.image,
    this.cover,
    required this.title,
    this.titleLines = 1,
    this.subtitle,
    this.isRound = false,
    this.size = 136,
    this.onTap,
    this.onHold,
    super.key,
  });

  /// Height of a row of cards of this [size]
  static double heightFor(double size,
          {bool hasSubtitle = true, int titleLines = 1}) =>
      size + (hasSubtitle ? 60 : 40) + (titleLines - 1) * 18;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(Cover.radiusFor(size)),
        onTap: onTap,
        onLongPress: onHold,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: SizedBox(
            width: size,
            child: Column(
              crossAxisAlignment: isRound
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                cover ?? Cover(image, size: size, isRound: isRound),
                const SizedBox(height: 9),
                Text(
                  title,
                  maxLines: titleLines,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: size >= 180 ? 16 : 14.5,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle?.isNotEmpty ?? false)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.2,
                        color: AlchemyPalette.of(context).secondaryText,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// Cards side by side. Only builds the visible ones.
class CardList extends StatelessWidget {
  final int count;
  final double size;
  final bool hasSubtitle;
  final int titleLines;
  final Widget Function(BuildContext context, int index) builder;
  const CardList({
    required this.count,
    required this.builder,
    this.size = 136,
    this.hasSubtitle = true,
    this.titleLines = 1,
    super.key,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.textScalerOf(context)
                .scale(MediaCard.heightFor(size,
                        hasSubtitle: hasSubtitle, titleLines: titleLines) -
                    size) +
            size,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: pageMargin - 5),
          itemCount: count,
          itemBuilder: builder,
        ),
      );
}

class AlbumCard extends StatelessWidget {
  final Album album;
  final double size;
  const AlbumCard(this.album, {this.size = 136, super.key});

  @override
  Widget build(BuildContext context) => Awaited(album, builder: _build);

  Widget _build(BuildContext context, Album album) => MediaCard(
        image: album.image,
        title: album.title ?? '',
        subtitle: album.artistString,
        size: size,
        onTap: () => openItem(context, album),
        onHold: () => MenuSheet().defaultAlbumMenu(album, context: context),
      );
}

class PlaylistCard extends StatelessWidget {
  final Playlist playlist;
  final double size;
  final VoidCallback? onTap;
  const PlaylistCard(this.playlist, {this.size = 136, this.onTap, super.key});

  @override
  Widget build(BuildContext context) => CoverOf(playlist, builder: _build);

  Widget _build(BuildContext context, ImageDetails? image) => MediaCard(
        image: image,
        cover: MadeLists.owns(playlist.id)
            ? MadeCover(playlist.id!, size: size)
            : null,
        title: playlist.title ?? '',
        subtitle: [
          describeTracks(playlist.trackCount, playlist.tracks),
          if (size >= 180) formatLength(playlist.duration),
        ].where((s) => s.isNotEmpty).join(', '),
        size: size,
        onTap: onTap ?? () => openItem(context, playlist),
        onHold: () =>
            MenuSheet().defaultPlaylistMenu(playlist, context: context),
      );
}

class ArtistCard extends StatelessWidget {
  final Artist artist;
  final double size;
  const ArtistCard(this.artist, {this.size = 136, super.key});

  @override
  Widget build(BuildContext context) => Awaited(artist, builder: _build);

  Widget _build(BuildContext context, Artist artist) => MediaCard(
        image: artist.image,
        title: artist.name ?? '',
        isRound: true,
        size: size,
        onTap: () => openItem(context, artist),
        onHold: () => MenuSheet().defaultArtistMenu(artist, context: context),
      );
}

class ShowCard extends StatelessWidget {
  final Show show;
  final double size;
  const ShowCard(this.show, {this.size = 136, super.key});

  @override
  Widget build(BuildContext context) => Awaited(show, builder: _build);

  Widget _build(BuildContext context, Show show) => MediaCard(
        image: show.image,
        title: show.name ?? '',
        subtitle: show.authors,
        size: size,
        onTap: () => openItem(context, show),
        onHold: () => MenuSheet().showMenu(show, context: context),
      );
}

class MixCard extends StatelessWidget {
  final Mix mix;
  final VoidCallback? onTap;
  final double size;
  const MixCard(this.mix, {super.key, this.onTap, this.size = 136});

  @override
  Widget build(BuildContext context) {
    // The track it starts from may still have to be found
    final String? seed =
        mix.image?.full == null ? Catalog.waitingSeedOf(mix.id) : null;
    return seed == null
        ? _build(context, mix.image)
        : Awaited(
            Track(id: seed),
            builder: (context, track) => _build(context, track.image),
          );
  }

  Widget _build(BuildContext context, ImageDetails? image) => MediaCard(
        image: image,
        title: mix.title ?? '',
        subtitle: mix.subtitle,
        size: size,
        onTap: onTap,
      );
}

/// Colored tile of a genre or a mood.
class ChannelTile extends StatelessWidget {
  final Channel channel;
  final VoidCallback? onTap;

  /// Fills its cell of a grid when null
  final double? width;
  const ChannelTile(this.channel, {super.key, this.onTap, this.width = 172});

  static const double height = 96;

  @override
  Widget build(BuildContext context) {
    final Color color =
        channel.backgroundColor ?? AlchemyPalette.of(context).surface;
    final Color text = color.computeLuminance() > 0.32
        ? Color.lerp(color, AlchemyColors.night, 0.82)!
        : Colors.white;
    return Material(
      color: color,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              if (channel.backgroundImage != null)
                PositionedDirectional(
                  end: -12,
                  bottom: -14,
                  child: ClipOval(
                    child: CachedImage(
                      url: channel.backgroundImage?.thumb ?? '',
                      width: 74,
                      height: 74,
                    ),
                  ),
                ),
              PositionedDirectional(
                start: 15,
                end: 15,
                top: 13,
                child: Text(
                  channel.title ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
