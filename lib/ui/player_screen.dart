import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:alchemy/fonts/line_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:get_it/get_it.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logging/logging.dart';
import 'package:rxdart/rxdart.dart';
import 'package:share_plus/share_plus.dart';

import '../api/definitions.dart';
import '../api/download.dart';
import '../api/library_finder.dart';
import '../api/music_library.dart';
import '../api/music_links.dart';
import '../api/phone_library.dart';
import '../service/audio_service.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/data_use.dart';
import 'cached_image.dart';
import 'components.dart';
import 'elements.dart';
import 'episode_notes.dart';
import 'expandable_player.dart';
import 'liquid.dart';
import 'lyrics.dart';
import 'menu.dart';
import 'refused.dart';
import 'scrolling_text.dart';
import 'settings/quality_settings.dart';
import 'speed_sheet.dart';
import 'theme.dart';
import 'tiles.dart';
import 'waiting_cover.dart';

/// Cover of a track, at the size of the full screen player. The music does not
/// wait for it: something else takes its place until it is there, and never the
/// cover of another track for long.
class PlayerCover extends StatefulWidget {
  const PlayerCover(this.item,
      {required this.size, this.isAhead = false, this.onShown, super.key});

  static const double radius = 40;

  final MediaItem? item;
  final double size;

  /// Next to the one that plays. Its small picture is enough for now, unless the
  /// large one was already read: the music comes first.
  final bool isAhead;

  /// It can be long after the track has started
  final VoidCallback? onShown;

  static String _addressOf(MediaItem? item) => item?.artUri?.toString() ?? '';

  /// The one of the lists, which is often in memory already. The colors of the
  /// player come from it too.
  static String thumbnailOf(MediaItem? item) =>
      dataUse.cover(item?.extras?['thumb'] ?? _addressOf(item), 140);

  /// Reads the cover of a track before its turn.
  static Future<void> fetch(MediaItem item) async {
    await imagesDatabase.fetch(thumbnailOf(item));
    if (dataUse.level == DataSaving.most) return;
    await imagesDatabase.fetch(_largeOf(item));
  }

  static String _largeOf(MediaItem? item) => dataUse.cover(_addressOf(item));

  @override
  State<PlayerCover> createState() => _PlayerCoverState();
}

class _PlayerCoverState extends State<PlayerCover> {
  static const Duration _fade = Duration(milliseconds: 180);

  /// The cover that was there before. It only leaves if the new one is late:
  /// most are there in the meantime, and nothing blinks.
  String? _former;
  bool _isLate = false;
  Timer? _patience;

  /// Nothing shows under the cover any more
  bool _isShown = false;

  bool _isLargeWanted = false;
  Timer? _later;

  @override
  void initState() {
    super.initState();
    _wantLarge();
  }

  void _wantLarge() {
    _later?.cancel();
    _isLargeWanted = !widget.isAhead;
    if (_isLargeWanted) return;
    final String url = PlayerCover._largeOf(widget.item);
    void want() {
      if (!mounted || _isLargeWanted) return;
      if (url != PlayerCover._largeOf(widget.item)) return;
      setState(() => _isLargeWanted = true);
    }

    imagesDatabase.isRead(url).then((isRead) {
      if (isRead) want();
    });
    if (dataUse.level != DataSaving.most) {
      _later = Timer(const Duration(seconds: 5), want);
    }
  }

  @override
  void didUpdateWidget(PlayerCover old) {
    super.didUpdateWidget(old);
    if (old.isAhead != widget.isAhead ||
        PlayerCover._largeOf(old.item) != PlayerCover._largeOf(widget.item)) {
      _wantLarge();
    }
    final String before = PlayerCover.thumbnailOf(old.item);
    if (before == PlayerCover.thumbnailOf(widget.item)) return;
    if (_isShown) {
      _former = before;
      _isLate = false;
      _patience?.cancel();
      _patience = Timer(const Duration(milliseconds: 300), () {
        if (!_isShown) setState(() => _isLate = true);
      });
    }
    _isShown = false;
  }

  @override
  void dispose() {
    _patience?.cancel();
    _later?.cancel();
    super.dispose();
  }

  void _onShown(String thumbnail) {
    if (!mounted || _isShown) return;
    if (thumbnail != PlayerCover.thumbnailOf(widget.item)) return;
    setState(() => _isShown = true);
    widget.onShown?.call();
  }

  @override
  Widget build(BuildContext context) {
    final String thumbnail = PlayerCover.thumbnailOf(widget.item);
    final String url = PlayerCover._largeOf(widget.item);
    final int pixels = min(1000,
        (widget.size * MediaQuery.devicePixelRatioOf(context)).round());

    Widget fadeIn(
        BuildContext context, Widget child, int? frame, bool isImmediate) {
      if (isImmediate) {
        if (!_isShown) {
          WidgetsBinding.instance
              .addPostFrameCallback((_) => _onShown(thumbnail));
        }
        return child;
      }
      return AnimatedOpacity(
        opacity: frame == null ? 0 : 1,
        duration: _fade,
        onEnd: () => _onShown(thumbnail),
        child: child,
      );
    }

    return Retried(
      id: thumbnail,
      builder: (context, attempt, isOver, onFailed) {
        Widget missing(BuildContext context, Object error, StackTrace? _) {
          onFailed(error);
          return const SizedBox.shrink();
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            // Stays under the cover: a picture can leave the memory
            WaitingCover(
              key: ValueKey(thumbnail),
              isMoving: !_isShown && !isOver,
            ),
            if (_former case final String former)
              AnimatedOpacity(
                key: const ValueKey('former'),
                opacity: _isLate ? 0 : 1,
                duration: _isLate ? _fade : Duration.zero,
                child: Image(
                  image: _small(former),
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox.shrink(),
                ),
              ),
            // Each has its key: a picture would show the former one until it is
            // there otherwise
            Image(
              key: ValueKey(('small', thumbnail, attempt)),
              image: _small(thumbnail),
              fit: BoxFit.cover,
              frameBuilder: fadeIn,
              errorBuilder: missing,
            ),
            if (_isLargeWanted)
              Image(
                key: ValueKey(('large', url, attempt)),
                image: ResizeImage(imagesDatabase.getProvider(url),
                    width: pixels),
                fit: BoxFit.cover,
                frameBuilder: fadeIn,
                // Drawn eight times smaller in the mini bar: needs mipmaps
                filterQuality: FilterQuality.medium,
                errorBuilder: missing,
              ),
          ],
        );
      },
    );
  }

  /// Decoded as in the lists
  static ImageProvider _small(String url) =>
      ResizeImage(imagesDatabase.getProvider(url), width: 140);
}

/// Opens the menu of the playing track or episode.
void openPlayingMenu(BuildContext context, {VoidCallback? onNavigate}) {
  final MediaItem? item = GetIt.I<AudioPlayerHandler>().mediaItem.value;
  if (item == null) return;
  final MenuSheet menu = MenuSheet(navigateCallback: onNavigate);
  _openMenuOf(context, item, menu,
      options: [
        menu.sleepTimer(context),
        menu.sound(context),
        menu.wakelock(context),
      ]);
}

void _openEpisode(BuildContext context, MediaItem item,
        {required VoidCallback onNavigate, VoidCallback? onPlay}) =>
    showEpisodeDetails(
      context,
      ShowEpisode.fromMediaItem(item),
      Show.fromJson(jsonDecode(item.extras!['show'] as String)),
      onPlay: onPlay,
      onNavigate: onNavigate,
    );

/// The menu of a track or of an episode, whatever is in the queue.
void _openMenuOf(BuildContext context, MediaItem item, MenuSheet menu,
    {List<Widget> options = const []}) {
  final String? show = item.extras?['show'];
  if (show == null) {
    menu.defaultTrackMenu(
      Track.fromMediaItem(item),
      context: context,
      options: options,
    );
  } else {
    menu.defaultShowEpisodeMenu(
      Show.fromJson(jsonDecode(show)),
      ShowEpisode.fromMediaItem(item),
      context: context,
      options: options,
    );
  }
}

class PlayerTopBar extends StatelessWidget {
  final VoidCallback onClose;
  const PlayerTopBar({required this.onClose, super.key});

  static String _origin(String? source) => switch (source) {
        'album' => _from('Playing from the album'),
        'playlist' => _from('Playing from the playlist'),
        'topTracks' => _from('Playing from the artist'),
        'show' => _from('Playing from the podcast'),
        _ => _from('Playing from:'),
      };

  static String _from(String text) =>
      text.i18nOr('Playing from:').replaceAll(':', '').trim();

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    return Row(
      children: [
        IconButton(
          icon: Icon(
            LineIcons.chevron_bottom,
            semanticLabel: 'Close the player'.i18n,
          ),
          iconSize: 26,
          onPressed: onClose,
        ),
        Expanded(
          child: StreamBuilder<MediaItem?>(
            stream: audioHandler.mediaItem,
            builder: (context, _) => Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _origin(audioHandler.queueSource?.source),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: PlayerColors.of(context).soft,
                  ),
                ),
                Text(
                  audioHandler.queueSource?.text ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          icon: Icon(
            LineIcons.more_horizontal,
            semanticLabel: 'Options'.i18n,
          ),
          iconSize: 24,
          // The page opened from the menu is behind the player
          onPressed: () =>
              openPlayingMenu(context, onNavigate: playerSheet.close),
        ),
      ],
    );
  }
}

/// Everything under the cover.
class PlayerControls extends StatelessWidget {
  final PlaybackClock clock;
  const PlayerControls({required this.clock, super.key});

  /// Below this height, everything is scaled down instead of overflowing
  static const double _minHeight = 268;

  /// Between the edge of the buttons at the ends and the rest
  static const double sideMargin = 12;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final double height = constraints.maxHeight;
          if (height >= _minHeight) return _buildContent(context);
          return FittedBox(
            child: SizedBox(
              width: constraints.maxWidth * _minHeight / height,
              height: _minHeight,
              child: _buildContent(context),
            ),
          );
        },
      );

  Widget _buildContent(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    // The buttons at the ends have their own margin: they go further out than
    // the rest, for their signs to be lined up with it
    Widget inset(Widget child) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: sideMargin),
          child: child,
        );
    return Column(
      children: [
        inset(StreamBuilder<MediaItem?>(
          stream: audioHandler.mediaItem,
          builder: (context, _) {
            final MediaItem? item = audioHandler.mediaItem.value;
            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Never cut: the ones of podcasts are long. The height
                      // stays the same from one to the next
                      SizedBox(
                        height: MediaQuery.textScalerOf(context).scale(30),
                        child: Align(
                          alignment: AlignmentDirectional.bottomStart,
                          child: ScrollingText(
                            item?.displayTitle ?? item?.title ?? '',
                            style: displayStyle(23),
                            smallest: 19,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              item?.displaySubtitle ?? item?.artist ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                                color: PlayerColors.of(context).soft,
                              ),
                            ),
                          ),
                          if (item != null)
                            OtherVersionPill(
                              waiting.idNow(item.id) ?? item.id,
                              onNavigate: playerSheet.close,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (item != null && item.extras?['show'] == null)
                  Transform.translate(
                    offset: const Offset(10, 0),
                    child: FavoriteButton(
                      Track.fromMediaItem(item),
                      key: ValueKey('favorite_${item.id}'),
                      size: 30,
                    ),
                  ),
                // Where the heart of a track is
                if (item != null && item.extras?['show'] != null)
                  Transform.translate(
                    offset: const Offset(10, 0),
                    child: IconButton(
                      icon: Icon(
                        LineIcons.information,
                        semanticLabel: 'About this episode'.i18n,
                      ),
                      iconSize: 28,
                      onPressed: () => _openEpisode(
                        context,
                        item,
                        onNavigate: playerSheet.close,
                      ),
                    ),
                  ),
              ],
            );
          },
        )),
        const Spacer(flex: 2),
        inset(SeekBar(clock: clock)),
        const Spacer(flex: 2),
        const PlaybackControls(),
        const Spacer(flex: 7),
        inset(StreamBuilder<MediaItem?>(
          stream: audioHandler.mediaItem,
          builder: (context, _) {
            final MediaItem? item = audioHandler.mediaItem.value;
            return Row(
              children: [
                Expanded(
                  child: item == null
                      ? const SizedBox(height: 50)
                      // Nobody writes the lyrics of a podcast
                      : AudioPlayerHandler.isPodcast(item)
                          ? const SpeedButton()
                          : LyricsButton(item,
                              key: ValueKey('lyrics_${item.id}')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PlayerPillButton(
                    icon: LineIcons.queue,
                    label: 'Up next'.i18nOr('Queue'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (context) => const QueueScreen()),
                    ),
                  ),
                ),
              ],
            );
          },
        )),
      ],
    );
  }
}

class PlayerPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const PlayerPillButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 50,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white54,
            backgroundColor: PlayerColors.of(context).button,
            disabledBackgroundColor:
                PlayerColors.of(context).button.withValues(alpha: 0.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(17),
            ),
            textStyle: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
}

/// Heart of a track: turns to gold once loved.
class FavoriteButton extends StatefulWidget {
  final Track track;
  final double size;
  const FavoriteButton(this.track, {this.size = 24, super.key});

  @override
  State<FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<FavoriteButton> {
  bool get _isLoved => musicLibrary.isTrackLoved(widget.track);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        // Also loved from the notification, the car or a widget
        listenable: musicLibrary,
        builder: (context, _) => _button(_isLoved),
      );

  Widget _button(bool isLoved) => IconButton(
        iconSize: widget.size,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutBack,
          transitionBuilder: (child, animation) =>
              ScaleTransition(scale: animation, child: child),
          child: Icon(
            isLoved ? LineIcons.heart_fill : LineIcons.heart,
            key: ValueKey(isLoved),
            color: isLoved ? AlchemyColors.gold : null,
            semanticLabel: isLoved ? 'Unlove'.i18n : 'Love'.i18n,
          ),
        ),
        onPressed: () => musicLibrary.loveTrack(widget.track, !isLoved),
      );
}

class PrevNextButton extends StatelessWidget {
  final double size;
  final bool prev;

  const PrevNextButton(this.size, {super.key, this.prev = false});

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    return StreamBuilder<QueueState>(
      stream: audioHandler.queueStateStream,
      builder: (context, snapshot) {
        final QueueState? state = snapshot.data;
        final bool isEnabled =
            (prev ? state?.hasPrevious : state?.hasNext) ?? false;
        return IconButton(
          color: Colors.white,
          disabledColor: Colors.white38,
          iconSize: size,
          icon: Icon(
            prev ? LineIcons.skip_back : LineIcons.skip_next_fill,
            semanticLabel: prev ? 'Play previous'.i18n : 'Play next'.i18n,
          ),
          onPressed: !isEnabled
              ? null
              : prev
                  ? audioHandler.skipToPrevious
                  : audioHandler.skipToNext,
        );
      },
    );
  }
}

class PlayPauseButton extends StatefulWidget {
  final double size;

  /// White disc behind the icon
  final bool filled;

  const PlayPauseButton(this.size, {this.filled = false, super.key});

  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton> {
  double get size => widget.size;
  bool get filled => widget.filled;

  final Stream<(bool, bool)> _states = Rx.combineLatest2(
    GetIt.I<AudioPlayerHandler>()
        .playbackState
        .map((state) => state.playing)
        .distinct(),
    GetIt.I<AudioPlayerHandler>().isWaiting,
    (bool isPlaying, bool isWaiting) => (isPlaying, isWaiting),
  );

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    final Color color =
        filled ? PlayerColors.of(context).button : Colors.white;
    final double extent = filled ? 78 : 48;
    return StreamBuilder<(bool, bool)>(
      stream: _states,
      builder: (context, snapshot) {
        final (bool isPlaying, bool isWaiting) =
            snapshot.data ?? (audioHandler.playbackState.value.playing, false);
        final Widget icon = AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.7, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: isWaiting
              ? SizedBox.square(
                  key: const ValueKey('loading'),
                  dimension: size * 0.8,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: color,
                  ),
                )
              : Icon(
                  isPlaying
                      ? LineIcons.pause
                      : LineIcons.play,
                  key: ValueKey(isPlaying),
                  color: color,
                  size: size,
                  semanticLabel: isPlaying ? 'Pause'.i18n : 'Play'.i18n,
                ),
        );
        return SizedBox.square(
          dimension: extent,
          child: Material(
            color: filled ? Colors.white : Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: isPlaying ? audioHandler.pause : audioHandler.play,
              child: Center(child: icon),
            ),
          ),
        );
      },
    );
  }
}

/// 10 seconds back or forward, for what is spoken.
class JumpButton extends StatelessWidget {
  final double size;
  final bool isForward;
  const JumpButton(this.size, {this.isForward = false, super.key});

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    return IconButton(
      color: Colors.white,
      iconSize: size,
      icon: Icon(
        isForward ? LineIcons.forward_10 : LineIcons.back_10,
        semanticLabel:
            isForward ? 'Forward 10 seconds'.i18n : 'Back 10 seconds'.i18n,
      ),
      onPressed: isForward ? audioHandler.fastForward : audioHandler.rewind,
    );
  }
}

class PlaybackControls extends StatelessWidget {
  const PlaybackControls({super.key});

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    return StreamBuilder<bool>(
      stream: audioHandler.mediaItem
          .map((item) => item != null && AudioPlayerHandler.isPodcast(item))
          .distinct(),
      builder: (context, isEpisode) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: isEpisode.data ?? false
            // Neither shuffled nor repeated: these places are for the episodes
            ? const [
                PrevNextButton(26, prev: true),
                JumpButton(36),
                PlayPauseButton(34, filled: true),
                JumpButton(36, isForward: true),
                PrevNextButton(26),
              ]
            : [
                StreamBuilder<QueueState>(
                  stream: audioHandler.queueStateStream,
                  builder: (context, snapshot) {
                    final bool isShuffled = snapshot.data?.shuffleMode ==
                        AudioServiceShuffleMode.all;
                    return IconButton(
                      iconSize: 24,
                      color: PlayerColors.of(context).soft,
                      icon: Icon(
                        isShuffled
                            ? LineIcons.shuffle_active
                            : LineIcons.shuffle,
                        semanticLabel: 'Shuffle'.i18n,
                      ),
                      onPressed: audioHandler.toggleShuffle,
                    );
                  },
                ),
                const PrevNextButton(30, prev: true),
                const PlayPauseButton(34, filled: true),
                const PrevNextButton(30),
                const RepeatButton(24),
              ],
      ),
    );
  }
}

class RepeatButton extends StatefulWidget {
  final double iconSize;
  const RepeatButton(this.iconSize, {super.key});

  @override
  State<RepeatButton> createState() => _RepeatButtonState();
}

class _RepeatButtonState extends State<RepeatButton> {
  @override
  Widget build(BuildContext context) {
    final (IconData icon, String label) =
        switch (GetIt.I<AudioPlayerHandler>().getLoopMode()) {
      LoopMode.off => (LineIcons.repeat, 'Repeat off'),
      LoopMode.all => (LineIcons.repeat_active, 'Repeat'),
      LoopMode.one => (LineIcons.repeat_one, 'Repeat one'),
    };
    return IconButton(
      iconSize: widget.iconSize,
      color: PlayerColors.of(context).soft,
      icon: Icon(icon, semanticLabel: label.i18n),
      onPressed: () async {
        await GetIt.I<AudioPlayerHandler>().changeRepeat();
        if (mounted) setState(() {});
      },
    );
  }
}

class SeekBar extends StatefulWidget {
  final PlaybackClock clock;
  const SeekBar({required this.clock, super.key});

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  bool _isDragging = false;

  void _scrubTo(Offset position, double width) {
    const double knob = RipplePainter.knobRadius;
    widget.clock.scrub((position.dx - knob) / (width - knob * 2));
  }

  void _drop() {
    setState(() => _isDragging = false);
    widget.clock.commitScrub();
  }

  void _seekBy(int seconds) {
    final int target = widget.clock.seconds.value + seconds;
    GetIt.I<AudioPlayerHandler>().seek(
      Duration(seconds: target.clamp(0, widget.clock.duration.inSeconds)),
    );
  }

  static String _format(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final TextStyle labelStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: PlayerColors.of(context).soft,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          final double width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              _scrubTo(details.localPosition, width);
              widget.clock.commitScrub();
            },
            onHorizontalDragStart: (details) {
              setState(() => _isDragging = true);
              _scrubTo(details.localPosition, width);
            },
            onHorizontalDragUpdate: (details) =>
                _scrubTo(details.localPosition, width),
            onHorizontalDragEnd: (_) => _drop(),
            onHorizontalDragCancel: () {
              if (_isDragging) _drop();
            },
            child: RepaintBoundary(
              child: CustomPaint(
                painter: RipplePainter(
                  clock: widget.clock,
                  isDragging: _isDragging,
                ),
                size: Size(width, 40),
              ),
            ),
          );
        }),
        ValueListenableBuilder<int>(
          valueListenable: widget.clock.seconds,
          builder: (context, seconds, quality) {
            final int total = widget.clock.duration.inSeconds;
            return Semantics(
              slider: true,
              label: 'Position'.i18n,
              value: _format(seconds),
              increasedValue: _format(min(seconds + 10, total)),
              decreasedValue: _format(max(seconds - 10, 0)),
              onIncrease: () => _seekBy(10),
              onDecrease: () => _seekBy(-10),
              child: SizedBox(
                height: 26,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_format(seconds), style: labelStyle),
                    quality!,
                    Text(_format(total), style: labelStyle),
                  ],
                ),
              ),
            );
          },
          child: const QualityInfoWidget(),
        ),
      ],
    );
  }
}

/// Speed of the episode, and the way to change it.
class SpeedButton extends StatefulWidget {
  const SpeedButton({super.key});

  @override
  State<SpeedButton> createState() => _SpeedButtonState();
}

class _SpeedButtonState extends State<SpeedButton> {
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Speed of the podcasts'.i18n,
        child: PlayerPillButton(
          icon: LineIcons.speed,
          label: speedName(settings.podcastSpeed),
          onPressed: () async {
            await chooseSpeed(context);
            if (mounted) setState(() {});
          },
        ),
      );
}

class LyricsButton extends StatefulWidget {
  final MediaItem item;
  const LyricsButton(this.item, {super.key});

  @override
  State<LyricsButton> createState() => _LyricsButtonState();
}

class _LyricsButtonState extends State<LyricsButton> {
  late final Track _track = Track.fromMediaItem(widget.item);
  Lyrics? _lyrics;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Skipping quickly through tracks must not request lyrics for each
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;
    final Lyrics? lyrics = await musicLibrary.lyrics(_track);
    if (mounted && lyrics != null) setState(() => _lyrics = lyrics);
  }

  @override
  Widget build(BuildContext context) => PlayerPillButton(
        icon: LineIcons.microphone,
        label: 'Lyrics'.i18n,
        onPressed: _lyrics == null
            ? null
            : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) =>
                        LyricsScreen(track: _track, lyrics: _lyrics),
                  ),
                ),
      );
}

/// Share, options and favorite, for the recognized track.
class ActionControls extends StatelessWidget {
  final Track track;
  const ActionControls(this.track, {super.key});

  static const double iconSize = 24;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          iconSize: iconSize,
          icon: Icon(
            LineIcons.share,
            semanticLabel: 'Share'.i18n,
          ),
          onPressed: () => SharePlus.instance.share(
            ShareParams(text: linkTo(track)),
          ),
        ),
        const SizedBox(width: 24),
        IconButton(
          iconSize: iconSize,
          icon: Icon(LineIcons.more_vert, semanticLabel: 'Options'.i18n),
          onPressed: () =>
              MenuSheet(navigateCallback: () => Navigator.of(context).pop())
                  .defaultTrackMenu(track, context: context),
        ),
        const SizedBox(width: 24),
        FavoriteButton(track, size: iconSize),
      ],
    );
  }
}

class QualityInfoWidget extends StatefulWidget {
  const QualityInfoWidget({super.key});

  @override
  _QualityInfoWidgetState createState() => _QualityInfoWidgetState();
}

class _QualityInfoWidgetState extends State<QualityInfoWidget> {
  AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
  String value = '';
  StreamSubscription? streamSubscription;

  //Load data from native
  void _load([int attempt = 0]) async {
    final String? id = audioHandler.mediaItem.value?.id;
    if (!mounted || id == null) return;
    if (PhoneLibrary.owns(id)) {
      setState(() => value = phoneLibrary.qualityOf(id) ?? '');
      return;
    }
    Map? data = await DownloadManager.platform.invokeMethod('getStreamInfo', {
      'id': id,
    });
    // The track changed in the meantime: its own request is on the way
    if (!mounted || audioHandler.mediaItem.value?.id != id) return;
    //N/A
    if (data == null) {
      if (value.isNotEmpty) setState(() => value = '');
      //If not shown, try again later, less and less often
      if (attempt < 10 &&
          audioHandler.mediaItem.value?.extras?['show'] == null) {
        Future.delayed(
          Duration(milliseconds: 200 * (attempt + 1)),
          () => _load(attempt + 1),
        );
      }
      return;
    }
    //Update
    final String? format = data['format'] as String?;
    final int size = data['size'] as int? ?? 0;
    final int seconds = audioHandler.mediaItem.value?.duration?.inSeconds ?? 0;
    int kbps = data['kbps'] as int? ?? 0;
    // Not known for a download: its size tells
    if (kbps == 0 && seconds > 0) kbps = (size * 8 / 1000 / seconds).round();
    setState(() => value =
        format == null ? '' : '$format${kbps > 0 ? ' $kbps kbps' : ''}');
  }

  @override
  void initState() {
    _load();
    streamSubscription ??= audioHandler.mediaItem.listen((event) async {
      _load();
    });
    super.initState();
  }

  @override
  void dispose() {
    streamSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (value != '') {
      return TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          textStyle: Theme.of(context)
              .textTheme
              .labelLarge
              ?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
          // Fits in the line of the times: it used to be cut
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(48, 26),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(value),
        onPressed: () {
          // Nothing to choose for a file of the phone
          if (PhoneLibrary.owns(audioHandler.mediaItem.value?.id)) return;
          Navigator.of(context).push(
            MaterialPageRoute(builder: (context) => const QualitySettings()),
          );
        },
      );
    }
    return const SizedBox.shrink();
  }
}

/// The covers of the queue, side by side. The one that shows is always the one
/// of the playing track, once nothing moves.
class BigAlbumArt extends StatefulWidget {
  const BigAlbumArt({required this.expansion, super.key});

  /// Of the player: these covers only show at 1
  final Animation<double> expansion;

  @override
  State<BigAlbumArt> createState() => _BigAlbumArtState();
}

class _BigAlbumArtState extends State<BigAlbumArt> {
  final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
  late List<MediaItem> _items = audioHandler.queue.value;
  late final PageController _pageController = PageController(
    initialPage: audioHandler.currentIndex,
  );
  StreamSubscription<void>? _changes;

  /// The page that an animation is going to
  int? _heading;

  // Not in setState: they change nothing on screen
  int _fingers = 0;

  /// From the finger to the moment when nothing moves any more
  bool _isSwiped = false;

  /// The finger did not say yet where it goes
  bool _isHeld = false;

  /// The page that the user chose. The player says it a little later, or never if
  /// this track does not play.
  int? _chosen;
  Timer? _patience;

  /// The queue, for instance, can be over the player
  bool _isOnTop = true;

  @override
  void initState() {
    super.initState();
    _changes = Rx.merge<void>([
      audioHandler.queue,
      audioHandler.mediaItem,
    ]).listen((_) {
      if (!mounted) return;
      final List<MediaItem> queue = audioHandler.queue.value;
      if (queue.isNotEmpty && !identical(queue, _items)) _setItems(queue);
      if (_chosen == _playing) _chosen = null;
      // The new pages must exist before going to one of them
      WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
    });
    widget.expansion.addStatusListener(_onPlayerMoved);
  }

  @override
  void dispose() {
    widget.expansion.removeStatusListener(_onPlayerMoved);
    _changes?.cancel();
    _patience?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isOnTop = ModalRoute.isCurrentOf(context) ?? true;
  }

  void _onPlayerMoved(AnimationStatus status) {
    if (!status.isAnimating) _follow();
  }

  int get _playing {
    final String? id = audioHandler.mediaItem.value?.id;
    final int index = audioHandler.currentIndex;
    // The same track can be there twice
    return _items.elementAtOrNull(index)?.id == id
        ? index
        : _items.indexWhere((item) => item.id == id);
  }

  void _setItems(List<MediaItem> items) {
    final bool isStill =
        _pageController.hasClients && !_isSwiped && _heading == null;
    final MediaItem? shown = isStill
        ? _items.elementAtOrNull(_pageController.page!.round())
        : null;
    setState(() => _items = items);
    // The same track with another place, in the random order for instance: its
    // cover does not move
    final int place = _playing;
    if (shown != null && place != -1 && items[place].id == shown.id) {
      _pageController.jumpToPage(place);
    }
  }

  /// Goes to the cover of the playing track.
  Future<void> _follow() async {
    if (!mounted || !_pageController.hasClients) return;
    if (_isSwiped || _chosen != null) return;
    final int target = _playing;
    if (target == -1 || target == _heading) return;
    if (_heading == null && (_pageController.page! - target).abs() < 0.001) {
      return;
    }
    // Nobody sees it: an animation would wait there, and start once the player
    // is open, towards a track of the past
    if (widget.expansion.value < 1 || !_isOnTop) {
      _heading = null;
      _pageController.jumpToPage(target);
      return;
    }
    _heading = target;
    await _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
    if (_heading != target) return; // Another one took over
    _heading = null;
    // Stopped on the way, or the track changed in the meantime
    await _follow();
  }

  void _choose(int page) {
    page = page.clamp(0, _items.length - 1);
    if (page == (_chosen ?? _playing)) return;
    _chosen = page;
    unawaited(audioHandler.skipToQueueItem(page));
    _patience?.cancel();
    _patience = Timer(const Duration(seconds: 1), () {
      _chosen = null;
      _follow();
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification) {
      final double move = notification.scrollDelta ?? 0;
      if (notification.dragDetails != null) {
        _isSwiped = _isHeld = true;
        _heading = null;
      } else if (_isHeld && _fingers == 0 && move != 0) {
        // Released: it goes straight to its page. The track changes now, title
        // included, rather than once the cover stops
        _isHeld = false;
        final double page = _pageController.page!;
        _choose(move > 0 ? page.ceil() : page.floor());
      }
    } else if (notification is UserScrollNotification &&
        notification.direction == ScrollDirection.idle &&
        _isSwiped) {
      // At its place, or caught by a finger on its way: the page knows it before
      // the fingers are counted
      scheduleMicrotask(() {
        if (!mounted || !_isSwiped) return;
        _fingers > 0 ? _isHeld = true : _settle();
      });
    }
    return false;
  }

  void _settle() {
    _isSwiped = _isHeld = false;
    _choose(_pageController.page!.round());
    _follow();
  }

  void _onFingerUp(PointerEvent _) {
    _fingers = max(0, _fingers - 1);
    if (_fingers > 0 || !_isSwiped) return;
    // Nothing says it when it is released right at its place
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isSwiped || _fingers > 0) return;
      if (!_pageController.position.isScrollingNotifier.value) _settle();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _fingers++,
      onPointerUp: _onFingerUp,
      onPointerCancel: _onFingerUp,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: _pageController,
          // The covers on both sides are there before they show
          allowImplicitScrolling: true,
          itemCount: _items.length,
          itemBuilder: (context, index) {
            final MediaItem item = _items[index];
            return GestureDetector(
              // Another queue: its covers do not start as the former ones
              key: ValueKey(item.id),
              onTap: () => showImageViewer(
                context,
                item.artUri?.toString() ?? '',
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(PlayerCover.radius),
                child: LayoutBuilder(
                  builder: (context, constraints) => StreamBuilder<MediaItem?>(
                    stream: audioHandler.mediaItem,
                    builder: (context, _) => PlayerCover(
                      item,
                      size: constraints.maxWidth,
                      isAhead: audioHandler.mediaItem.value?.id != item.id,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class QueueScreen extends StatefulWidget {
  const QueueScreen({super.key});

  @override
  _QueueScreenState createState() => _QueueScreenState();
}

class _QueueScreenState extends State<QueueScreen>
    with SingleTickerProviderStateMixin {
  AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
  final ScrollController _scrollController = ScrollController();
  late final PlaybackClock _clock = PlaybackClock(this)..isOpen = true;
  StreamSubscription<QueueState>? _changes;

  /// What is on screen: the queue of the player, or the one it is about to have
  late QueueState _shown = audioHandler.queueState;
  late List<String> _keys = _keysOf(_shown.queue);

  /// Moves that the player has not done yet, one after the other
  Future<void> _moves = Future.value();
  int _waiting = 0;
  bool _isMoving = false;

  int get _index => _shown.queueIndex ?? 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
    _changes = audioHandler.queueStateStream.listen(_onChange);
  }

  /// A row keeps its key wherever it goes, and so its cover: with its place in
  /// the key, every row between the two places would be built again. The same
  /// track can be there twice.
  static List<String> _keysOf(List<MediaItem> queue) {
    final Map<String, int> seen = {};
    return [
      for (final MediaItem item in queue)
        '${item.id}_${seen.update(item.id, (n) => n + 1, ifAbsent: () => 0)}',
    ];
  }

  void _show(QueueState state) => setState(() {
        _shown = state;
        _keys = _keysOf(state.queue);
      });

  /// Shows it moved at once. The player takes a moment, during which it gives
  /// the former order, then the new one with the wrong track playing.
  Future<void> _move(int from, int to) async {
    if (from == to) return;
    final List<MediaItem> queue = List.of(_shown.queue);
    queue.insert(to, queue.removeAt(from));
    // Without the moved track, then with it
    final int left = _index - (from < _index ? 1 : 0);
    final int index = from == _index ? to : left + (to <= left ? 1 : 0);
    _waiting++;
    _show(QueueState(
      queue,
      index,
      _shown.shuffleIndices,
      _shown.repeatMode,
      _shown.shuffleMode,
    ));
    final Future<void> move =
        _moves.then((_) => audioHandler.moveQueueItem(from, to));
    _moves = move.catchError((Object e) {
      Logger.root.warning('Track of the queue not moved: $e');
    });
    await _moves;
    // Its last news are on the way
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _waiting--;
    // The truth, whatever happened
    if (mounted) _onChange(audioHandler.queueState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.isStill = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _changes?.cancel();
    _clock.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Height of a row. They all have the same: the list says how high they are
  /// together, whatever the size of the text.
  double get _row {
    final ScrollPosition position = _scrollController.position;
    return (position.maxScrollExtent + position.viewportDimension - _bottom) /
        max(1, _shown.queue.length);
  }

  double get _bottom => MediaQuery.viewPaddingOf(context).bottom;

  /// Where the list has to be for a row to show, with a few of those before it.
  double _placeOf(int index) {
    final ScrollPosition position = _scrollController.position;
    return (index * _row - (position.viewportDimension - _row) * 0.3)
        .clamp(0.0, position.maxScrollExtent);
  }

  void _scrollTo(double place) => _clock.isStill
      ? _scrollController.jumpTo(place)
      : _scrollController.animateTo(
          place,
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeOutCubic,
        );

  /// Arrives at the playing track. From nearby: coming from the top would build
  /// every track on the way.
  void _open() {
    // Everything fits on the screen when there is nowhere to go
    if (!mounted ||
        !_scrollController.hasClients ||
        _scrollController.position.maxScrollExtent <= 0) {
      return;
    }
    final double place = _placeOf(_index);
    _scrollController.jumpTo(max(0, place - _row * 5));
    _scrollTo(place);
  }

  /// Follows the music, unless the user went to see somewhere else.
  void _onChange(QueueState state) {
    if (_waiting > 0 || state == _shown) return;
    String? playingIn(QueueState state) =>
        state.queue.elementAtOrNull(state.queueIndex ?? 0)?.id;
    final int index = state.queueIndex ?? 0;
    final int former = _index;
    final bool isSame = playingIn(state) == playingIn(_shown);
    _show(state);
    if (isSame || _isMoving || !_scrollController.hasClients) return;
    final ScrollPosition position = _scrollController.position;
    if (position.maxScrollExtent <= 0) return;
    bool isSeen(int index) {
      final double top = index * _row - position.pixels;
      return top > -_row / 2 && top < position.viewportDimension - _row;
    }

    if (isSeen(former) && !isSeen(index)) _scrollTo(_placeOf(index));
  }

  /// As tall as the row: a finger between two of them must not start a track
  static const BoxConstraints _button =
      BoxConstraints.tightFor(width: 46, height: 66);

  /// A long press moves it, the dots open its menu.
  Widget _tile(int index) {
    final bool isPlaying = index == _index;
    return ReorderableDelayedDragStartListener(
      key: ValueKey(_keys[index]),
      index: index,
      child: Semantics(
        selected: isPlaying,
        // The same widgets, playing or not: the row is not built again
        child: Stack(
          children: [
            Positioned.fill(
              child: isPlaying
                  ? RepaintBoundary(
                      child: CustomPaint(
                        painter: PlayingRowPainter(
                          clock: _clock,
                          color: Theme.of(context).primaryColor,
                        ),
                      ),
                    )
                  : const SizedBox(),
            ),
            _track(_shown.queue[index], index),
          ],
        ),
      ),
    );
  }

  Widget _track(MediaItem item, int index) => TrackTile(
        Track.fromMediaItem(item),
        holdOpensMenu: false,
        padding: const EdgeInsets.fromLTRB(pageMargin, 0, 9, 0),
        onTap: () => audioHandler.skipToQueueItem(index),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              constraints: _button,
              padding: EdgeInsets.zero,
              icon: Icon(LineIcons.cross, semanticLabel: 'Remove'.i18n),
              onPressed: () => audioHandler.removeQueueItem(item),
            ),
            IconButton(
              constraints: _button,
              padding: EdgeInsets.zero,
              icon: Icon(
                LineIcons.more_vert,
                size: 21,
                color: AlchemyPalette.of(context).secondaryText,
                semanticLabel: 'Options'.i18n,
              ),
              onPressed: () => AudioPlayerHandler.isPodcast(item)
                  ? _openEpisode(
                      context,
                      item,
                      onPlay: () => audioHandler.skipToQueueItem(index),
                      onNavigate: _leave,
                    )
                  : _openMenuOf(
                      context,
                      item,
                      MenuSheet(navigateCallback: _leave),
                    ),
            ),
          ],
        ),
      );

  /// The page asked for opens in the app, under the queue and the player.
  void _leave() {
    playerSheet.close();
    Navigator.of(context).pop();
  }

  Future<void> _createPlaylist() =>
      MenuSheet().createPlaylist(
        context,
        tracks: _shown.queue.map(Track.fromMediaItem).toList(),
      );

  @override
  Widget build(BuildContext context) {
    final bool isShuffled =
        _shown.shuffleMode == AudioServiceShuffleMode.all;

    return Scaffold(
      appBar: FreezerAppBar(
        'Queue'.i18n,
        actions: <Widget>[
          IconButton(
            icon: Icon(
              LineIcons.plus,
              semanticLabel: 'Create playlist'.i18n,
            ),
            onPressed: _createPlaylist,
          ),
          IconButton(
            icon: Icon(
              isShuffled
                  ? LineIcons.shuffle_active
                  : LineIcons.shuffle,
              semanticLabel: 'Shuffle'.i18n,
            ),
            onPressed: audioHandler.toggleShuffle,
          ),
          IconButton(
            icon: Icon(
              LineIcons.trash,
              semanticLabel: 'Clear all'.i18n,
            ),
            onPressed: () {
              audioHandler.clearQueue();
              playerSheet.close();
              Navigator.of(context).pop();
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ReorderableListView.builder(
        scrollController: _scrollController,
        buildDefaultDragHandles: false,
        padding: EdgeInsets.only(bottom: _bottom),
        // The place of a track is known before it was ever built
        prototypeItem: _shown.queue.isEmpty
            ? null
            // The highest there can be: a title on two lines
            : _track(_shown.queue.first.copyWith(title: 'A\nA'), 0),
        itemCount: _shown.queue.length,
        itemBuilder: (context, index) => _tile(index),
        onReorderStart: (_) {
          _isMoving = true;
          HapticFeedback.mediumImpact();
        },
        onReorderEnd: (_) => _isMoving = false,
        onReorder: (int oldIndex, int newIndex) {
          _move(oldIndex, newIndex > oldIndex ? newIndex - 1 : newIndex);
        },
      ),
    );
  }
}
