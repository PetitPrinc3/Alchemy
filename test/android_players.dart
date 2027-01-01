import 'dart:async';

import 'package:flutter/services.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// The players of just_audio on Android, without Android nor sound. They answer
/// as its AudioPlayer.java and ExoPlayer do, their oddities included: this is
/// what has to be looked at again when just_audio changes.
class AndroidPlayers extends JustAudioPlatform {
  /// The ones that are open
  final List<AndroidPlayer> open = [];

  /// Each track that a player started to read: a request to YouTube for the app
  final List<String> read = [];

  /// These cannot be read
  final Set<String> broken = {};
  Duration readTime = const Duration(milliseconds: 20);
  int _sessions = 0;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final AndroidPlayer player = AndroidPlayer(request.id, this, ++_sessions);
    open.add(player);
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
      DisposePlayerRequest request) async {
    for (final AndroidPlayer player
        in open.where((p) => p.id == request.id).toList()) {
      player._close();
      open.remove(player);
    }
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
          DisposeAllPlayersRequest request) async =>
      DisposeAllPlayersResponse();
}

class AndroidPlayer extends AudioPlayerPlatform {
  AndroidPlayer(super.id, this._all, this.session);

  static const Duration length = Duration(minutes: 3);

  final AndroidPlayers _all;
  final int session;
  final StreamController<PlaybackEventMessage> _events =
      StreamController.broadcast();

  List<String> _queue = [];
  List<int> _order = [];
  int index = 0;
  bool isPlaying = false;
  bool _isShuffled = false;
  LoopModeMessage _loopMode = LoopModeMessage.off;
  double volume = 1;
  ProcessingStateMessage state = ProcessingStateMessage.idle;
  Duration _position = Duration.zero;
  Timer? _reading;
  Completer<LoadResponse>? _load;
  int? _errorCode;

  String? get track => index < _queue.length ? _queue[index] : null;

  /// Its queue, as it plays it
  List<String> get tracks =>
      _isShuffled ? [for (final int i in _order) _queue[i]] : List.of(_queue);

  bool get isHeard =>
      isPlaying && state == ProcessingStateMessage.ready && volume > 0;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void _tell() {
    if (_events.isClosed) return;
    _events.add(PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: _position,
      bufferedPosition: _position,
      duration: state == ProcessingStateMessage.ready ? length : null,
      icyMetadata: null,
      currentIndex: index,
      androidAudioSessionId: session,
      errorCode: _errorCode,
      errorMessage: _errorCode == null ? null : 'Source error',
    ));
  }

  void _close() {
    _reading?.cancel();
    _events.close();
    isPlaying = false;
  }

  static String _nameOf(AudioSourceMessage source) => switch (source) {
        UriAudioSourceMessage(:final uri) => Uri.parse(uri).pathSegments.last,
        _ => '', // A silence
      };

  // ---- What it reads ----

  void _start(int place, Duration position) {
    _reading?.cancel();
    index = place;
    _position = position;
    _errorCode = null;
    if (state != ProcessingStateMessage.loading) {
      state = ProcessingStateMessage.buffering;
    }
    final String name = track!;
    if (name.isNotEmpty) _all.read.add(name);
    _tell();
    _reading = Timer(name.isEmpty ? Duration.zero : _all.readTime, () {
      final Completer<LoadResponse>? load = _load;
      _load = null;
      if (_all.broken.contains(name)) {
        state = ProcessingStateMessage.idle;
        _errorCode = 0;
        _tell();
        load?.completeError(PlatformException(code: '0'));
      } else {
        state = ProcessingStateMessage.ready;
        _tell();
        load?.complete(LoadResponse(duration: length));
      }
    });
  }

  int? get _next {
    if (_loopMode == LoopModeMessage.one) return index;
    final List<int> order =
        _isShuffled ? _order : List.generate(_queue.length, (i) => i);
    final int place = order.indexOf(index) + 1;
    if (place < order.length) return order[place];
    return _loopMode == LoopModeMessage.all ? order.first : null;
  }

  /// The track ends: goes on by itself, with what it thinks is the next one.
  void finish() {
    final int? next = _next;
    if (next != null) return _start(next, Duration.zero);
    _end();
  }

  void _end() {
    _reading?.cancel();
    state = ProcessingStateMessage.completed;
    _tell();
  }

  @override
  Future<LoadResponse> load(LoadRequest request) {
    index = request.initialIndex ?? 0;
    final Completer<LoadResponse>? former = _load;
    if (former != null) {
      _errorCode = 10000000;
      _tell();
      former.completeError(PlatformException(code: '10000000'));
    }
    final ConcatenatingAudioSourceMessage queue =
        request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    _queue = queue.children.map(_nameOf).toList();
    _order = List.of(queue.shuffleOrder);
    state = ProcessingStateMessage.loading;
    final Completer<LoadResponse> load = _load = Completer();
    _start(index, request.initialPosition ?? Duration.zero);
    return load.future;
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    isPlaying = true;
    _tell();
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    isPlaying = false;
    _tell();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    // It does not listen then
    if (state != ProcessingStateMessage.idle &&
        state != ProcessingStateMessage.loading) {
      _start(request.index ?? index, request.position ?? Duration.zero);
    }
    return SeekResponse();
  }

  // ---- Its queue ----

  void _change(List<int> order, void Function() change) {
    final int before = _queue.length;
    final String? current = track;
    change();
    _order = List.of(order);
    if (_queue.isEmpty) {
      index = 0;
      if (before > 0 && state != ProcessingStateMessage.idle) _end();
      return;
    }
    final int place = current == null ? -1 : _queue.indexOf(current);
    if (place != -1) {
      index = place;
      _tell();
    } else if (state != ProcessingStateMessage.idle) {
      // Reads at once what takes the place of the current track
      _start(index.clamp(0, _queue.length - 1), Duration.zero);
    }
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
      ConcatenatingInsertAllRequest request) async {
    _change(request.shuffleOrder,
        () => _queue.insertAll(request.index, request.children.map(_nameOf)));
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
      ConcatenatingRemoveRangeRequest request) async {
    _change(request.shuffleOrder,
        () => _queue.removeRange(request.startIndex, request.endIndex));
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
      ConcatenatingMoveRequest request) async {
    _change(
        request.shuffleOrder,
        () => _queue.insert(
            request.newIndex, _queue.removeAt(request.currentIndex)));
    return ConcatenatingMoveResponse();
  }

  /// It looks for the source that has this order among those it made, and the
  /// queue as a whole is not one of them: nothing happens.
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
          SetShuffleOrderRequest request) async =>
      SetShuffleOrderResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
      SetShuffleModeRequest request) async {
    _isShuffled = request.shuffleMode == ShuffleModeMessage.all;
    return SetShuffleModeResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    _loopMode = request.loopMode;
    return SetLoopModeResponse();
  }

  // ---- The rest ----

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async {
    volume = request.volume;
    return SetVolumeResponse();
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
          SetSkipSilenceRequest request) async =>
      SetSkipSilenceResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
          SetAndroidAudioAttributesRequest request) async =>
      SetAndroidAudioAttributesResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    _close();
    return DisposeResponse();
  }
}
