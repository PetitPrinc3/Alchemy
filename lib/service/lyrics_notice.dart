import 'dart:async';

import 'package:alchemy_surfaces/alchemy_surfaces.dart';
import 'package:audio_service/audio_service.dart';
import 'package:logging/logging.dart';

import '../api/definitions.dart';

/// Sends the words of what plays to the notifications and the lock screen. Only
/// timed ones: they show the line that is sung.
class LyricsNotice {
  LyricsNotice(this._native, {required this.lyricsOf});

  final AlchemySurfaces _native;
  final Future<Lyrics?> Function(Track track) lyricsOf;

  bool _isOn = false;
  MediaItem? _item;
  PlaybackState _state = PlaybackState();

  /// Of the song whose words are shown, or looked for
  String? _id;
  Timer? _search;
  bool _isShown = false;

  /// What the notification follows on its own, to only correct it
  ({DateTime at, Duration position, double speed, bool isPlaying, bool isMoving})?
      _place;

  void follow(Stream<MediaItem?> items, Stream<PlaybackState> states) {
    items.listen((item) {
      _item = item;
      _onItem();
    });
    states.listen((state) {
      _state = state;
      _sendPlace();
    });
  }

  bool get isOn => _isOn;
  set isOn(bool value) {
    if (value == _isOn) return;
    _isOn = value;
    _onItem();
  }

  /// Not the podcasts, nor the tracks to guess
  static bool _hasWords(MediaItem item) =>
      item.id != '0' && item.extras?['showUrl'] == null;

  void _onItem() {
    final MediaItem? item = _item;
    final String? id = _isOn && item != null && _hasWords(item) ? item.id : null;
    if (id == _id) return;
    _id = id;
    _search?.cancel();
    if (id == null) return _remove();
    // The words of the last song go at once
    if (_isShown) _show(item!, null);
    // Not for each track when they are skipped quickly
    _search = Timer(const Duration(milliseconds: 500), () => _find(item!));
  }

  Future<void> _find(MediaItem item) async {
    final Lyrics? lyrics = await lyricsOf(Track.fromMediaItem(item));
    if (_id != item.id) return;
    final List<({Duration start, String text})> lines = [
      for (final SynchronizedLyric line in lyrics?.syncedLyrics ?? const [])
        if (line.offset case final Duration start)
          (start: start, text: line.text ?? ''),
    ]..sort((a, b) => a.start.compareTo(b.start));
    lines.length < 2 ? _remove() : _show(item, lines);
  }

  void _show(MediaItem item, List<({Duration start, String text})>? lines) {
    _isShown = true;
    _place = null;
    _send(() => _native.setLyrics(LyricsSnapshot(
          title: item.title,
          duration: item.duration ?? Duration.zero,
          lines: lines,
        )));
    _sendPlace();
  }

  void _remove() {
    if (!_isShown) return;
    _isShown = false;
    _place = null;
    _send(() => _native.setLyrics(null));
  }

  void _sendPlace() {
    if (!_isShown) return;
    final DateTime now = DateTime.now();
    final Duration position = _state.position;
    final double speed = _state.speed;
    final AudioProcessingState step = _state.processingState;
    final bool isPlaying = _state.playing &&
        step != AudioProcessingState.idle &&
        step != AudioProcessingState.error &&
        step != AudioProcessingState.completed;
    final bool isMoving = isPlaying && step == AudioProcessingState.ready;

    final last = _place;
    if (last != null &&
        last.isPlaying == isPlaying &&
        last.isMoving == isMoving &&
        last.speed == speed) {
      final Duration expected = isMoving
          ? last.position + now.difference(last.at) * speed
          : last.position;
      if ((position - expected).abs() < const Duration(milliseconds: 200)) {
        return;
      }
    }
    _place = (
      at: now,
      position: position,
      speed: speed,
      isPlaying: isPlaying,
      isMoving: isMoving,
    );
    _send(() => _native.setLyricsPlace(
          position: position,
          speed: speed,
          isPlaying: isPlaying,
          isMoving: isMoving,
        ));
  }

  Future<void> _send(Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      Logger.root.warning('Lyrics not shown out of the app: $e');
    }
  }
}
