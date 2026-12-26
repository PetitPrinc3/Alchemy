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
import 'package:rxdart/rxdart.dart';
import 'package:share_plus/share_plus.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../api/definitions.dart';
import '../api/download.dart';
import '../api/music_library.dart';
import '../api/music_links.dart';
import '../api/phone_library.dart';
import '../service/audio_service.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import 'cached_image.dart';
import 'components.dart';
import 'elements.dart';
import 'expandable_player.dart';
import 'liquid.dart';
import 'lyrics.dart';
import 'menu.dart';
import 'settings/quality_settings.dart';
import 'speed_sheet.dart';
import 'theme.dart';
import 'tiles.dart';

/// Cover of the playing track, at the size of the full screen player.
class PlayerCover extends StatelessWidget {
  const PlayerCover(this.item, {required this.size, super.key});

  static const double radius = 40;

  final MediaItem? item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final String url = item?.artUri?.toString() ?? '';
    final String thumbnail = item?.extras?['thumb'] ?? url;
    final int pixels =
        min(1000, (size * MediaQuery.devicePixelRatioOf(context)).round());
    return Stack(
      fit: StackFit.expand,
      children: [
        // Already in memory from the lists: shown while the large one loads
        Image(
          image: ResizeImage(imagesDatabase.getProvider(thumbnail), width: 160),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) =>
              Image.asset('assets/cover.jpg', fit: BoxFit.cover),
        ),
        Image(
          image: ResizeImage(imagesDatabase.getProvider(url), width: pixels),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // Drawn eight times smaller in the mini bar: needs mipmaps
          filterQuality: FilterQuality.medium,
          errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
        ),
      ],
    );
  }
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
                      // Smaller rather than cut: the ones of podcasts are long.
                      // The height stays the same from one to the next
                      SizedBox(
                        height: MediaQuery.textScalerOf(context).scale(30),
                        child: Align(
                          alignment: AlignmentDirectional.bottomStart,
                          child: FittedText(
                            item?.displayTitle ?? item?.title ?? '',
                            size: 23,
                            maxLines: 1,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item?.displaySubtitle ?? item?.artist ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w500,
                          color: PlayerColors.of(context).soft,
                        ),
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

class PlayPauseButton extends StatelessWidget {
  final double size;

  /// White disc behind the icon
  final bool filled;

  const PlayPauseButton(this.size, {this.filled = false, super.key});

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    final Color color =
        filled ? PlayerColors.of(context).button : Colors.white;
    final double extent = filled ? 78 : 48;
    return StreamBuilder<PlaybackState>(
      stream: audioHandler.playbackState,
      builder: (context, _) {
        final PlaybackState state = audioHandler.playbackState.value;
        final bool isPlaying = state.playing;
        final bool isLoading =
            state.processingState == AudioProcessingState.loading ||
                state.processingState == AudioProcessingState.buffering;

        final Widget icon = AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.7, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: isLoading && !isPlaying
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

class BigAlbumArt extends StatefulWidget {
  const BigAlbumArt({super.key});

  @override
  _BigAlbumArtState createState() => _BigAlbumArtState();
}

class _BigAlbumArtState extends State<BigAlbumArt> with WidgetsBindingObserver {
  final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
  List<MediaItem> _items = [];
  late PageController _pageController;
  StreamSubscription? _currentItemAndQueueSub;
  // Not in setState: they change nothing on screen
  bool _isVisible = false;
  bool _isUserSwiping = false, _isSwipeSkipping = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: audioHandler.currentIndex);

    _items = audioHandler.queue.value;

    _currentItemAndQueueSub =
        Rx.combineLatest2<MediaItem?, List<MediaItem>, void>(
          audioHandler.mediaItem,
          audioHandler.queue,
          (mediaItem, queue) {
            if (queue.isNotEmpty) {
              if (mounted && !identical(queue, _items)) {
                setState(() => _items = queue);
                // The new pages must exist before going to one of them
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _handleMediaItemChange(mediaItem);
                });
              } else {
                _handleMediaItemChange(mediaItem);
              }
            }
          },
        ).listen((_) {});

    WidgetsBinding.instance.addObserver(this);
  }

  void _handleMediaItemChange(MediaItem? item) async {
    if (_isUserSwiping || _isSwipeSkipping) return;
    final targetItemId = item?.id ?? '';
    final targetPage = audioHandler.queue.value.indexWhere(
      (item) => item.id == targetItemId,
    );
    if (targetPage == -1 || !_pageController.hasClients) return;

    // No need to animating to the same page
    if (_pageController.page?.round() == targetPage) return;

    if (_isVisible) {
      // Widget is visible, animate to the target page
      await _pageController.animateToPage(
        targetPage,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      // Widget is not visible, jump to the target page without animation
      _pageController.jumpToPage(targetPage);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _currentItemAndQueueSub?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    _isVisible = state == AppLifecycleState.resumed;
  }

  @override
  Widget build(BuildContext context) {
    return VisibilityDetector(
      key: const Key('big_album_art'),
      onVisibilityChanged: (VisibilityInfo info) {
        _isVisible = info.visibleFraction > 0.0;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollStartNotification &&
              notification.dragDetails != null) {
            _isUserSwiping = true;
          } else if (notification is UserScrollNotification) {
            if (notification.direction == ScrollDirection.idle &&
                _isUserSwiping) {
              _isUserSwiping = false;
              final targetPage = _pageController.page!.round();
              if (audioHandler.currentIndex != targetPage) {
                () async {
                  _isSwipeSkipping = true;
                  try {
                    await audioHandler.skipToQueueItem(targetPage);
                  } finally {
                    _isSwipeSkipping = false;
                  }
                }();
              }
            }
          }
          return false;
        },
        child: PageView.builder(
          controller: _pageController,
          itemCount: _items.length,
          itemBuilder: (context, index) {
            final MediaItem item = _items[index];
            return GestureDetector(
              onTap: () => showImageViewer(
                context,
                item.artUri?.toString() ?? '',
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(PlayerCover.radius),
                child: LayoutBuilder(
                  builder: (context, constraints) =>
                      PlayerCover(item, size: constraints.maxWidth),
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

class _QueueScreenState extends State<QueueScreen> {
  AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
  ScrollController? _scrollController;

  @override
  void initState() {
    _scrollController = ScrollController();
    super.initState();
    final currentIndex = audioHandler.queueState.queueIndex ?? 0;
    if (currentIndex > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController!.hasClients) return;
        // Directly there: animating would build every track on the way
        _scrollController!.jumpTo(
          min(
            currentIndex * 72.0, // Estimated TrackTile height
            _scrollController!.position.maxScrollExtent,
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    _scrollController?.dispose();
    super.dispose();
  }

  /// As tall as the row: a finger between two of them must not start a track
  static const BoxConstraints _button =
      BoxConstraints.tightFor(width: 46, height: 66);

  /// A long press moves it, the dots open its menu.
  Widget _tile(QueueState queueState, int index) {
    final MediaItem item = queueState.queue[index];
    return ReorderableDelayedDragStartListener(
      key: ValueKey('${item.id}_$index'),
      index: index,
      child: TrackTile(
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
              onPressed: () => _openMenuOf(
                context,
                item,
                MenuSheet(navigateCallback: _leave),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The page asked for opens in the app, under the queue and the player.
  void _leave() {
    playerSheet.close();
    Navigator.of(context).pop();
  }

  Future<void> _createPlaylist(QueueState queueState) =>
      MenuSheet().createPlaylist(
        context,
        tracks: queueState.queue.map(Track.fromMediaItem).toList(),
      );

  @override
  Widget build(BuildContext context) {
    // Follows the queue: a removed, moved or shuffled track shows immediately
    return StreamBuilder<QueueState>(
      stream: audioHandler.queueStateStream,
      builder: (context, snapshot) {
        final QueueState queueState = snapshot.data ?? QueueState.empty;
        final bool isShuffled =
            queueState.shuffleMode == AudioServiceShuffleMode.all;

        return Scaffold(
          appBar: FreezerAppBar(
            'Queue'.i18n,
            actions: <Widget>[
              IconButton(
                icon: Icon(
                  LineIcons.plus,
                  semanticLabel: 'Create playlist'.i18n,
                ),
                onPressed: () => _createPlaylist(queueState),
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
            itemCount: queueState.queue.length,
            itemBuilder: (context, index) => _tile(queueState, index),
            onReorderStart: (_) => HapticFeedback.mediumImpact(),
            onReorder: (int oldIndex, int newIndex) {
              if (newIndex > oldIndex) newIndex -= 1;
              if (oldIndex == newIndex) return;
              audioHandler.moveQueueItem(oldIndex, newIndex);
            },
          ),
        );
      },
    );
  }
}
