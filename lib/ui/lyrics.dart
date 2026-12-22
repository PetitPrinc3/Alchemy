import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../api/definitions.dart';
import '../api/music_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/cover_colors.dart';
import '../utils/connectivity.dart';
import 'cached_image.dart';
import 'components.dart';
import 'liquid.dart';
import 'theme.dart';

/// Words of the playing track, in its color. Follows the song when they are
/// timed: tapping a line jumps to it.
class LyricsScreen extends StatefulWidget {
  final Track track;
  final Lyrics? lyrics;
  const LyricsScreen({required this.track, this.lyrics, super.key});

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  final AudioPlayerHandler _player = GetIt.I<AudioPlayerHandler>();
  late Track _track = widget.track;
  late Lyrics? _lyrics = widget.lyrics;
  late bool _isLoading = widget.lyrics == null;
  LiquidColors? _colors;
  StreamSubscription<MediaItem?>? _items;

  @override
  void initState() {
    super.initState();
    if (_lyrics == null) _load();
    _updateColors();
    _items = _player.mediaItem.listen((item) {
      if (item == null || item.id == _track.id) return;
      // Goes on with the next track
      _track = Track.fromMediaItem(item);
      setState(() {
        _lyrics = null;
        _isLoading = true;
      });
      _load();
      _updateColors();
    });
  }

  @override
  void dispose() {
    _items?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final Track track = _track;
    final Lyrics? lyrics = await musicLibrary.lyrics(track);
    if (!mounted || track.id != _track.id) return;
    setState(() {
      _lyrics = lyrics;
      _isLoading = false;
    });
  }

  Future<void> _updateColors() async {
    final String url = _player.mediaItem.value?.artUri?.toString() ?? '';
    try {
      final CoverColors colors = await imagesDatabase.colorsOf(url);
      if (mounted) setState(() => _colors = LiquidColors.of(colors));
    } catch (_) {
      // Keeps the color of the app
    }
  }

  @override
  Widget build(BuildContext context) {
    final LiquidColors colors = _colors ?? LiquidColors.plain;
    final Lyrics? lyrics = _lyrics;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: colors.deepGlass,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(colors.deepGlass, colors.deepLiquid, 0.55)!,
              colors.deepGlass,
            ],
          ),
        ),
        // The page is always on a dark, colored background
        child: Theme(
          data: Theme.of(context).copyWith(
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              child: DefaultTextStyle.merge(
                style: const TextStyle(color: Colors.white),
                child: Column(
                  children: [
                    _topBar(),
                    Expanded(
                      child: _isLoading
                          ? const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 3,
                              ),
                            )
                          : lyrics?.syncedLyrics?.isNotEmpty ?? false
                              ? _SyncedLyrics(
                                  lyrics!.syncedLyrics!,
                                  footer: _source(lyrics),
                                  key: ValueKey(_track.id),
                                )
                              : lyrics?.unsyncedLyrics?.isNotEmpty ?? false
                                  ? _plain(lyrics!)
                                  : _nothing(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar() => SizedBox(
        height: 60,
        child: Row(
          children: [
            const SizedBox(width: 6),
            IconButton(
              icon: Icon(LineIcons.cross, semanticLabel: 'Close'.i18n),
              iconSize: 20,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _track.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    _track.artistString ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: Colors.white.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
            StreamBuilder<bool>(
              stream:
                  _player.playbackState.map((s) => s.playing).distinct(),
              builder: (context, snapshot) {
                final bool isPlaying = snapshot.data ?? false;
                return IconButton(
                  icon: Icon(
                    isPlaying ? LineIcons.pause : LineIcons.play,
                    semanticLabel: isPlaying ? 'Pause'.i18n : 'Play'.i18n,
                  ),
                  iconSize: 22,
                  onPressed: isPlaying ? _player.pause : _player.play,
                );
              },
            ),
            const SizedBox(width: 6),
          ],
        ),
      );

  String _source(Lyrics lyrics) {
    final String? name = switch (lyrics.provider) {
      LyricsProvider.DEEZER => 'Deezer',
      LyricsProvider.LRCLIB => 'LRCLib',
      LyricsProvider.LYRICFIND => 'LyricFind',
      _ => null,
    };
    return [
      if (name != null) 'Lyrics from %s'.i18n.replaceFirst('%s', name),
      if (lyrics.writers?.isNotEmpty ?? false) lyrics.writers!,
    ].join('\n');
  }

  Widget _plain(Lyrics lyrics) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(26, 16, 26, 48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              lyrics.unsyncedLyrics!,
              style: const TextStyle(
                fontSize: 21,
                height: 1.55,
                fontWeight: FontWeight.w600,
              ),
            ),
            _SourceText(_source(lyrics)),
          ],
        ),
      );

  Widget _nothing() => Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LineIcons.microphone, size: 40),
              const SizedBox(height: 18),
              Text(
                network.isOffline
                    ? 'These lyrics are not on this device'.i18n
                    : 'No lyrics for this track'.i18n,
                textAlign: TextAlign.center,
                style: displayStyle(17, color: Colors.white),
              ),
              if (network.isOffline)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'They are saved with each download, and once read.'.i18n,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      height: 1.4,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: PillButton('Try again'.i18n, onPressed: () {
                    setState(() => _isLoading = true);
                    _load();
                  }),
                ),
            ],
          ),
        ),
      );
}

class _SourceText extends StatelessWidget {
  final String text;
  const _SourceText(this.text);

  @override
  Widget build(BuildContext context) => text.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 34),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        );
}

class _SyncedLyrics extends StatefulWidget {
  final List<SynchronizedLyric> lines;
  final String footer;
  const _SyncedLyrics(
    this.lines, {
    required this.footer,
    super.key,
  });

  @override
  State<_SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends State<_SyncedLyrics> {
  late final List<GlobalKey> _keys =
      List.generate(widget.lines.length, (_) => GlobalKey());
  final ScrollController _controller = ScrollController();

  /// Line being sung, -1 before the first one
  late int _current = _find();
  Timer? _timer;

  /// Lets the user read ahead before following the song again
  DateTime _followAgainAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _sync());
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _showCurrent(Duration.zero));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  int _find() {
    // Lines light up slightly before being sung
    final Duration position =
        GetIt.I<AudioPlayerHandler>().playbackState.value.position +
            const Duration(milliseconds: 150);
    return widget.lines
        .lastIndexWhere((l) => l.offset != null && l.offset! <= position);
  }

  void _sync() {
    if (!mounted) return;
    final int index = _find();
    if (index == _current) return;
    setState(() => _current = index);
    if (DateTime.now().isAfter(_followAgainAt)) {
      _showCurrent(const Duration(milliseconds: 420));
    }
  }

  void _showCurrent(Duration duration) {
    if (!mounted || !_controller.hasClients) return;
    if (_current < 0) {
      if (duration > Duration.zero) {
        _controller.animateTo(0, duration: duration, curve: Curves.easeOutCubic);
      }
      return;
    }
    final BuildContext? line = _keys[_current].currentContext;
    if (line == null) return;
    Scrollable.ensureVisible(
      line,
      alignment: 0.38,
      duration: duration,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => NotificationListener<
            ScrollStartNotification>(
          onNotification: (scroll) {
            if (scroll.dragDetails != null) {
              _followAgainAt = DateTime.now().add(const Duration(seconds: 4));
            }
            return false;
          },
          // Fades at both ends instead of a hard cut
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0, 0.08, 0.86, 1],
            ).createShader(bounds),
            child: SingleChildScrollView(
              controller: _controller,
              padding: EdgeInsets.fromLTRB(26, constraints.maxHeight * 0.12, 26,
                  constraints.maxHeight * 0.5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (int i = 0; i < widget.lines.length; i++) _line(i),
                  _SourceText(widget.footer),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _line(int i) {
    final SynchronizedLyric line = widget.lines[i];
    final String text = line.text?.trim() ?? '';
    final bool isCurrent = i == _current;
    return GestureDetector(
      key: _keys[i],
      behavior: HitTestBehavior.opaque,
      onTap: line.offset == null
          ? null
          : () {
              _followAgainAt = DateTime.fromMillisecondsSinceEpoch(0);
              GetIt.I<AudioPlayerHandler>().seek(line.offset!);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
          // Only the color changes: a different weight would move the words
          style: TextStyle(
            fontFamily: 'Figtree',
            fontSize: 25,
            height: 1.28,
            fontWeight: FontWeight.w800,
            color: Colors.white.withValues(
                alpha: isCurrent
                    ? 1
                    : i < _current
                        ? 0.38
                        : 0.55),
          ),
          // An instrumental break
          child: Text(text.isEmpty ? '♪' : text),
        ),
      ),
    );
  }
}
