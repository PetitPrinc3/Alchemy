import 'dart:async';
import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api/cache.dart';
import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../api/recognition.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/cover_colors.dart';
import '../utils/service_keys.dart';
import 'cached_image.dart';
import 'components.dart';
import 'elements.dart';
import 'liquid.dart';
import 'player_screen.dart';
import 'ripples.dart';
import 'settings/keys_screen.dart';
import 'theme.dart';
import 'tiles.dart';

enum _Step { idle, listening, searching, found }

/// Finds the name of the music around.
class CatcherScreen extends StatefulWidget {
  const CatcherScreen({super.key});

  @override
  State<CatcherScreen> createState() => _CatcherScreenState();
}

class _CatcherScreenState extends State<CatcherScreen>
    with TickerProviderStateMixin {
  static const MethodChannel _native =
      MethodChannel('io.github.petitprinc3.alchemy/native');

  StreamSubscription<dynamic>? _subscription;

  late final Ripples _ripples = Ripples(this);

  /// Of the song that was found
  late final AnimationController _arrival = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (RipplesPainter.length * 1000).round()),
  )..addStatusListener(_onArrival);

  _Step _step = _Step.idle;
  bool _isHumming = false;
  bool? _isConfigured;

  /// The recognition told that it is running
  bool _hasStarted = false;
  String? _message;

  /// What can be done about it
  ({String label, VoidCallback onTap})? _action;

  /// Still there while it leaves
  Track? _track;
  Color _flood = LiquidColors.plain.liquid;

  /// Loudest sound since it listens. Zero is not a quiet room: it is no sound.
  double _loudest = 0;

  @override
  void initState() {
    super.initState();
    // The native events are already followed by the downloads. Listening to
    // the channel a second time would cut them off.
    _subscription = downloadManager.serviceEvents.stream.listen(_onEvent);
    _configure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ripples.isStill = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _ripples.dispose();
    _arrival.dispose();
    _subscription?.cancel();
    if (_step == _Step.listening) _native.invokeMethod<void>('acrCancel');
    _native.invokeMethod<void>('acrRelease');
    super.dispose();
  }

  Future<bool> _configure() async {
    bool isDone = false;
    try {
      isDone = await _native.invokeMethod<bool>('acrConfigure', {
            'host': ServiceKey.acrcloudHost.value,
            'accessKey': (_isHumming
                    ? ServiceKey.acrcloudHumsApiKey
                    : ServiceKey.acrcloudSongApiKey)
                .value,
            'accessSecret': (_isHumming
                    ? ServiceKey.acrcloudHumsApiSecret
                    : ServiceKey.acrcloudSongApiSecret)
                .value,
          }) ??
          false;
    } catch (e) {
      Logger.root.warning('ACRCloud not configured: $e');
    }
    if (mounted) setState(() => _isConfigured = isDone);
    return isDone;
  }

  void _show(
    _Step step, {
    String? message,
    ({String label, VoidCallback onTap})? action,
    Track? track,
  }) {
    if (!mounted) return;
    setState(() {
      _step = step;
      _message = message;
      _action = action;
      if (track != null) _track = track;
    });
    _ripples
      ..volume = 0
      ..mood = switch (step) {
        _Step.idle => RippleMood.calm,
        _Step.listening => RippleMood.listening,
        _Step.searching => RippleMood.searching,
        _Step.found => RippleMood.found,
      };
    if (step == _Step.found) {
      _ripples.isStill ? _arrival.value = 1 : _arrival.forward(from: 0);
    } else if (_arrival.value > 0) {
      _arrival.animateBack(0, duration: const Duration(milliseconds: 320));
    }
  }

  void _onArrival(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _ripples.rest();
    } else if (status == AnimationStatus.dismissed) {
      setState(() => _track = null);
    }
  }

  bool get _isBusy => _step == _Step.listening || _step == _Step.searching;

  void _stop([
    String? message,
    ({String label, VoidCallback onTap})? action,
  ]) =>
      _show(_Step.idle, message: message, action: action);

  void _onEvent(dynamic event) {
    if (event is! Map || !mounted) return;
    switch (event['eventType']) {
      case 'acrVolume':
        final double volume =
            ((event['volume'] as num?)?.toDouble() ?? 0).clamp(0, 1);
        _loudest = max(_loudest, volume);
        if (_step == _Step.listening) _ripples.volume = volume;
      case 'acrState':
        final dynamic state = event['data'];
        _isConfigured = state?['initialized'] as bool? ?? _isConfigured;
        if (state?['processing'] == true) {
          _hasStarted = true;
        } else if (_step == _Step.listening && _hasStarted) {
          // Ended without an answer
          _nothing();
        }
      case 'acrResult':
        if (_step == _Step.listening) {
          _show(_Step.searching);
          _onResult(event['resultJson'] as String?);
        }
      case 'acrError':
        Logger.root.warning('ACRCloud: ${event['error']}');
        if (_step == _Step.listening) {
          _stop('The recognition did not work. Try again.'.i18n);
        }
    }
  }

  Future<void> _toggle() async {
    switch (_step) {
      case _Step.listening:
        _stop();
        await _native.invokeMethod<void>('acrCancel');
      case _Step.searching:
        _stop();
      case _Step.idle || _Step.found:
        await _listen();
    }
  }

  Future<void> _listen() async {
    if (network.isOffline) {
      _stop('The recognition needs a connection.'.i18n);
      return;
    }
    if (!await Permission.microphone.request().isGranted) {
      _stop('Allow the microphone to recognize music.'.i18n);
      return;
    }
    if (_isConfigured != true && !await _configure()) {
      _stop('The recognition is not available in this version.'.i18n);
      return;
    }
    // Otherwise it would recognize the app
    await GetIt.I<AudioPlayerHandler>().pause();
    _hasStarted = false;
    _loudest = 0;
    _show(_Step.listening);
    try {
      await _native.invokeMethod<void>('acrStart');
    } catch (e) {
      Logger.root.warning('ACRCloud not started: $e');
      _stop('The recognition did not work. Try again.'.i18n);
    }
  }

  Future<void> _onResult(String? json) async {
    final Recognition answer = Recognition.read(json);
    switch (answer) {
      case Recognized(:final List<HeardSong> songs):
        await _open(songs);
      case NothingRecognized():
        _nothing();
      case RecognitionFailure():
        // The only place that says why, whatever the screen makes of it
        Logger.root.warning('ACRCloud: ${answer.code} ${answer.details}');
        _fail(answer);
    }
  }

  void _nothing() => _loudest > 0
      ? _stop('Nothing recognized. Get closer to the sound.'.i18n)
      // Android gives silence, and no error, to an app that may not listen
      : _fail(const RecognitionFailure(RecognitionProblem.silence));

  void _fail(RecognitionFailure failure) {
    final RecognitionProblem problem = failure.problem;
    final String reason = switch (problem) {
      RecognitionProblem.key =>
        'ACRCloud refuses the key. Check it, and its secret.'.i18n,
      RecognitionProblem.limit =>
        'This ACRCloud account reached its limit, or its trial is over.'.i18n,
      RecognitionProblem.service =>
        'ACRCloud does not answer. Check the connection, and the host.'.i18n,
      RecognitionProblem.microphone =>
        'The microphone could not be used. Another app may have it.'.i18n,
      RecognitionProblem.silence =>
        'The microphone hears nothing. Check that Android lets apps use it.'
            .i18n,
      RecognitionProblem.other =>
        'The recognition did not work. Try again.'.i18n,
    };
    _stop(
      failure.code == null ? reason : '$reason (${failure.code})',
      problem == RecognitionProblem.key ||
              problem == RecognitionProblem.limit ||
              problem == RecognitionProblem.service
          ? (label: 'My keys'.i18n, onTap: _openKeys)
          : null,
    );
  }

  Future<void> _openKeys() async {
    await push(context, const AcrCloudKeysScreen());
    if (!mounted) return;
    _stop();
    await _configure();
  }

  /// Shows the song that was recognized, once it is found on YouTube Music.
  Future<void> _open(List<HeardSong> songs) async {
    Track? track;
    bool isThere = true;
    try {
      track = await findHeard(
        songs,
        find: catalog.finder.findTrack,
        load: catalog.track,
      );
      isThere = track != null;
    } catch (e) {
      Logger.root.warning('Recognized track not loaded: $e');
    }
    if (!mounted || _step != _Step.searching) return; // Cancelled meanwhile
    if (track == null) {
      // Its name is what was asked: it is given in any case
      final HeardSong song = songs.first;
      final String name = [song.title, if (song.artists.isNotEmpty) song.artists]
          .join(' – ');
      _stop(
        '$name\n${isThere ? 'YouTube Music did not answer.'.i18n : 'Not found on YouTube Music.'.i18n}',
        (
          label: 'Copy'.i18n,
          onTap: () => Clipboard.setData(ClipboardData(text: name)),
        ),
      );
      return;
    }
    await _prepare(track);
    if (!mounted || _step != _Step.searching) return;
    unawaited(HapticFeedback.mediumImpact());
    _show(_Step.found, track: track);
    cache.recognitionHistory
      ..removeWhere((t) => t.id == track!.id)
      ..add(track);
    await cache.save();
  }

  /// The cover and its color, for them to be there from the first frame. Not
  /// for long: the name of the song is what matters.
  Future<void> _prepare(Track track) async {
    Color flood = LiquidColors.plain.liquid;
    final String url = track.image?.full ?? '';
    try {
      await Future.wait([
        CachedImage(url: url, width: 262).load(context),
        if (settings.colorGradientBackground)
          imagesDatabase.colorsOf(track.image?.thumb ?? url).then(
              (CoverColors colors) => flood = LiquidColors.of(colors).liquid),
      ]).timeout(const Duration(milliseconds: 1500));
    } catch (e) {
      Logger.root.info('Cover of the recognized track not ready: $e');
    }
    _flood = flood;
  }

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool isFound = _step == _Step.found;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: palette.brightness == Brightness.dark || isFound
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final _Places places = _Places(
              constraints.biggest,
              MediaQuery.paddingOf(context),
              MediaQuery.textScalerOf(context).scale(1),
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: RipplesPainter(
                        ripples: _ripples,
                        arrival: _arrival,
                        isLeaving: !isFound,
                        center: places.disk,
                        scale: places.scale,
                        background: palette.background,
                        color: Theme.of(context).primaryColor,
                        ink: palette.text,
                        flood: _flood,
                      ),
                    ),
                  ),
                ),
                if (!isFound) ...[_button(places), _words(places, palette)],
                if (_track case final Track track) ..._found(track, places),
                Positioned(
                  left: places.padding.left,
                  right: places.padding.right,
                  top: places.padding.top,
                  child: _topBar(isFound ? Colors.white : palette.text),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _topBar(Color color) {
    final bool isIdle = _step == _Step.idle;
    return IconTheme.merge(
      data: IconThemeData(color: color),
      child: SizedBox(
        height: 60,
        child: Row(
          children: [
            const SizedBox(width: 8),
            IconButton(
              tooltip: _isBusy ? 'Cancel'.i18n : 'Close'.i18n,
              icon: const Icon(LineIcons.cross),
              iconSize: 20,
              color: color,
              onPressed: _isBusy
                  ? _toggle
                  : _step == _Step.found
                      ? _stop
                      : () => Navigator.of(context, rootNavigator: true)
                          .maybePop(),
            ),
            // Only the sound, once it listens
            Expanded(
              child: IgnorePointer(
                ignoring: !isIdle,
                child: ExcludeSemantics(
                  excluding: !isIdle,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 250),
                    opacity: isIdle ? 1 : 0,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'What is playing?'.i18n,
                            textAlign: TextAlign.center,
                            style: displayStyle(16),
                          ),
                        ),
                        IconButton(
                          tooltip: 'History'.i18n,
                          icon: const Icon(LineIcons.arrow_time),
                          iconSize: 22,
                          onPressed: () =>
                              push(context, const RecognitionHistoryScreen()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  /// Over the disk, that is drawn with the rest.
  Widget _button(_Places places) => Positioned.fromRect(
        rect: Rect.fromCircle(center: places.disk, radius: 94 * places.scale),
        child: Semantics(
          button: true,
          label: _isBusy ? 'Cancel'.i18n : 'Tap to recognize'.i18n,
          onTap: _toggle,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => _ripples.isPressed = true,
            onTapUp: (_) => _ripples.isPressed = false,
            onTapCancel: () => _ripples.isPressed = false,
            onTap: () {
              HapticFeedback.lightImpact();
              _toggle();
            },
          ),
        ),
      );

  Widget _words(_Places places, AlchemyPalette palette) {
    final String title = switch (_step) {
      _Step.listening => 'Listening...'.i18n,
      _Step.searching => 'Looks like we found something...'.i18n,
      _ => 'Tap to recognize'.i18n,
    };
    final String text = _message ??
        switch (_step) {
          _Step.listening => 'Make sure your device can hear clearly'.i18n,
          _Step.searching => 'One moment...'.i18n,
          _ when _isHumming => 'Sing or hum a few seconds of the tune.'.i18n,
          _ => 'Identify the music playing around you.'.i18n,
        };
    return Positioned.fromRect(
      rect: places.words,
      child: Align(
        alignment: places.isWide ? Alignment.center : Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SoundBars(_ripples, color: palette.text),
              const SizedBox(height: 10),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 420),
                reverseDuration: const Duration(milliseconds: 160),
                switchInCurve: const Interval(0.4, 1, curve: Curves.easeOut),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: animation.drive(
                      Tween(begin: const Offset(0, 0.12), end: Offset.zero),
                    ),
                    child: child,
                  ),
                ),
                layoutBuilder: (child, former) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...former, ?child],
                ),
                child: Column(
                  key: ValueKey('$title$text'),
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: displayStyle(18),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        height: 1.35,
                        // An answer, not a hint
                        color: _message == null
                            ? palette.secondaryText
                            : palette.text,
                      ),
                    ),
                    if (_action case final action?)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: PillButton(
                          action.label,
                          isQuiet: true,
                          onPressed: action.onTap,
                        ),
                      ),
                  ],
                ),
              ),
              if (ServiceKey.canRecognizeHums) ...[
                const SizedBox(height: 18),
                IgnorePointer(
                  ignoring: _isBusy,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: _isBusy ? 0 : 1,
                    child: _kinds(),
                  ),
                ),
              ],
              SizedBox(height: 12 + (places.isWide ? 0 : places.padding.bottom)),
            ],
          ),
        ),
      ),
    );
  }

  /// What there is to recognize
  Widget _kinds() => Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (bool isHumming, String label) in [
            (false, 'Music around'.i18n),
            (true, 'I sing or hum'.i18n),
          ])
            SizedBox(
              height: 44,
              child: ChoicePill(
                label,
                isSelected: isHumming == _isHumming,
                onTap: () {
                  setState(() {
                    _isHumming = isHumming;
                    _isConfigured = null;
                    _message = null;
                    _action = null;
                  });
                  _configure();
                },
              ),
            ),
        ],
      );

  /// The disk becomes the cover, and the rest comes up under it.
  List<Widget> _found(Track track, _Places places) {
    final bool isLeaving = _step != _Step.found;
    // On the color of the cover, whatever the theme
    const Color text = Colors.white;
    Widget faded(Widget child) => isLeaving
        ? IgnorePointer(child: FadeTransition(opacity: _arrival, child: child))
        : child;
    return [
      AnimatedBuilder(
        animation: _arrival,
        builder: (context, child) {
          final double time =
              isLeaving ? RipplesPainter.length : _seconds(_arrival);
          final double moved = overshoot(part(time, 0.1, 0.75));
          final Rect disk = Rect.fromCircle(
            center: places.disk,
            radius: RipplesPainter.disk * places.scale,
          );
          final Rect rect = Rect.lerp(disk, places.cover, moved)!;
          final double radius = lerpDouble(
            rect.width / 2,
            Cover.radiusFor(places.cover.width),
            Curves.easeInOut.transform(part(time, 0.1, 0.5)),
          )!;
          return Positioned.fromRect(
            rect: rect,
            child: Opacity(
              opacity: isLeaving ? _arrival.value : part(time, 0.04, 0.22),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0x59080818),
                      blurRadius: 40 * moved.clamp(0, 1),
                      offset: Offset(0, 16 * moved),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: FittedBox(fit: BoxFit.cover, child: child),
                ),
              ),
            ),
          );
        },
        child: Cover.pictureOf(context, track.image, places.cover.width),
      ),
      Positioned.fromRect(
        rect: places.song,
        child: faded(
          Align(
            alignment: places.isWide ? Alignment.center : Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: IconTheme.merge(
                data: const IconThemeData(color: text),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Rising(
                      _arrival,
                      from: 0.42,
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          track.title ?? '',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: displayStyle(22, color: text),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    _Rising(
                      _arrival,
                      from: 0.5,
                      child: Text(
                        track.artistString ?? '',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          color: text,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _Rising(_arrival, from: 0.56, child: ActionControls(track)),
                    const SizedBox(height: 14),
                    _Rising(_arrival, from: 0.62, child: _play(track)),
                    const SizedBox(height: 26),
                    _Rising(
                      _arrival,
                      from: 0.68,
                      child: const Text(
                        'Powered by ACRCloud',
                        style: TextStyle(fontSize: 12, color: text),
                      ),
                    ),
                    SizedBox(
                      height: 12 + (places.isWide ? 0 : places.padding.bottom),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _play(Track track) => FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: Color.lerp(_flood, Colors.black, 0.45),
          minimumSize: const Size(148, 52),
          shape: const StadiumBorder(),
          elevation: 0,
          textStyle: Theme.of(context)
              .textTheme
              .labelLarge
              ?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w700),
        ),
        icon: const Icon(LineIcons.play, size: 19),
        label: Text('Play'.i18n),
        onPressed: () => GetIt.I<AudioPlayerHandler>().playFromTrackList(
          [track],
          track.id ?? '',
          QueueSource(
            id: track.id,
            text: 'Recognized'.i18n,
            source: 'track',
          ),
        ),
      );
}

double _seconds(Animation<double> arrival) =>
    arrival.value * RipplesPainter.length;

/// Comes up when its turn comes.
class _Rising extends StatelessWidget {
  final Animation<double> arrival;

  /// In seconds
  final double from;
  final Widget child;
  const _Rising(this.arrival, {required this.from, required this.child});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: arrival,
        child: child,
        builder: (context, child) {
          final double time = _seconds(arrival);
          return Opacity(
            // Leaving, everything goes together
            opacity: arrival.status == AnimationStatus.reverse
                ? 1
                : part(time, from, 0.28),
            child: Transform.translate(
              offset: arrival.status == AnimationStatus.reverse
                  ? Offset.zero
                  : Offset(
                      0,
                      18 *
                          (1 -
                              Curves.easeOutCubic
                                  .transform(part(time, from, 0.6)))),
              child: child,
            ),
          );
        },
      );
}

/// Where things are. The disk and the cover are not in the same place, and one
/// turns into the other: both have to be known.
class _Places {
  factory _Places(Size size, EdgeInsets padding, double textScale) {
    final double w = size.width, h = size.height;
    final bool isWide = w > h;
    final double scale = (min(w, h * 0.8) / 390).clamp(0.6, 1.3);
    if (isWide) {
      final Offset disk = Offset(w * 0.28, h * 0.54);
      final Rect side = Rect.fromLTRB(
        w * 0.5,
        padding.top + 48,
        w - padding.right,
        h - padding.bottom,
      );
      return _Places._(
        padding: padding,
        isWide: true,
        scale: scale,
        disk: disk,
        words: side,
        cover: Rect.fromCenter(
            center: disk, width: h * 0.6, height: h * 0.6),
        song: side,
      );
    }
    final Offset disk = Offset(w / 2, h * 0.39);
    final double cover = min(262 * scale, h * 0.31);
    final double coverTop = max(padding.top + 64, h * 0.355 - cover / 2);
    // Higher when there is little room, or for larger letters. Not on the disks
    final double words = max(
      disk.dy + 170 * scale,
      min(h * 0.703, h - padding.bottom - 236 * textScale),
    );
    return _Places._(
      padding: padding,
      isWide: false,
      scale: scale,
      disk: disk,
      words: Rect.fromLTRB(0, words, w, h),
      cover: Rect.fromLTWH((w - cover) / 2, coverTop, cover, cover),
      song: Rect.fromLTRB(0, coverTop + cover + 28, w, h),
    );
  }

  const _Places._({
    required this.padding,
    required this.isWide,
    required this.scale,
    required this.disk,
    required this.words,
    required this.cover,
    required this.song,
  });

  final EdgeInsets padding;
  final bool isWide;
  final double scale;
  final Offset disk;
  final Rect words;
  final Rect cover;
  final Rect song;
}

class RecognitionHistoryScreen extends StatefulWidget {
  const RecognitionHistoryScreen({super.key});

  @override
  State<RecognitionHistoryScreen> createState() =>
      _RecognitionHistoryScreenState();
}

class _RecognitionHistoryScreenState extends State<RecognitionHistoryScreen> {
  @override
  Widget build(BuildContext context) {
    final List<Track> tracks = cache.recognitionHistory.reversed.toList();
    return Scaffold(
      appBar: FreezerAppBar('Recognized tracks'.i18n),
      body: tracks.isEmpty
          ? StatusView(
              icon: LineIcons.song_catcher,
              title: 'Nothing recognized yet'.i18n,
            )
          : ListView.builder(
              itemCount: tracks.length + 1,
              itemBuilder: (context, i) => i == tracks.length
                  ? const MiniBarSpace()
                  : TrackTile(
                      tracks[i],
                      key: ValueKey('${tracks[i].id}_$i'),
                      onTap: () =>
                          GetIt.I<AudioPlayerHandler>().playFromTrackList(
                        tracks,
                        tracks[i].id ?? '',
                        QueueSource(
                          text: 'Recognized tracks'.i18n,
                          source: 'recognition',
                        ),
                      ),
                      trailing: IconButton(
                        icon: Icon(
                          LineIcons.cross,
                          size: 16,
                          semanticLabel: 'Remove'.i18n,
                        ),
                        onPressed: () {
                          setState(() =>
                              cache.recognitionHistory.remove(tracks[i]));
                          cache.save();
                        },
                      ),
                    ),
            ),
    );
  }
}
