import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api/cache.dart';
import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/service_keys.dart';
import '../utils/track_match.dart';
import 'components.dart';
import 'elements.dart';
import 'player_screen.dart';
import 'theme.dart';
import 'tiles.dart';
import 'wave.dart';

enum _Step { idle, listening, searching, found }

/// Finds the name of the music around. The liquid rises with what is heard.
class CatcherScreen extends StatefulWidget {
  const CatcherScreen({super.key});

  @override
  State<CatcherScreen> createState() => _CatcherScreenState();
}

class _CatcherScreenState extends State<CatcherScreen>
    with SingleTickerProviderStateMixin {
  static const MethodChannel _native =
      MethodChannel('io.github.petitprinc3.alchemy/native');

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  StreamSubscription<dynamic>? _subscription;

  _Step _step = _Step.idle;
  bool _isHumming = false;
  bool? _isConfigured;
  double _volume = 0;

  /// The recognition told that it is running
  bool _hasStarted = false;
  String? _message;
  Track? _track;

  @override
  void initState() {
    super.initState();
    // The native events are already followed by the downloads. Listening to
    // the channel a second time would cut them off.
    _subscription = downloadManager.serviceEvents.stream.listen(_onEvent);
    _configure();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    if (_step == _Step.listening) _native.invokeMethod<void>('acrCancel');
    _native.invokeMethod<void>('acrRelease');
    _pulse.dispose();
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

  void _show(_Step step, {String? message, Track? track}) {
    if (!mounted) return;
    setState(() {
      _step = step;
      _message = message;
      _track = track;
      if (step != _Step.listening) _volume = 0;
    });
    if (step == _Step.listening || step == _Step.searching) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.reset();
    }
  }

  void _stop([String? message]) => _show(_Step.idle, message: message);

  void _onEvent(dynamic event) {
    if (event is! Map || !mounted) return;
    switch (event['eventType']) {
      case 'acrVolume':
        _volume = ((event['volume'] as num?)?.toDouble() ?? 0).clamp(0, 1);
      case 'acrState':
        final dynamic state = event['data'];
        _isConfigured = state?['initialized'] as bool? ?? _isConfigured;
        if (state?['processing'] == true) {
          _hasStarted = true;
        } else if (_step == _Step.listening && _hasStarted) {
          // Ended without an answer
          _stop('Nothing recognized. Get closer to the sound.'.i18n);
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
    _show(_Step.listening);
    try {
      await _native.invokeMethod<void>('acrStart');
    } catch (e) {
      Logger.root.warning('ACRCloud not started: $e');
      _stop('The recognition did not work. Try again.'.i18n);
    }
  }

  Future<void> _onResult(String? json) async {
    Track? track;
    try {
      final dynamic result = jsonDecode(json ?? '{}');
      final dynamic metadata =
          result['status']?['code'] == 0 ? result['metadata'] : null;
      final dynamic music = (metadata?['music'] as List?)?.firstOrNull;
      final dynamic humming = (metadata?['humming'] as List?)?.firstOrNull;
      if (music != null) {
        // Some answers come with the video
        final Object? video =
            music['external_metadata']?['youtube']?['vid'];
        track = await _find(music) ??
            (video is String ? await catalog.track(video) : null);
      } else if (humming != null) {
        track = await _find(humming);
      }
    } catch (e) {
      Logger.root.warning('Recognized track not loaded: $e');
    }
    if (!mounted || _step != _Step.searching) return; // Cancelled meanwhile
    if (track == null) {
      _stop('Nothing recognized. Get closer to the sound.'.i18n);
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
    _show(_Step.found, track: track);
    cache.recognitionHistory
      ..removeWhere((t) => t.id == track!.id)
      ..add(track);
    await cache.save();
  }

  /// The recognized title, among those of YouTube Music.
  Future<Track?> _find(dynamic music) async {
    final String title = music['title'] ?? '';
    if (title.isEmpty) return null;
    final int? length = music['duration_ms'] as int?;
    final MusicMatch? found = await catalog.finder.findTrack(MusicMatch(
      title: title,
      artists: [
        for (final dynamic artist in music['artists'] as List? ?? const [])
          if (artist['name'] is String) artist['name'] as String,
      ],
      duration: length == null ? null : Duration(milliseconds: length),
    ));
    return found?.item as Track?;
  }

  double get _level => switch (_step) {
        _Step.idle => 0.16,
        _Step.listening => 0.3 + _volume * 0.4,
        _Step.searching => 0.5,
        _Step.found => 0.08,
      };

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool isDark = palette.brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            LiquidWave(
              color: Color.lerp(palette.background,
                  Theme.of(context).primaryColor, isDark ? 0.5 : 0.4)!,
              level: () => _level,
            ),
            SafeArea(
              child: Column(
                children: [
                  _topBar(),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 420),
                      switchInCurve: Curves.easeOutCubic,
                      child: _track == null
                          ? _catcher(palette)
                          : _found(_track!, palette),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() => SizedBox(
        height: 60,
        child: Row(
          children: [
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Close'.i18n,
              icon: const Icon(LineIcons.cross),
              iconSize: 20,
              onPressed: () => _track != null
                  ? _stop()
                  : Navigator.of(context, rootNavigator: true).maybePop(),
            ),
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
              onPressed: () => push(context, const RecognitionHistoryScreen()),
            ),
            const SizedBox(width: 8),
          ],
        ),
      );

  Widget _catcher(AlchemyPalette palette) => Column(
        key: const ValueKey('catcher'),
        children: [
          Expanded(
            child: Center(
              child: FittedBox(
                child: SizedBox.square(
                  dimension: 300,
                  child: CustomPaint(
                    painter: _RingsPainter(
                      _pulse,
                      Theme.of(context).primaryColor,
                    ),
                    child: Center(
                      child: Material(
                        color: Theme.of(context).primaryColor,
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _toggle,
                          child: SizedBox.square(
                            dimension: 172,
                            child: Icon(
                              _step == _Step.idle
                                  ? LineIcons.song_catcher
                                  : LineIcons.stop,
                              size: _step == _Step.idle ? 84 : 48,
                              color: Theme.of(context).colorScheme.onPrimary,
                              semanticLabel: _step == _Step.idle
                                  ? 'Tap to recognize'.i18n
                                  : 'Cancel'.i18n,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              children: [
                Text(
                  switch (_step) {
                    _Step.listening => 'Listening...'.i18n,
                    _Step.searching => 'Looks like we found something...'.i18n,
                    _ => 'Tap to recognize'.i18n,
                  },
                  textAlign: TextAlign.center,
                  style: displayStyle(18),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: Text(
                    _message ??
                        (_step == _Step.listening
                            ? 'Make sure your device can hear clearly'.i18n
                            : _isHumming
                                ? 'Sing or hum a few seconds of the tune.'.i18n
                                : 'Identify the music playing around you.'
                                    .i18n),
                    textAlign: TextAlign.center,
                    style: TextStyle(height: 1.35, color: palette.text),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: _step == _Step.idle && ServiceKey.canRecognizeHums ? 1 : 0,
            child: IgnorePointer(
              ignoring: _step != _Step.idle || !ServiceKey.canRecognizeHums,
              child: ChipRow<bool>(
                selected: _isHumming,
                onSelected: (value) {
                  setState(() {
                    _isHumming = value;
                    _isConfigured = null;
                    _message = null;
                  });
                  _configure();
                },
                labels: {
                  false: 'Music around'.i18n,
                  true: 'I sing or hum'.i18n,
                },
              ),
            ),
          ),
          const SizedBox(height: 36),
        ],
      );

  Widget _found(Track track, AlchemyPalette palette) => Column(
        key: ValueKey(track.id),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: FittedBox(child: Cover(track.image, size: 260)),
          ),
          const SizedBox(height: 26),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              track.title ?? '',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: displayStyle(21),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            track.artistString ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 18),
          ActionControls(track),
          const SizedBox(height: 18),
          SizedBox(
            height: 52,
            width: 200,
            child: PillButton(
              'Play'.i18n,
              icon: LineIcons.play,
              onPressed: () =>
                  GetIt.I<AudioPlayerHandler>().playFromTrackList(
                [track],
                track.id ?? '',
                QueueSource(
                  id: track.id,
                  text: 'Recognized'.i18n,
                  source: 'track',
                ),
              ),
            ),
          ),
          const SizedBox(height: 32),
          Text(
            'Powered by ACRCloud',
            style: TextStyle(fontSize: 12, color: palette.secondaryText),
          ),
          const SizedBox(height: 20),
        ],
      );
}

/// Circles leaving the button while it listens.
class _RingsPainter extends CustomPainter {
  final Animation<double> pulse;
  final Color color;
  _RingsPainter(this.pulse, this.color) : super(repaint: pulse);

  @override
  void paint(Canvas canvas, Size size) {
    if (!pulse.isAnimating) return;
    final Offset center = size.center(Offset.zero);
    for (int i = 0; i < 3; i++) {
      final double t = (pulse.value + i / 3) % 1;
      canvas.drawCircle(
        center,
        86 + 64 * Curves.easeOut.transform(t),
        Paint()..color = color.withValues(alpha: 0.32 * (1 - t)),
      );
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) => old.color != color;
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
