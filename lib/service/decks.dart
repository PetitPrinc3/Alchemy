import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logging/logging.dart';
import 'package:rxdart/rxdart.dart';

import 'queue_order.dart';
import 'sound.dart';

/// A player with its queue, and what its volume is made of.
class Deck {
  Deck(this.player);

  final AudioPlayer player;

  /// The random order of its queue
  final QueueOrder order = QueueOrder();

  List<AudioSource> get queue => player.audioSources;

  /// What it plays now needs this volume, to be as loud as the rest
  double _level = 1;

  /// Where it is in a fade
  double _fade = 1;

  Future<void> setLevel(double value) {
    _level = value;
    return _apply();
  }

  Future<void> _setFade(double value) {
    _fade = value;
    return _apply();
  }

  Future<void> _apply() async {
    final double volume = _level * _fade;
    if (volume != player.volume) await player.setVolume(volume);
  }

  /// Counts the queues that were asked for: only the last one matters
  int _loads = 0;

  /// Replaces the queue, and reads the track at [index] of it, no other. Plays it
  /// as soon as it can if [isPlayed]. Ends when it can be heard. False if it cannot,
  /// which the errors of the player explain, or if another queue takes its place
  /// meanwhile.
  Future<bool> load(List<AudioSource> sources,
      {int index = 0,
      Duration position = Duration.zero,
      List<int>? randomOrder,
      bool isPlayed = false}) async {
    final int load = ++_loads;
    if (sources.isEmpty) {
      await player.clearAudioSources();
      return false;
    }
    final List<AudioSource> queue = List.of(sources);
    await _open();
    if (load != _loads) return false;
    if (randomOrder != null) order.take(randomOrder);
    try {
      final Future<Duration?> loading = player.setAudioSources(
        queue,
        initialIndex: index,
        initialPosition: position,
        shuffleOrder: order,
      );
      if (isPlayed) {
        // Before that, it would play what it had, or load the new queue twice
        await Future.any([
          loading,
          player.processingStateStream
              .firstWhere((state) => state == ProcessingState.loading),
        ]);
        // Unless it was stopped
        if (load == _loads && player.processingState != ProcessingState.idle) {
          player.play().ignore();
        }
      }
      await loading;
      return true;
    } on PlayerInterruptedException {
      return false;
    } on PlayerException catch (e) {
      Logger.root.info('Track ${index + 1} of the queue not loaded: $e');
      return false;
    }
  }

  Future<void>? _opening;

  /// Opens the player of Android on a silence. When just_audio opens it for a
  /// queue, whatever is asked next waits for the first track of this queue, however
  /// long it takes: another track, chosen right after the app opens, was late.
  Future<void> _open() async {
    // Already open. Or on its way to another track after a failure: it would play
    // this silence
    if (player.androidAudioSessionId != null || player.playing) return;
    await (_opening ??= player
        .setAudioSource(
            SilenceAudioSource(duration: const Duration(milliseconds: 1)))
        .then<void>((_) {}, onError: (Object e) {
      Logger.root.info('Player not opened: $e');
    }).whenComplete(() => _opening = null));
  }

  /// Draws lots, the current track first.
  Future<void> shuffle() {
    order.draw();
    return _applyOrder();
  }

  /// Moves a track in the random order, from and to a place in this order.
  Future<void> moveInOrder(int from, int to) {
    order.move(from, to);
    return _applyOrder();
  }

  Future<void> _applyOrder() async {
    await player.shuffle();
    // Up to 0.10.6 at least, just_audio does not tell Android the new order: the
    // player went on with another track than the one on the screen. It only tells
    // it with a change of the queue. This one changes nothing.
    if (queue.isNotEmpty) await player.addAudioSources(const []);
  }
}

/// The queue of a deck when the other one was made ready to go on with it.
class _Ready {
  _Ready(this.deck, Deck from, this.index)
      : _queue = List.of(from.queue),
        _order = List.of(from.order.indices),
        _isShuffled = from.player.shuffleModeEnabled,
        _loopMode = from.player.loopMode;

  final Deck deck;
  final int index;
  final List<AudioSource> _queue;
  final List<int> _order;
  final bool _isShuffled;
  final LoopMode _loopMode;
  bool isLoaded = false;

  /// False as soon as anything changed: a track added, moved, removed...
  bool isStillFor(Deck from) =>
      index == from.player.nextIndex &&
      _isShuffled == from.player.shuffleModeEnabled &&
      _loopMode == from.player.loopMode &&
      listEquals(_queue, from.queue) &&
      (!_isShuffled || listEquals(_order, from.order.indices));
}

/// The players of the app. One does everything, except while a track fades into
/// the next one: a player cannot play two at once. The second one then takes over
/// the queue, and the first one only ends what it was playing.
class Decks {
  Decks(this._create, {required this.onSessions}) {
    _current = BehaviorSubject.seeded(_add());
  }

  final AudioPlayer Function() _create;

  /// Called with the audio sessions of the players, each time they change.
  final void Function(List<int> sessions) onSessions;

  late final BehaviorSubject<Deck> _current;
  final List<Deck> _all = [];
  final Map<Deck, int> _sessions = {};
  final List<StreamSubscription<int?>> _subscriptions = [];

  Deck? _spare;
  _Ready? _ready;
  Deck? _leaving;
  Timer? _fadeTimer;

  Deck _add() {
    final Deck deck = Deck(_create());
    _all.add(deck);
    _subscriptions.add(deck.player.androidAudioSessionIdStream.listen((id) {
      id == null ? _sessions.remove(deck) : _sessions[deck] = id;
      onSessions(_sessions.values.toList());
    }));
    return deck;
  }

  /// The one that has the queue.
  Deck get current => _current.value;

  /// A stream of the player that has the queue, whichever it is.
  Stream<T> follow<T>(Stream<T> Function(AudioPlayer player) stream) =>
      _current.switchMap((deck) => stream(deck.player));

  /// Both players are busy then.
  bool get isFading => _leaving != null;

  /// Whether the other player is on its way to this track of the queue.
  bool isPreparing(int index) {
    final _Ready? ready = _ready;
    return ready != null && ready.index == index && ready.isStillFor(current);
  }

  /// Loads the queue in the other player, at this track, without a sound. False
  /// if this track cannot be loaded. Not during a fade.
  Future<bool> prepare(int index, {required double level}) async {
    assert(!isFading);
    forget();
    final Deck from = current;
    final Deck deck = _spare ?? _add();
    _spare = null;
    final _Ready ready = _ready = _Ready(deck, from, index);
    deck._fade = 0;
    await deck.setLevel(level);
    final AudioPlayer player = deck.player;
    await player.setSpeed(1);
    await player.setLoopMode(ready._loopMode);
    await player.setShuffleModeEnabled(ready._isShuffled);
    if (!identical(_ready, ready)) return true;
    ready.isLoaded = await deck.load(
      [
        // One source cannot belong to two players
        for (final AudioSource source in ready._queue)
          AudioSource.uri((source as UriAudioSource).uri, tag: source.tag),
      ],
      index: index,
      randomOrder: ready._order,
    );
    // Interrupted because it is not wanted anymore: not its fault
    if (ready.isLoaded || !identical(_ready, ready)) return true;
    Logger.root.info('The next track is not ready for a fade');
    forget();
    return false;
  }

  /// The other player is not needed after all.
  void forget() {
    final _Ready? ready = _ready;
    if (ready == null) return;
    _ready = null;
    _putAway(ready.deck);
  }

  void _putAway(Deck deck) {
    // Lets go of what it had loaded, not of the player itself
    deck.player.stop().ignore();
    _spare = deck;
  }

  /// Goes on with the next track, on the other player, while the present one
  /// fades. False if it is not ready: the player then goes on by itself.
  Future<bool> cross(Duration length) async {
    final _Ready? ready = _ready;
    final Deck from = current;
    if (ready == null ||
        !ready.isLoaded ||
        !ready.isStillFor(from) ||
        !from.player.playing ||
        ready.deck.player.processingState != ProcessingState.ready) {
      forget();
      return false;
    }
    cut();
    _ready = null;
    final Deck deck = ready.deck;
    deck.player.play().ignore();
    // Whoever follows the players must not see it paused
    await deck.player.playingStream.firstWhere((isPlaying) => isPlaying);
    if (!from.player.playing || !identical(from, current)) {
      _putAway(deck);
      return false;
    }
    _leaving = from;
    _current.add(deck);

    final Stopwatch time = Stopwatch()..start();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      final double progress =
          time.elapsedMicroseconds / length.inMicroseconds;
      if (progress >= 1) return cut();
      final (double leaving, double coming) = fadeAt(progress);
      from._setFade(leaving).ignore();
      deck._setFade(coming).ignore();
    });
    return true;
  }

  /// Ends the fade now, if there is one.
  void cut() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    final Deck? leaving = _leaving;
    if (leaving == null) return;
    _leaving = null;
    current._setFade(1).ignore();
    _putAway(leaving);
  }

  Future<void> dispose() async {
    _fadeTimer?.cancel();
    for (final StreamSubscription<int?> subscription in _subscriptions) {
      await subscription.cancel();
    }
    for (final Deck deck in _all) {
      await deck.player.dispose();
    }
    await _current.close();
  }
}
