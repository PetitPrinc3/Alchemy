import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:get_it/get_it.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:alchemy/utils/connectivity.dart';
import 'package:rxdart/rxdart.dart';

import '../api/cache.dart';
import '../api/catalog.dart';
import '../api/episode_progress.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../api/lastfm.dart';
import '../api/library_finder.dart';
import '../api/listening.dart';
import '../api/music_library.dart';
import '../api/phone_library.dart';
import '../api/user_library.dart';
import '../api/waiting.dart';
import '../api/youtube_podcasts.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../ui/android_auto.dart';
import '../ui/cached_image.dart';
import '../ui/player_screen.dart' show PlayerCover;
import '../ui/theme.dart';
import '../utils/data_use.dart';
import '../utils/json_file.dart';
import '../utils/mediaitem_converter.dart';
import 'decks.dart';
import 'equalizer.dart';
import 'loudness.dart';
import 'sleep_watch.dart';
import 'sound.dart';
import 'surfaces.dart';

Future<AudioPlayerHandler> initAudioService() async {
  // What Android refuses to the player is only said there
  AudioService.asyncError.listen(
      (Object e) => Logger.root.warning('From the service of the player: $e'));
  return await AudioService.init(
    builder: () => AudioPlayerHandler(),
    cacheManager: imagesDatabase.files,
    config: AudioServiceConfig(
      // The name of an existing channel cannot be changed, hence a new one
      androidNotificationChannelId: 'alchemy.playback',
      androidNotificationChannelName: 'Playback'.i18n,
      androidNotificationChannelDescription:
          'Controls of the track being played'.i18n,
      androidNotificationIcon: 'drawable/ic_logo',
      androidNotificationClickStartsActivity: true,
      notificationColor: AlchemyColors.liquid,
      // Can be swiped away once paused
      androidNotificationOngoing: false,
      // Android would not let it come back by itself, after a call for instance:
      // it leaves later, see PlaybackGuard
      androidStopForegroundOnPause: false,
      // Large enough for the lock screen, small enough to be sent to the system
      artDownscaleWidth: 640,
      artDownscaleHeight: 640,
      rewindInterval: AudioPlayerHandler.jumpLength,
      fastForwardInterval: AudioPlayerHandler.jumpLength,
      androidBrowsableRootExtras: const {
        AndroidContentStyle.supportedKey: true,
        AndroidContentStyle.browsableHintKey:
            AndroidContentStyle.gridItemHintValue,
        AndroidContentStyle.playableHintKey:
            AndroidContentStyle.gridItemHintValue,
        // Shows the search button in the car
        'android.media.browse.SEARCH_SUPPORTED': true,
      },
    ),
  );
}

class AudioPlayerHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  AudioPlayerHandler() {
    _init();
  }

  final AndroidAuto _androidAuto =
      AndroidAuto(); // Create an instance of AndroidAuto

  // for some reason, dart can decide not to respect the 'await' due to weird task sceduling ...
  final Completer<void> _playerInitializedCompleter = Completer<void>();
  late final Decks _decks;
  AudioPlayer get _player => _decks.current.player;
  // Prevent MediaItem change while shuffling or otherwise rearranging the queue by just_audio internals
  bool _rearranging = false;

  /// What changed meanwhile was not shown: to look at it again
  final BehaviorSubject<void> _settled = BehaviorSubject.seeded(null);

  LastFm? _lastFm;
  final Completer<void> _queueRestored = Completer<void>();
  // Last logged track id
  String? _loggedTrackId;

  QueueSource? queueSource;
  StreamSubscription? _queueStateSub;
  StreamSubscription? _mediaItemSub;
  final BehaviorSubject<QueueState> _queueStateSubject =
      BehaviorSubject<QueueState>();
  Stream<QueueState> get queueStateStream => _queueStateSubject.stream;
  QueueState get queueState => _queueStateSubject.value;
  int currentIndex = 0;
  int _requestedIndex = -1;

  /// Counts the queues that were asked for: only the last one matters
  int _loads = 0;

  /// Of the buttons on both sides of the play button, for a podcast
  static const Duration jumpLength = Duration(seconds: 10);
  Timer? _episodeTimer;
  Timer? _awakeTimer;
  final SleepWatch _sleep = SleepWatch();
  Timer? _endTimer;

  Future<void> _init() async {
    await _startSession();
    _playerInitializedCompleter.complete();

    // Broadcast the current queue when just_audio sequence changes.
    // Only emit value when MediaItem list contents is different from previous queue
    final StreamController<void> found = StreamController.broadcast();
    waiting.addListener(() => found.add(null));
    Rx.combineLatest2(_decks.follow((player) => player.sequenceStateStream),
            found.stream.startWith(null), (state, _) => state)
        .map((state) {
          try {
            return [
              for (final IndexedAudioSource source in state.effectiveSequence)
                // Not the silence that opens the player
                if (source.tag case final MediaItem item) _asFound(item),
            ];
          } catch (e) {
            if (e is RangeError) {
              // This is caused by just_audio not updating the currentIndex first in the _broadcastSequence method.
              // Because in shufflemode it's out of range after removing items from the playlist.
              // Might be fixed in future
              Logger.root.severe(
                  'RangeError occurred while accessing effectiveSequence: $e');
              // Return null to indicate that the queue could/should not be broadcasted
              return null;
            }
            rethrow;
          }
        })
        .whereType<List<MediaItem>>() // Filter out null values (error occured).
        .distinct((a, b) => listEquals(a, b))
        .pipe(queue);

    // Update current QueueState
    _queueStateSub = Rx.combineLatest3<List<MediaItem>, PlaybackState,
            List<int>, QueueState>(
      queue,
      playbackState,
      _decks
          .follow((player) => player.shuffleIndicesStream)
          .whereType<List<int>>(),
      (queue, playbackState, shuffleIndices) => QueueState(
        queue,
        playbackState.queueIndex,
        playbackState.shuffleMode == AudioServiceShuffleMode.all
            ? shuffleIndices
            : null,
        playbackState.repeatMode,
        playbackState.shuffleMode,
      ),
    )
        .where(
          (state) =>
              state.shuffleIndices == null ||
              state.queue.length == state.shuffleIndices!.length,
        )
        .distinct()
        .listen(_queueStateSubject.add);

    // Broadcast media item changes after track or position in queue change,
    // only emit value when different from previous item
    _mediaItemSub =
        Rx.combineLatest4<int?, List<MediaItem>, bool, void, MediaItem?>(
            _decks.follow((player) => player.currentIndexStream),
            queue,
            _decks.follow((player) => player.shuffleModeEnabledStream),
            _settled, (index, queue, shuffleModeEnabled, _) {
      // Don't broadcast while shuffling to avoid intermediate MediaItem change
      if (_rearranging) return null;

      // Prevent broadcasting first item from new queue when other index is requested
      if (_requestedIndex != -1 && _requestedIndex != index) return null;

      final queueIndex = _getQueueIndex(
        index ?? 0,
        shuffleModeEnabled: shuffleModeEnabled,
      );
      return (queueIndex < queue.length) ? queue[queueIndex] : null;
    }).whereType<MediaItem>().distinct().listen((item) {
      // Change track
      mediaItem.add(_withLocalCover(item));
      unawaited(_findPhoneCover(item));

      final int queueIndex = queue.value.indexOf(item);
      final int queueLength = queue.value.length;

      if (queueLength - queueIndex == 1) {
        Logger.root.info('loaded last track of queue, adding more tracks');
        unawaited(_onQueueEnd());
      }

      _lookAhead(queueIndex);
      _prepareNext();
      _notReady = null;
      _tuneTo(item);
      _followListening(item);
      _resumeEpisode(item);
      //Save queue
      _scheduleQueueSave();
      //Add to history
      _addToHistory(item);
    });

    // Some lists do not tell how long a track is: the player finds out
    _decks
        .follow((player) => player.durationStream)
        .whereType<Duration>()
        .listen((duration) {
      final MediaItem? item = mediaItem.value;
      if (item != null &&
          item.id == _loadedItem?.id &&
          (item.duration ?? Duration.zero) == Duration.zero) {
        mediaItem.add(item.copyWith(duration: duration));
      }
    });

    // Propagate all events from the audio player to AudioService clients.
    _decks
        .follow((player) => player.playbackEventStream)
        .listen(_broadcastState, onError: (Object _) {});
    _decks.follow((player) => player.errorStream).listen(_onPlaybackError);

    // Android silences who loses its place, see PlaybackGuard: to know why
    _decks
        .follow((player) => player.processingStateStream)
        .distinct()
        .where((state) => state == ProcessingState.idle && _player.playing)
        .listen((_) => Logger.root.warning('The player is empty while playing'));

    // The heart of the notification follows the one of the app
    musicLibrary.addListener(() => _broadcastState(_player.playbackEvent));

    _decks
        .follow((player) => player.shuffleModeEnabledStream)
        .listen((enabled) => _broadcastState(_player.playbackEvent));

    _decks
        .follow((player) => player.loopModeStream)
        .listen((mode) => _broadcastState(_player.playbackEvent));

    // Every now and then too: Android may close the app without a warning
    _decks
        .follow((player) => player.playingStream)
        .distinct()
        .listen((isPlaying) {
      Logger.root.info(isPlaying ? 'Playing' : 'Paused');
      isPlaying ? _listened.start() : _listened.stop();
      if (isPlaying) {
        unawaited(applySound());
        _watchEnd();
      } else {
        _endTimer?.cancel();
        // The track that was leaving does not come back with the other one
        _decks.cut();
        // Android can close the app without a word from there
        _scheduleQueueSave(const Duration(milliseconds: 500));
      }
      _awakeTimer?.cancel();
      _checkAwake();
      if (isPlaying) {
        _sleep.start();
        _awakeTimer = Timer.periodic(SleepWatch.beat, (_) => _checkAwake());
      } else {
        _sleep.stop();
      }
      _episodeTimer?.cancel();
      if (isPlaying) {
        _episodeTimer = Timer.periodic(
            const Duration(seconds: 10), (_) => _saveEpisode());
      } else {
        _saveEpisode();
        unawaited(episodeProgress.flush());
      }
    });

    _decks.follow((player) => player.processingStateStream).listen((state) {
      if (state == ProcessingState.ready) _failures = 0;
      if (state == ProcessingState.completed && _player.playing) {
        final MediaItem? last = _loadedItem;
        if (last != null && isPodcast(last) && !isListeningPrivately.value) {
          episodeProgress.finish(last.id, _player.duration ?? last.duration);
        }
        final int first = _player.effectiveIndices.firstOrNull ?? 0;
        stop();
        _player.seek(Duration.zero, index: first);
      }
    });
  }

  @override
  Future<void> play() async {
    // Started by the car, a widget or a headset: the queue may not be back yet
    if (queue.value.isEmpty) {
      await _queueRestored.future
          .timeout(const Duration(seconds: 8), onTimeout: () {});
    }
    if (_player.audioSources.isEmpty) return;
    unawaited(_player.play());

    //Scrobble to LastFM
    MediaItem? newMediaItem = mediaItem.value;
    if (newMediaItem != null && newMediaItem.id != _loggedTrackId) {
      // Add to history if new track
      _addToHistory(newMediaItem);
    }
  }

  @override
  Future<void> playFromMediaId(String mediaId,
      [Map<String, dynamic>? extras]) async {
    // Check if the mediaId is for Android Auto
    if (mediaId.startsWith(AndroidAuto.prefix)) {
      // Forward the event to Android Auto
      try {
        await _androidAuto.playItem(mediaId);
      } catch (e, st) {
        Logger.root.warning('Could not play $mediaId', e, st);
        _showError("This can't be played right now.".i18n);
      }
      return;
    }

    // Handle other mediaIds by seeking to the appropriate item in the queue
    final index = queue.value.indexWhere((item) => item.id == mediaId);
    if (index != -1) {
      await skipToQueueItem(index);
    } else {
      Logger.root.severe('playFromMediaId: MediaItem not found');
    }
  }

  /// "Ok Google, play Daft Punk on Alchemy"
  @override
  Future<void> playFromSearch(String query,
      [Map<String, dynamic>? extras]) async {
    try {
      await _androidAuto.playSearch(query);
    } catch (e, st) {
      Logger.root.warning('Could not play the search "$query"', e, st);
      _showError('Nothing found'.i18n);
    }
  }

  @override
  Future<List<MediaItem>> search(String query,
          [Map<String, dynamic>? extras]) =>
      _androidAuto.search(query);

  static const String favoriteAction = 'favorite';
  static const String shuffleAction = 'shuffle';
  static const String backAction = 'back';
  static const String forwardAction = 'forward';

  /// Buttons of the notification, of the widgets and of the car.
  @override
  Future<dynamic> customAction(String name,
      [Map<String, dynamic>? extras]) async {
    switch (name) {
      case favoriteAction:
        final MediaItem? item = mediaItem.value;
        if (item == null || isPodcast(item)) return;
        final Track track = Track.fromMediaItem(item);
        await musicLibrary.loveTrack(track, !musicLibrary.isTrackLoved(track));
      case shuffleAction:
        await toggleShuffle();
      case backAction:
        await rewind();
      case forwardAction:
        await fastForward();
    }
  }

  static bool isPodcast(MediaItem item) => item.extras?['showUrl'] != null;

  // ---- Podcasts: each episode goes on from where it was left ----

  /// What the player is on. Unlike [mediaItem], which comes a bit later, it
  /// always goes with the position.
  MediaItem? get _loadedItem {
    final int? index = _player.currentIndex;
    final List<IndexedAudioSource> sources = _player.sequence;
    if (index == null || index < 0 || index >= sources.length) return null;
    final Object? item = sources[index].tag;
    return item is MediaItem ? _asFound(item) : null;
  }

  // ---- Tracks of another service: found when their turn comes ----

  final Map<String, MediaItem> _found = {};

  /// What a track of another service turned out to be, once it is known.
  MediaItem _asFound(MediaItem item) {
    if (!Waiting.owns(item.id)) return item;
    final Track? track = waiting.trackOf(item.id);
    return track == null ? item : _found[item.id] ??= track.toMediaItem();
  }

  /// Finds this track and the next ones, so that nothing waits between them.
  void _lookAhead(int index) {
    if (network.isOffline) return;
    for (final MediaItem item in queue.value.skip(max(0, index)).take(3)) {
      if (Waiting.owns(item.id)) waiting.find(item.id).ignore();
    }
  }

  /// Finds the audio of something that is likely to be played soon, and reads its
  /// first seconds: it then starts at once. Looking for it takes a second or two
  /// otherwise, when somebody waits. Less than that on mobile data, see [DataUse].
  Future<void> getReady(MediaItem item, {bool isNext = false}) async {
    if (network.isOffline || PhoneLibrary.owns(item.id)) return;
    try {
      await dataUse.check();
      final Ahead ahead = dataUse.ahead(isNext: isNext);
      if (ahead == Ahead.nothing) return;
      String? id = item.id;
      final String? episode = item.extras?['showUrl'] as String?;
      if (episode != null) {
        // From a feed, it comes straight from who makes it
        if (musicLibrary.isOnDevice(id)) return;
        id = YouTubePodcasts.videoOf(episode);
      } else if (Waiting.owns(id)) {
        id = (await waiting.find(id) as Track?)?.id;
      }
      if (id == null) return;
      await surfaces.prepare(id, isAddressOnly: ahead == Ahead.address);
    } catch (e) {
      Logger.root.info('${item.title} is not ready: $e');
    }
  }

  /// What the user asked for and does not hear yet: the id of a track, of a mix...
  final BehaviorSubject<Set<String>> starting =
      BehaviorSubject.seeded(const {});
  int _starts = 0;

  /// The id of a mix in [starting].
  static String keyOf(Mix mix) => 'mix:${mix.flowType ?? mix.id}';

  /// Tells that something starts as soon as it is asked for, whatever has to be
  /// looked for first. Another one takes its place.
  Future<void> start(String? key, Future<void> Function() load) async {
    final int start = ++_starts;
    starting.add({...starting.value.where((k) => k.startsWith('mix:')), ?key});
    try {
      await load().timeout(const Duration(seconds: 30), onTimeout: () {});
    } finally {
      if (start == _starts) starting.add(const {});
    }
  }

  /// Whether the user waits for the sound. A short pause of the network is not
  /// worth a sign.
  Stream<bool> get isWaiting => Rx.combineLatest2(starting, playbackState,
          (Set<String> asked, PlaybackState state) {
        final bool isLoading =
            state.processingState == AudioProcessingState.loading ||
                state.processingState == AudioProcessingState.buffering;
        return asked.isNotEmpty || isLoading && !state.playing
            ? Duration.zero
            : isLoading
                ? const Duration(milliseconds: 500)
                : null;
      }).distinct().switchMap((Duration? delay) => delay == null
          ? Stream.value(false)
          : delay == Duration.zero
              ? Stream.value(true)
              : Rx.timer(true, delay)).distinct();

  Timer? _aheadTimer;

  /// Once this one is really listened to: the next one is a tap away.
  void _prepareNext() {
    _aheadTimer?.cancel();
    _aheadTimer = Timer(const Duration(seconds: 4), () {
      final int? next = _player.nextIndex;
      if (!_player.playing || next == null) return;
      final AudioSource? source = _player.audioSources.elementAtOrNull(next);
      final Object? item = source is IndexedAudioSource ? source.tag : null;
      if (item is! MediaItem) return;
      unawaited(getReady(item, isNext: true));
      // On a slow network, its cover needs all this time
      unawaited(PlayerCover.fetch(item));
    });
  }

  // ---- What is listened to, for the mixes and the recap ----

  final Stopwatch _listened = Stopwatch();
  MediaItem? _listenedItem;

  /// Null when it stops.
  void _followListening(MediaItem? item) {
    final MediaItem? previous = _listenedItem;
    // The same one, under its real name now
    final bool isSame = previous != null &&
        item != null &&
        (item.id == previous.id || waiting.idNow(previous.id) == item.id);
    _listenedItem = item;
    if (isSame) return;
    if (previous != null && _isRemembered(previous)) {
      listening.heard(Track.fromMediaItem(previous), _listened.elapsed);
    }
    _listened.reset();
  }

  /// Not podcasts, nor blind tests, nor what the user wants to keep for himself.
  static bool _isRemembered(MediaItem item) =>
      settings.keepHistory &&
      !isListeningPrivately.value &&
      item.id != '0' &&
      !isPodcast(item);

  void _saveEpisode() {
    // While another queue is loading, the position belongs to nothing
    if (_requestedIndex != -1) return;
    final MediaItem? item = _loadedItem;
    if (item == null || !isPodcast(item) || isListeningPrivately.value) return;
    episodeProgress.save(
        item.id, _player.position, _player.duration ?? item.duration,
        about: () => ShowEpisode.fromMediaItem(item));
  }

  /// The player went to this episode by itself, at its beginning.
  void _resumeEpisode(MediaItem item) {
    if (!isPodcast(item) || _requestedIndex != -1) return;
    final Duration start = episodeProgress.startOf(item.id);
    if (start == Duration.zero || _player.position > const Duration(seconds: 3)) {
      return;
    }
    unawaited(_player.seek(start));
  }

  /// Where a source of the player starts, in the order it was given.
  Duration _startOf(int index) {
    final AudioSource source = _player.audioSources[index];
    final Object? item = source is IndexedAudioSource ? source.tag : null;
    return item is MediaItem && isPodcast(item)
        ? episodeProgress.startOf(item.id)
        : Duration.zero;
  }

  // ---- How it sounds: speed, volume, and one track into the next ----

  /// Sets the speed and the volume that this one needs.
  Future<void> _tuneTo(MediaItem item) async {
    final Deck deck = _decks.current;
    final double speed = isPodcast(item) ? settings.podcastSpeed : 1;
    if (deck.player.speed != speed) unawaited(deck.player.setSpeed(speed));
    // Nothing is asked to anyone for a track that only waits there
    if (!deck.player.playing || Waiting.owns(item.id)) return;
    final double level = await _levelOf(item);
    // Something else plays by now
    if (!identical(deck, _decks.current) || _loadedItem?.id != item.id) return;
    await deck.setLevel(level);
  }

  Future<double> _levelOf(MediaItem item) async {
    if (!settings.sameVolume) return 1;
    final double? loudness = await loudnessFinder.of(item);
    // What is spoken is made quieter than music, and never measured by its feed
    return isPodcast(item)
        ? volumeFor(loudness, unknown: targetLoudness)
        : volumeFor(loudness);
  }

  /// To call when one of these settings changes.
  Future<void> applySound() async {
    final MediaItem? item = _loadedItem;
    if (item != null) await _tuneTo(item);
  }

  /// Of the podcasts. Music is always played as it was made.
  @override
  Future<void> setSpeed(double speed) async {
    settings.podcastSpeed = speedOf(speed);
    await applySound();
    await settings.save();
  }

  /// When the end is this close, and the length of the fade, the next track is
  /// made ready
  static const Duration _headStart = Duration(seconds: 15);

  /// The one that could not be made ready: not tried again from this track
  String? _notReady;

  /// Follows the time that is left, less closely when there is a lot of it.
  /// Nothing says it when Android stops the music: the log has to.
  void _checkAwake() {
    final DateTime? since = _sleep.check();
    if (since != null) {
      Logger.root.severe('The app was asleep since $since, while playing');
    }
    surfaces
        .checkPlayback()
        .catchError((Object e) => Logger.root.warning('Not checked: $e'));
  }

  void _watchEnd() {
    _endTimer?.cancel();
    if (!_player.playing) return;
    _endTimer = Timer(_prepareEnd() ?? const Duration(seconds: 5), _watchEnd);
  }

  Duration? get _timeLeft {
    final Duration? length = _player.duration;
    if (length == null || _player.processingState != ProcessingState.ready) {
      return null;
    }
    return length - _player.position;
  }

  MediaItem? get _nextItem {
    final int? index = _player.nextIndex;
    final List<IndexedAudioSource> sources = _player.sequence;
    if (index == null || index >= sources.length) return null;
    final Object? item = sources[index].tag;
    return item is MediaItem ? _asFound(item) : null;
  }

  /// Gets the next track ready, when it is time to. Returns when to look again.
  Duration? _prepareEnd() {
    final Duration? left = _timeLeft;
    final MediaItem? next = _nextItem;
    if (left == null || next == null) return null;
    final Duration? fade = _fadeInto(next);
    final Duration start = _headStart + (fade ?? Duration.zero);
    if (left > start) {
      _decks.forget(); // Sent back, or another queue
      return left - start < const Duration(seconds: 5) ? left - start : null;
    }
    // The player has read it ahead by now: its level is known at once
    if (settings.sameVolume) loudnessFinder.of(next).ignore();
    if (fade == null) {
      _decks.forget();
      return null;
    }
    if (_decks.isPreparing(_player.nextIndex!)) {
      // A bit early: silent, the first player must not reach the next track
      final Duration wait = left - fade - const Duration(milliseconds: 150);
      if (wait < const Duration(seconds: 1)) {
        _endTimer?.cancel();
        Timer(wait.isNegative ? Duration.zero : wait, () => _fade(fade));
        return const Duration(seconds: 2);
      }
    } else if (left > fade + const Duration(seconds: 1) &&
        !_decks.isFading &&
        _notReady != next.id) {
      unawaited(_prepareFade(next));
    }
    return const Duration(milliseconds: 500);
  }

  bool _isPreparing = false;

  Future<void> _prepareFade(MediaItem next) async {
    if (_isPreparing) return;
    _isPreparing = true;
    try {
      final double level = await _levelOf(next);
      // The queue may have changed while the level was looked for
      if (_nextItem?.id != next.id || _decks.isFading) return;
      if (!await _decks.prepare(_player.nextIndex!, level: level)) {
        _notReady = next.id;
      }
    } finally {
      _isPreparing = false;
    }
  }

  Future<void> _fade(Duration length) async {
    final Duration? left = _timeLeft;
    // Paused, or moved elsewhere, during the last second
    if (left == null ||
        (left - length).abs() > const Duration(milliseconds: 1500)) {
      return;
    }
    await _decks.cross(length);
  }

  /// How long this track fades into that one, or null not to.
  Duration? _fadeInto(MediaItem next) {
    final MediaItem? now = _loadedItem;
    if (settings.crossfade == 0 ||
        now == null ||
        now.id == '0' ||
        isPodcast(now) ||
        isPodcast(next) ||
        _player.loopMode == LoopMode.one) {
      return null;
    }
    // The tracks of an album are made to follow each other
    if (!_player.shuffleModeEnabled &&
        (now.album ?? '').isNotEmpty &&
        now.album == next.album) {
      return null;
    }
    return fadeBetween(_player.duration, next.duration,
        seconds: settings.crossfade);
  }

  Future<void> _jump(Duration offset) {
    final Duration length =
        _player.duration ?? mediaItem.value?.duration ?? Duration.zero;
    Duration target = _player.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    // An unknown length must not send back to the beginning
    if (length > Duration.zero && target > length) target = length;
    return seek(target);
  }

  @override
  Future<void> rewind() => _jump(-jumpLength);

  @override
  Future<void> fastForward() => _jump(jumpLength);

  /// Says why nothing plays, in the car too, where toasts are not visible.
  void _showError(String message) {
    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.error,
      errorCode: 1,
      errorMessage: message,
    ));
    Fluttertoast.showToast(msg: message, gravity: ToastGravity.BOTTOM);
    Timer(const Duration(seconds: 3), () {
      _broadcastState(_player.playbackEvent);
    });
  }

  /// The downloaded cover, so that the notification has one without a network.
  MediaItem _withLocalCover(MediaItem item) {
    final String url = '${item.artUri}';
    final bool isInFile = ImagesDatabase.isPhoneCover(url);
    final String? local = isInFile
        ? imagesDatabase.knownPhoneCover(url)
        : imagesDatabase.offlinePath(url);
    if (local == null && !isInFile) {
      // The one that the player shows, not another size of it
      final String shown = dataUse.cover(url);
      if (shown == url) return item;
      return item.copyWith(
        artUri: Uri.parse(shown),
        extras: {...?item.extras, 'cover': url},
      );
    }
    return item.copyWith(
      // Only the app knows how to read the address of a picture in a file
      artUri: local == null ? null : Uri.file(local),
      extras: {...?item.extras, 'cover': url},
    );
  }

  /// The cover of a file is taken out of it when it is first needed: the
  /// notification and the widgets get it a moment later.
  Future<void> _findPhoneCover(MediaItem item) async {
    final String url = '${item.artUri}';
    if (!ImagesDatabase.isPhoneCover(url) ||
        imagesDatabase.knownPhoneCover(url) != null) {
      return;
    }
    try {
      if (await imagesDatabase.phoneCover(url) == null) return;
    } catch (e) {
      Logger.root.info('Cover of ${item.id} not read: $e');
      return;
    }
    if (mediaItem.value?.id == item.id) mediaItem.add(_withLocalCover(item));
  }

  /// Plays an extract of a track for a blind test, without its name. It starts
  /// anywhere: the beginning is often too easy, or silent.
  Future<void> playBlindTest(Track track, {String? cover}) async {
    const Duration length = Duration(seconds: 30);
    final int room = track.duration.inSeconds - length.inSeconds;
    final Duration start =
        Duration(seconds: room <= 20 ? 0 : 10 + Random().nextInt(room - 19));
    final AudioSource source = ClippingAudioSource(
      child: ProgressiveAudioSource(Uri.parse(
          phoneLibrary.uriOf(track.id) ?? await _streamUrl(track.id!))),
      start: start,
      end: start + length,
      tag: MediaItem(
        id: '0',
        title: 'Blind test'.i18n,
        duration: length,
        artist: 'Alchemy',
        artUri: cover == null ? null : Uri.parse(cover),
      ),
    );

    await _player.pause();
    await setShuffleMode(AudioServiceShuffleMode.none);
    await _load([source], 0, isPlayed: true);
  }

  @override
  Future<void> pause() async {
    // During a call: it is not to go on after it
    surfaces.setInterrupted(false);
    _player.pause();
  }

  @override
  Future<void> stop() async {
    Logger.root.info('stopping player');
    // As it is on the screen, and first: Android can close the app before the end
    final Future<void> saving = _saveQueueToFile();
    _decks.forget();
    _saveEpisode();
    _followListening(null);
    await listening.flush();
    await userLibrary.flush();
    await episodeProgress.flush();
    await _player.stop();
    await saving;
    await super.stop();
  }

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    final res = await _itemToSource(mediaItem);
    if (res != null) {
      await _player.addAudioSource(res);
    }
  }

  @override
  Future<void> addQueueItems(List<MediaItem> mediaItems) async {
    await _player.addAudioSources(
        (await _itemsToSources(mediaItems)).nonNulls.toList());
  }

  @override
  Future<void> insertQueueItem(int index, MediaItem mediaItem) async {
    final res = await _itemToSource(mediaItem);
    if (res == null) return;
    //-1 == play next
    if (index != -1) return _player.insertAudioSource(index, res);
    index = min((_player.currentIndex ?? -1) + 1, _player.audioSources.length);
    await _player.insertAudioSource(index, res);
    if (!_player.shuffleModeEnabled) return;
    // It took a place at random in the random order
    final List<int> order = _player.shuffleIndices;
    final int place = order.indexOf(index);
    final int current = order.indexOf(index - 1);
    await moveQueueItem(place, place < current ? current : current + 1);
  }

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    if (queue.isNotEmpty) return _loadItems(queue, 0);
    _loads++; // Nor the one that was on its way
    _requestedIndex = -1;
    try {
      await _player.clearAudioSources();
    } catch (e) {
      Logger.root.log(Level.WARNING, 'Unable to clear queue.');
    }
    try {
      GetIt.I<AudioHandler>().stop();
    } catch (e) {
      Logger.root.warning("Can't stop audioHandler.");
    }
  }

  Future<void> clearQueue() async {
    await updateQueue([]);
    await removeSavedQueueFile();
  }

  @override
  Future<void> removeQueueItem(MediaItem mediaItem) async {
    final queue = this.queue.value;
    final index = queue.indexOf(mediaItem);

    if (_player.shuffleModeEnabled) {
      // Get the shuffled index of the media item
      final shuffledIndex = _player.shuffleIndices[index];

      await _player.removeAudioSourceAt(shuffledIndex);
    } else {
      await _player.removeAudioSourceAt(index);
    }
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    await _player.removeAudioSourceAt(index);
  }

  /// Moves a track of the queue, as it is shown: in the random order too.
  Future<void> moveQueueItem(int from, int to) async {
    _rearranging = true;
    try {
      if (_player.shuffleModeEnabled) {
        await _decks.current.moveInOrder(from, to);
      } else {
        await _player.moveAudioSource(from, to);
      }
    } finally {
      _rearranging = false;
      _settled.add(null);
    }
    // The current track may have another place now
    currentIndex = _getQueueIndex(_player.currentIndex ?? 0,
        shuffleModeEnabled: _player.shuffleModeEnabled);
    playbackState.add(playbackState.value.copyWith(queueIndex: currentIndex));
  }

  @override
  Future<void> skipToNext() async {
    _decks.cut();
    _saveEpisode();
    final int? next = _player.nextIndex;
    if (next != null) await _goTo(Duration.zero, index: next);
  }

  Future<void> _goToPrevious() async {
    final int? previous = _player.previousIndex;
    if (previous != null) await _goTo(Duration.zero, index: previous);
  }

  /// Goes somewhere in the queue. The player does not listen as long as the first
  /// track of a queue loads: it then loads it again from there.
  Future<void> _goTo(Duration position, {int? index}) async {
    if (_player.processingState != ProcessingState.loading) {
      return _player.seek(position, index: index);
    }
    final Deck deck = _decks.current;
    await _load(
      deck.queue,
      index ?? _player.currentIndex ?? 0,
      position: position,
      randomOrder: List.of(deck.order.indices),
    );
  }

  @override
  Future<void> skipToPrevious() async {
    _decks.cut();
    final MediaItem? item = _loadedItem;
    // Going back to the beginning of an episode would lose where it was left
    if (item != null && isPodcast(item)) {
      _saveEpisode();
      await _goToPrevious();
      return;
    }
    if ((_player.position.inSeconds) <= 5) {
      unawaited(_goToPrevious());
    } else {
      _player.seek(Duration.zero);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _player.audioSources.length) return;
    _decks.cut();
    _saveEpisode();
    final int source =
        _player.shuffleModeEnabled ? _player.shuffleIndices[index] : index;
    await _goTo(_startOf(source), index: source);
  }

  @override
  Future<void> seek(Duration position) async {
    final MediaItem? item = _loadedItem;
    await _goTo(position);
    if (item == null || !isPodcast(item) || isListeningPrivately.value) return;
    // Back to the beginning, on purpose this time
    position < const Duration(seconds: 10)
        ? episodeProgress.restart(item.id)
        : episodeProgress.save(
            item.id, position, _player.duration ?? item.duration,
            about: () => ShowEpisode.fromMediaItem(item));
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    playbackState.add(playbackState.value.copyWith(repeatMode: repeatMode));
    await _player.setLoopMode(LoopMode.values[repeatMode.index]);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all;
    _rearranging = true;
    await _player.setShuffleModeEnabled(enabled);
    _rearranging = false;
    if (enabled) {
      await _decks.current.shuffle();
    }
    _settled.add(null);
    playbackState.add(playbackState.value.copyWith(shuffleMode: shuffleMode));
  }

  @override
  Future<void> onTaskRemoved() async {
    // Not disposed: the car or a widget may ask for music again
    await stop();
  }

  @override
  Future<void> onNotificationDeleted() async {
    await stop();
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    //Android audio callback
    if (parentMediaId == AudioService.recentRootId) {
      // Lets the system offer to resume after a restart
      await _queueRestored.future
          .timeout(const Duration(seconds: 8), onTimeout: () {});
      final MediaItem? last = mediaItem.value;
      return [if (last != null) last];
    }
    return _androidAuto.getScreen(parentMediaId);
  }

  //----------------------------------------------
  // Start internal methods native to AudioHandler
  //----------------------------------------------

  Future<void> _startSession() async {
    Logger.root.info('starting audio service...');
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    final bool isStubborn = settings.ignoreInterruptions;
    if (isStubborn) {
      // Handle audio interruptions. (ignore)
      session.interruptionEventStream.listen((_) {});
      // Handle unplugged headphones. (ignore)
      session.becomingNoisyEventStream.listen((_) {});
    } else {
      // Before the players do, which pause then go on by themselves
      session.interruptionEventStream.listen((event) {
        Logger.root.info('Sound ${event.begin ? 'taken' : 'given back'}: '
            '${event.type.name}');
        surfaces.setInterrupted(event.begin &&
            event.type == AudioInterruptionType.pause &&
            _player.playing);
      });
    }
    _decks = Decks(
      () => AudioPlayer(handleInterruptions: !isStubborn),
      onSessions: equalizer.follow,
    );

    Logger.root.info('audio player initialized!');
  }

  // The signs of the app, where Android lets it choose them
  static const MediaControl _previousControl = MediaControl(
    androidIcon: 'drawable/ic_previous',
    label: 'Previous',
    action: MediaAction.skipToPrevious,
  );
  static const MediaControl _nextControl = MediaControl(
    androidIcon: 'drawable/ic_next',
    label: 'Next',
    action: MediaAction.skipToNext,
  );
  static const MediaControl _rewindControl = MediaControl(
    androidIcon: 'drawable/ic_back_10',
    label: '-10 s',
    action: MediaAction.rewind,
  );
  static const MediaControl _fastForwardControl = MediaControl(
    androidIcon: 'drawable/ic_forward_10',
    label: '+10 s',
    action: MediaAction.fastForward,
  );
  static const MediaControl _playControl = MediaControl(
    androidIcon: 'drawable/ic_play',
    label: 'Play',
    action: MediaAction.play,
  );
  static const MediaControl _pauseControl = MediaControl(
    androidIcon: 'drawable/ic_pause',
    label: 'Pause',
    action: MediaAction.pause,
  );

  /// Broadcasts the current state to all clients.
  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    currentIndex = _getQueueIndex(_player.currentIndex ?? 0,
        shuffleModeEnabled: _player.shuffleModeEnabled);

    final MediaItem? item = mediaItem.value;
    final bool isEpisode = item != null && isPodcast(item);
    final bool isLoved = item != null &&
        !isEpisode &&
        musicLibrary.isLoved(LibraryKind.tracks, item.id);
    final bool isShuffled = _player.shuffleModeEnabled;

    playbackState.add(
      // From scratch: a copy would keep the last error message
      PlaybackState(
        repeatMode: playbackState.value.repeatMode,
        shuffleMode: playbackState.value.shuffleMode,
        controls: [
          if (isEpisode) _rewindControl else _previousControl,
          if (playing) _pauseControl else _playControl,
          if (isEpisode) _fastForwardControl else _nextControl,
          if (isEpisode) ...[
            // Android 13 and later only show these, as well as the car
            MediaControl.custom(
              androidIcon: 'drawable/ic_back_10',
              label: '-10 s',
              name: backAction,
            ),
            MediaControl.custom(
              androidIcon: 'drawable/ic_forward_10',
              label: '+10 s',
              name: forwardAction,
            ),
          ] else if (item != null) ...[
            MediaControl.custom(
              androidIcon:
                  isLoved ? 'drawable/ic_heart_fill' : 'drawable/ic_heart',
              label: isLoved ? 'Remove favorite'.i18n : 'Love'.i18n,
              name: favoriteAction,
            ),
            MediaControl.custom(
              androidIcon:
                  isShuffled ? 'drawable/ic_shuffle_on' : 'drawable/ic_shuffle',
              label: 'Shuffle'.i18n,
              name: shuffleAction,
            ),
          ],
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          // Between a track that failed and the next one: the service would stop
          ProcessingState.idle when playing => AudioProcessingState.buffering,
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: currentIndex,
      ),
    );
  }

  /// Resolve the effective queue index taking into account shuffleMode.
  int _getQueueIndex(int currentIndex, {bool shuffleModeEnabled = false}) {
    final effectiveIndices = _player.effectiveIndices;
    final shuffleIndicesInv = List.filled(effectiveIndices.length, 0);
    for (var i = 0; i < effectiveIndices.length; i++) {
      shuffleIndicesInv[effectiveIndices[i]] = i;
    }
    return (shuffleModeEnabled && (currentIndex < shuffleIndicesInv.length))
        ? shuffleIndicesInv[currentIndex]
        : currentIndex;
  }

  /// Null for what cannot be played.
  Future<List<AudioSource?>> _itemsToSources(List<MediaItem> mediaItems) async {
    // The same for the whole queue: asking the platform again for every track
    // made long playlists slow to start.
    final String offlineDirectory = await _getOfflineDirectory();
    return Future.wait(mediaItems.map(
        (mi) => _itemToSource(mi, offlineDirectory: offlineDirectory)));
  }

  String? _offlineDirectory;
  Future<String> _getOfflineDirectory() async => _offlineDirectory ??=
      p.join((await getExternalStorageDirectory())!.path, 'offline/');

  Future<AudioSource?> _itemToSource(MediaItem mi,
      {String? offlineDirectory}) async {
    // Tells who it is: the player will ask for it by its id
    if (Waiting.owns(mi.id)) waiting.now(Track.fromMediaItem(mi));
    final String? url = await _getTrackUrl(
      mi,
      offlineDirectory ?? await _getOfflineDirectory(),
    );
    if (url == null) return null;
    if (url.startsWith('http')) {
      return ProgressiveAudioSource(Uri.parse(url), tag: mi);
    }
    return AudioSource.uri(Uri.parse(url), tag: mi);
  }

  /// Address of a track on the server of the app, which finds its audio: the
  /// download if there is one, YouTube otherwise, in the quality of the network
  /// that is there then.
  static Future<String> _streamUrl(String id) async {
    String address = 'http://127.0.0.1:9/';
    try {
      address = await surfaces.streamAddress();
    } catch (e) {
      // Nobody answers there: the track fails, and the next attempt asks again
      Logger.root.severe('The local server did not start: $e');
    }
    return '$address?id=${Uri.encodeQueryComponent(id)}';
  }

  Future<String?> _getTrackUrl(
      MediaItem mediaItem, String offlineDirectory) async {
    // A file of the phone, played as it is. Its address was saved with the queue
    // for when the files are not listed yet.
    if (PhoneLibrary.owns(mediaItem.id)) {
      return phoneLibrary.uriOf(mediaItem.id) ??
          mediaItem.extras?['uri'] as String?;
    }
    // A podcast comes straight from who makes it, or from its video, unless it
    // is downloaded
    final String? episode = mediaItem.extras?['showUrl'] as String?;
    if (episode != null &&
        !await File(p.join(offlineDirectory, mediaItem.id)).exists()) {
      final String? video = YouTubePodcasts.videoOf(episode);
      return video == null ? episode : _streamUrl(video);
    }
    return _streamUrl(mediaItem.id);
  }

  /// Replaces the queue, and only reads the track at [index]. Ends once it can be
  /// heard, or once it is known that it cannot.
  Future<void> _loadItems(List<MediaItem> items, int index,
      {Duration? position, bool isPlayed = false}) async {
    if (items.isEmpty) return;
    final int load = ++_loads;
    // Nothing else is shown in the meantime
    _requestedIndex = index;
    try {
      final List<AudioSource?> sources = await _itemsToSources(items);
      if (load != _loads) return;
      final List<AudioSource> queue = sources.nonNulls.toList();
      final MediaItem first = items[index];
      await _load(
        queue,
        // A file that is no longer on the phone takes no place
        min(sources.take(index).nonNulls.length, max(0, queue.length - 1)),
        position: position ??
            (isPodcast(first)
                ? episodeProgress.startOf(first.id)
                : Duration.zero),
        // As it is on the screen
        randomOrder: List.generate(queue.length, (i) => i),
        isPlayed: isPlayed,
      );
    } finally {
      if (load == _loads) _requestedIndex = -1;
    }
  }

  Future<void> _load(List<AudioSource> sources, int index,
      {Duration position = Duration.zero,
      List<int>? randomOrder,
      bool isPlayed = false}) async {
    final int load = ++_loads;
    _requestedIndex = index;
    _decks.cut();
    try {
      final bool isLoaded = await _decks.current.load(
        sources,
        index: index,
        position: position,
        randomOrder: randomOrder,
        isPlayed: isPlayed,
      );
      if (load != _loads) return;
      final MediaItem? item = _loadedItem;
      if (isLoaded && item != null) unawaited(_addToHistory(item));
    } finally {
      if (load == _loads) {
        _requestedIndex = -1;
        _settled.add(null);
      }
    }
  }

  //Replace queue, play specified item index
  Future<void> _loadQueueAndPlayAtIndex(
          QueueSource newQueueSource, List<MediaItem> newQueue, int index) =>
      start(newQueue[index].id,
          () => _loadQueueAndPlay(newQueueSource, newQueue, index));

  Future<void> _loadQueueAndPlay(
      QueueSource newQueueSource, List<MediaItem> newQueue, int index) async {
    final Stopwatch time = Stopwatch()..start();
    // While the rest gets ready
    unawaited(getReady(newQueue[index], isNext: true));
    _saveEpisode();
    await episodeProgress.ready;
    // Pauze platback if playing (Player seems to crash on some devices otherwise)
    await pause();
    queueSource = newQueueSource;
    await setShuffleMode(AudioServiceShuffleMode.none);
    unawaited(_tellStart(newQueue[index], time));
    await _loadItems(newQueue, index, isPlayed: true);
  }

  /// How long the user waited, and why: in the log.
  Future<void> _tellStart(MediaItem item, Stopwatch time) async {
    try {
      await _player.playerStateStream
          .firstWhere((state) =>
              state.playing && state.processingState == ProcessingState.ready)
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      return; // Something else says why
    }
    time.stop();
    final String video =
        YouTubePodcasts.videoOf(item.extras?['showUrl'] as String?) ??
            waiting.idNow(item.id) ??
            item.id;
    final Map<Object?, Object?>? info = await DownloadManager.platform
        .invokeMethod<Map<Object?, Object?>>('getStreamInfo', {'id': video})
        .catchError((Object _) => null); // No screen, in a car for instance
    Logger.root.info('"${item.title}" started in ${time.elapsedMilliseconds} ms'
        '${info?['details'] == null ? '' : ' (${info!['details']})'}');
  }

  bool _isExtending = false;

  /// The last track of the queue is there: adds what comes next, if anything.
  Future<void> _onQueueEnd() async {
    final QueueSource? source = queueSource;
    if (source == null || PhoneLibrary.owns(source.id) || _isExtending) return;
    _isExtending = true;
    try {
      List<Track> tracks = const [];
      if (network.isOffline) {
        // Endless sources go on with what is on the device
        if (const {'flow', 'smartradio', 'libraryshuffle', 'mix', 'mixlist'}
            .contains(source.source)) {
          tracks = await musicLibrary.offlineFlow(length: 50);
        }
      } else {
        tracks = await _moreTracks(source);
      }
      // Something else was started meanwhile
      if (identical(source, queueSource)) await _extendQueue(tracks);
    } catch (e) {
      Logger.root.info('Queue not extended: $e');
    } finally {
      _isExtending = false;
    }
  }

  /// What comes after the end of an endless queue, or of a cut one.
  Future<List<Track>> _moreTracks(QueueSource source) async {
    switch (source.source) {
      case 'flow':
        return catalog.flow(mood: _moodOf(source.id), isMore: true);
      case 'smartradio':
        return catalog.artistMix(source.id ?? '');
      case 'libraryshuffle':
        return (userLibrary.lovedTracks..shuffle()).take(100).toList();
      case 'mix' || 'mixlist':
        // From where it went, rather than the same mix again
        final MediaItem? last = queue.value.lastOrNull;
        if (last == null || PhoneLibrary.owns(last.id)) return const [];
        final Track? seed = await waiting.findTrack(Track.fromMediaItem(last));
        return seed == null ? const [] : catalog.radio(seed.id!);
      case 'playlist':
        final Playlist whole =
            await musicLibrary.playlist(source.id ?? '').last;
        return (whole.tracks ?? const [])
            .skip(queue.value.length)
            .take(100)
            .toList();
      default:
        return const [];
    }
  }

  static FlowMood? _moodOf(String? id) =>
      id == null || id == 'flow' ? null : FlowMood(target: id);

  Future<void> _extendQueue(List<Track> tracks) async {
    // Deduplicate tracks already in queue with the same id
    final Set<String> queueIds = queue.value.map((mi) => mi.id).toSet();
    final List<MediaItem> extraTracks = [
      for (final Track track in tracks)
        if (!queueIds.contains(track.id)) track.toMediaItem(),
    ];
    if (extraTracks.isNotEmpty) await addQueueItems(extraTracks);
  }

  bool _isRecovering = false;

  /// In a row, without anything heard between them
  int _failures = 0;

  /// Called with a track that could not be played, and why.
  void Function(Track track, String reason)? onRefused;

  /// A track could not be played. The player alone would just stop there.
  Future<void> _onPlaybackError(PlayerException error) async {
    // Something else was asked for before it was loaded
    if (error.message == 'Connection aborted') return;
    final MediaItem? item = queue.value
        .elementAtOrNull(playbackState.value.queueIndex ?? currentIndex);
    final (String? reason, String? details) = await _whyNot(item);
    Logger.root.severe('Playback error: $error, ${item?.id}: '
        '${details ?? 'nothing from the local server'}');
    if (_isRecovering) return;
    _isRecovering = true;
    try {
      await _recover(reason);
    } catch (e, st) {
      Logger.root.severe('Could not recover from a playback error', e, st);
    } finally {
      _isRecovering = false;
    }
  }

  /// What the local server answered instead of a track. The player only says that
  /// it did not get it.
  Future<(String? reason, String? details)> _whyNot(MediaItem? item) async {
    if (item == null) return (null, null);
    try {
      final Map<Object?, Object?>? info = await DownloadManager.platform
          .invokeMethod<Map<Object?, Object?>>('getStreamInfo', {
        'id': YouTubePodcasts.videoOf(item.extras?['showUrl'] as String?) ??
            item.id,
      });
      return (info?['error'] as String?, info?['details'] as String?);
    } catch (_) {
      return (null, null); // No screen, in a car for instance
    }
  }

  static String? _explain(String? reason) => switch (reason) {
        'country' => 'Not available in your country'.i18n,
        'age' => 'YouTube asks for an account, because of the age limit'.i18n,
        'paid' => 'Only for those who pay for it'.i18n,
        'signedOut' =>
          'Sign in again to your Google account, in the settings'.i18n,
        'unverified' =>
          'YouTube does not know the age of your Google account'.i18n,
        'account' => 'YouTube refuses it, even with your account'.i18n,
        'unread' =>
          'Your account is fine, but its sound could not be read'.i18n,
        'blocked' =>
          'YouTube refuses this network for now. Try another one, or later.'
              .i18n,
        'changed' =>
          'YouTube changed something: Alchemy needs an update'.i18n,
        _ => null,
      };

  /// Goes on with the next track that can be played: without a network, one that
  /// is on the device.
  Future<void> _recover(String? reason) async {
    final List<MediaItem> items = queue.value;
    final bool wasPlaying = _player.playing;
    final int failed = playbackState.value.queueIndex ?? currentIndex;
    if (items.isEmpty || failed >= items.length) return;

    // Is it this track, or the network? A file does not need any
    final bool isFile = PhoneLibrary.owns(items[failed].id);
    if (!isFile) {
      network.reportFailure();
      await network.check();
    }

    int? next;
    if (isFile || network.isOnline) {
      final String? explanation = _explain(reason);
      // Several in a row, or all of them: do not run through the queue
      if (++_failures > 3 || reason == 'blocked') {
        _failures = 0;
        await pause();
        if (explanation != null) _showError(explanation);
        return;
      }
      for (int i = failed + 1; i < items.length && next == null; i++) {
        if (musicLibrary.isPlayable(items[i].id)) next = i;
      }
      if (reason != null) {
        onRefused?.call(
            waiting.now(Track.fromMediaItem(items[failed])), reason);
      }
      final String message =
          "'%s' can't be played".i18n.replaceFirst('%s', items[failed].title);
      Fluttertoast.showToast(
          msg: explanation == null ? message : '$message\n$explanation',
          gravity: ToastGravity.BOTTOM);
    } else {
      // The failed one included: it may have been downloaded since
      for (int i = failed; i < items.length; i++) {
        if (musicLibrary.isOnDevice(items[i].id)) {
          next = i;
          break;
        }
      }
    }
    if (next == null) {
      await pause();
      if (network.isOffline && !isFile) {
        _showError('Offline: the rest of the queue is not downloaded.'.i18n);
      }
      return;
    }

    // From new addresses: local ones, for what is on the device
    await setShuffleMode(AudioServiceShuffleMode.none);
    await _loadItems(items, next, isPlayed: wasPlaying);
  }

  Future<void> _addToHistory(MediaItem item) async {
    // Id = '0' is a blindtestpreview track which should not be logged to history
    if (!_player.playing || item.id == '0') return;
    if (item.extras?['showUrl'] != null) return;
    // It comes again once it is found
    if (Waiting.owns(item.id)) return;
    if (isListeningPrivately.value) return;

    // Scrobble to LastFM, later if there is no network
    if (settings.lastFMPassword != null && _loggedTrackId != item.id) {
      _loggedTrackId = item.id;
      unawaited(musicLibrary.scrobble({
        'track': item.title,
        'artist': item.artist ?? '',
        'album': item.album,
      }));
    }

    if (!settings.keepHistory) return;
    if (cache.history.isNotEmpty && cache.history.last.id == item.id) return;
    Logger.root.info('adding track ${item.id} to recently played history');
    cache.history.add(Track.fromMediaItem(item));
    // The whole cache is rewritten at every track: keep the history reasonable
    if (cache.history.length > 1000) {
      cache.history.removeRange(0, cache.history.length - 1000);
    }
    cache.save();
  }

  //Get queue save file path
  Future<String> _getQueueFilePath() async {
    Directory dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, 'playback.json');
  }

  /// Skipping several tracks in a row writes the whole queue once, not each time
  Timer? _queueSaveTimer;
  void _scheduleQueueSave([Duration delay = const Duration(seconds: 2)]) {
    _queueSaveTimer?.cancel();
    _queueSaveTimer = Timer(delay, _saveQueueToFile);
  }

  JsonFile? _queueFile;
  Future<JsonFile> _getQueueFile() async =>
      _queueFile ??= JsonFile(await _getQueueFilePath());

  //Export queue to JSON
  Future<void> _saveQueueToFile() async {
    _queueSaveTimer?.cancel();
    // Nothing to save before the previous one is back
    if (!_queueRestored.isCompleted) return;
    // Before anything else: the player may be about to stop
    final List<MediaItem> items = queue.value;
    final MediaItem? current = _loadedItem;
    // A blind test does not take the place of what was listened to
    if (current == null || current.id == '0') return;
    // In the order that is saved, the random one if it is on
    int index = _getQueueIndex(_player.currentIndex ?? 0,
        shuffleModeEnabled: _player.shuffleModeEnabled);
    if (items.elementAtOrNull(index)?.id != current.id) {
      index = items.indexWhere((item) => item.id == current.id);
      // Another queue is on its way
      if (index == -1) return;
    }
    // Goes back to the beginning when there is nothing left
    final bool isOver = _player.processingState == ProcessingState.completed;
    final Map<String, Object?> state = {
      'index': isOver ? 0 : index,
      'queue': items.map(MediaItemConverter.mediaItemToMap).toList(),
      'position': isOver ? 0 : _player.position.inMilliseconds,
      'queueSource': (queueSource ?? QueueSource()).toJson(),
      'loopMode': LoopMode.values.indexOf(_player.loopMode)
    };
    await (await _getQueueFile()).write(state);
  }

  //----------------------------------------------------------------------------------------------
  // Start app specific public methods.
  // Candidates for refactoring to "customAction"s to be called from the UI (PlayerHelper class)?
  //----------------------------------------------------------------------------------------------

  Future<void> waitForPlayerInitialization() async {
    await _playerInitializedCompleter.future;
  }

  Future dispose() async {
    _queueStateSub?.cancel();
    _mediaItemSub?.cancel();
    _queueSaveTimer?.cancel();
    _episodeTimer?.cancel();
    _awakeTimer?.cancel();
    _endTimer?.cancel();
    _aheadTimer?.cancel();
    await stop();
    await _decks.dispose();
  }

  //Restore queue & playback info from path
  Future loadQueueFromFile() async {
    try {
      final Object? json = await (await _getQueueFile()).read();
      // Something was started meanwhile: do not replace it
      if (json is! Map<String, dynamic> || _player.audioSources.isNotEmpty) {
        return;
      }
      final List<MediaItem> savedQueue = [
        for (final dynamic mi in json['queue'] ?? const [])
          // Avoid errors loading blind test tracks
          if (mi['id'] != '0') MediaItemConverter.mediaItemFromMap(mi),
      ];
      if (savedQueue.isEmpty) return;
      final int lastIndex =
          ((json['index'] as int?) ?? 0).clamp(0, savedQueue.length - 1);
      Duration lastPos = Duration(milliseconds: json['position'] ?? 0);
      if (isPodcast(savedQueue[lastIndex])) {
        // Kept up to date while it plays, unlike the one of the queue, which is
        // the beginning if the app was closed by Android
        await episodeProgress.ready;
        final Listened? listened =
            episodeProgress.of(savedQueue[lastIndex].id);
        if (listened != null) {
          lastPos = episodeProgress.startOf(savedQueue[lastIndex].id);
        }
      }
      queueSource = QueueSource.fromJson(json['queueSource'] ?? {});
      await _player.setLoopMode(LoopMode.values[(json['loopMode'] ?? 0)]);
      //Restore queue & Broadcast
      await _loadItems(savedQueue, lastIndex, position: lastPos);
      Logger.root.info('saved queue loaded from file!');
    } finally {
      if (!_queueRestored.isCompleted) _queueRestored.complete();
    }
  }

  Future removeSavedQueueFile() async => (await _getQueueFile()).delete();

  Future authorizeLastFM() async {
    if (settings.lastFMPassword == null) return;
    // Signs in when there is something to send
    musicLibrary.scrobbles.send = (data, date) async {
      _lastFm ??= await LastFm.loginWithHash(
        username: settings.lastFMUsername ?? '',
        passwordHash: settings.lastFMPassword ?? '',
      );
      await _lastFm!.scrobble(
        track: data['track'] as String,
        artist: data['artist'] as String? ?? '',
        album: data['album'] as String?,
        date: date,
      );
    };
  }

  Future<void> disableLastFM() async {
    _lastFm = null;
    musicLibrary.scrobbles.send = null;
  }

  Future toggleShuffle() async {
    await setShuffleMode(_player.shuffleModeEnabled
        ? AudioServiceShuffleMode.none
        : AudioServiceShuffleMode.all);
  }

  LoopMode getLoopMode() {
    return _player.loopMode;
  }

  //Repeat toggle
  Future changeRepeat() async {
    //Change to next repeat type
    switch (_player.loopMode) {
      case LoopMode.one:
        setRepeatMode(AudioServiceRepeatMode.none);
        break;
      case LoopMode.all:
        setRepeatMode(AudioServiceRepeatMode.one);
        break;
      default:
        setRepeatMode(AudioServiceRepeatMode.all);
        break;
    }
  }

  Future<void> updateQueueQuality() async {
    final bool wasPlaying = _player.playing;
    // Pauze playback if playing (Player seems to crash on some devices otherwise)
    if (wasPlaying) await pause();
    await surfaces.sendQualities();
    // Nothing was read yet
    if (_player.processingState == ProcessingState.idle) return;
    await _loadItems(queue.value, queueState.queueIndex ?? 0,
        position: _player.position, isPlayed: wasPlaying);
  }

  //Play track from album
  Future playFromAlbum(Album album, String trackId) async {
    await playFromTrackList(album.tracks ?? [], trackId,
        QueueSource(id: album.id, text: album.title, source: 'album'));
  }

  /// Plays a track at once, then what goes with it.
  Future<void> playMix(Track track) async {
    List<Track> tracks = [track];
    if (network.isOffline) {
      final Artist? artist = track.artists?.firstOrNull;
      tracks = artist == null
          ? await musicLibrary.offlineFlow()
          : await musicLibrary.offlineMixAround(artist);
      if (tracks.isEmpty) return _tellNothingOffline();
    }
    await playFromTrackList(
      tracks,
      tracks.first.id ?? '',
      QueueSource(
        id: track.id,
        text: '${'Mix based on'.i18n} ${track.title ?? ''}',
        source: 'mix',
      ),
    );
    // Not left to the change of track: it may be the one already playing
    await _onQueueEnd();
  }

  //Play from artist top tracks
  Future playFromTopTracks(
      List<Track> tracks, String trackId, Artist artist) async {
    await playFromTrackList(
        tracks,
        trackId,
        QueueSource(
            id: artist.id, text: 'Top ${artist.name}', source: 'topTracks'));
  }

  Future playFromPlaylist(Playlist playlist, String trackId) async {
    await playFromTrackList(playlist.tracks ?? [], trackId,
        QueueSource(id: playlist.id, text: playlist.title, source: 'playlist'));
  }

  /// The episode of a podcast to go on with: the last one left unfinished, or
  /// the most recent not listened to yet.
  Future<int> episodeToPlay(List<ShowEpisode> episodes) async {
    await episodeProgress.ready;
    final Iterable<String?> playable =
        episodes.map((e) => e.id).where(musicLibrary.isPlayable);
    final String? id = episodeProgress.lastUnfinished(playable) ??
        playable
            .where((id) => !(episodeProgress.of(id)?.isDone ?? false))
            .firstOrNull ??
        playable.firstOrNull;
    return max(0, episodes.indexWhere((e) => e.id == id));
  }

  /// A podcast can have a thousand episodes: only the ones around the chosen one
  /// are queued, already days of listening.
  static const int _episodesBefore = 25;
  static const int _episodesAfter = 175;

  //Play episode from show, load the ones around it as queue
  Future playShowEpisode(Show? show, List<ShowEpisode> episodes,
      {int? index}) async {
    index ??= await episodeToPlay(episodes);
    QueueSource showQueueSource =
        QueueSource(id: show?.id, text: show?.name, source: 'show');
    final int first = max(0, index - _episodesBefore);
    //Generate media items
    final List<MediaItem> episodeQueue = [
      for (final ShowEpisode episode in episodes.sublist(
          first, min(episodes.length, index + _episodesAfter)))
        episode.toMediaItem(show ?? Show()),
    ];

    //Load and play
    await _loadQueueAndPlayAtIndex(
        showQueueSource, episodeQueue, index - first);
  }

  //Load tracks as queue, play track id, set queue source
  Future playFromTrackList(
      List<Track> tracks, String trackId, QueueSource trackQueueSource) async {
    // Some of them may have been found since the list was read
    tracks = [for (final Track track in tracks) waiting.now(track)];
    trackId = waiting.idNow(trackId) ?? trackId;
    // Without a network, only what is on the device
    if (network.isOffline) {
      final List<Track> available =
          tracks.where((t) => musicLibrary.isOnDevice(t.id)).toList();
      if (available.isEmpty) return _tellNothingOffline();
      if (!musicLibrary.isOnDevice(trackId)) {
        Fluttertoast.showToast(
            msg: 'This track is not downloaded.'.i18n,
            gravity: ToastGravity.BOTTOM);
        return;
      }
      tracks = available;
    }

    //Generate media items
    List<MediaItem> trackQueue =
        tracks.map<MediaItem>((track) => track.toMediaItem()).toList();

    if (trackQueue.isEmpty) return;

    //Load and play, from the start if the track is not in the list
    await _loadQueueAndPlayAtIndex(trackQueueSource, trackQueue,
        max(0, trackQueue.indexWhere((m) => m.id == trackId)));
  }

  /// Plays a mix from its beginning: Flow, one of its moods, or a list that has
  /// no page of its own.
  Future<void> playFromMix(Mix mix) {
    // Only this one, if another mix was on its way
    starting.add(const {});
    return start(keyOf(mix), () => _playFromMix(mix));
  }

  Future<void> _playFromMix(Mix mix) async {
    final int asked = _starts;
    final bool isFlow = mix.id == 'flow';
    List<Track> tracks = mix.tracks ?? const [];
    if (tracks.isEmpty) {
      if (!await isConnected()) {
        // Flow made on the device
        tracks = await musicLibrary.offlineFlow();
        if (tracks.isEmpty) return _tellNothingOffline();
      } else {
        try {
          tracks = isFlow
              ? await catalog.flow(mood: _moodOf(mix.flowType))
              : await catalog.mix(mix.id ?? '');
        } catch (e) {
          Logger.root.warning('Mix ${mix.id} not loaded: $e');
        }
        // Something else was asked for meanwhile
        if (asked != _starts) return;
        if (tracks.isEmpty) {
          return _showError("This can't be played right now.".i18n);
        }
      }
    }
    await playFromTrackList(
      tracks,
      tracks.first.id ?? '',
      QueueSource(
        id: isFlow ? mix.flowType : mix.id,
        source: isFlow ? 'flow' : 'mixlist',
        text: mix.title ?? (isFlow ? 'Flow' : 'Mix'.i18n),
      ),
    );
  }

  void _tellNothingOffline() => _showError(
      'Nothing to play offline yet. Download some music first.'.i18n);

  int? get audioSessionId => _player.androidAudioSessionId;
  Stream<int?> get audioSessionIdStream =>
      _decks.follow((player) => player.androidAudioSessionIdStream);
}

class QueueState {
  static const QueueState empty = QueueState(
      [], 0, [], AudioServiceRepeatMode.none, AudioServiceShuffleMode.none);

  final List<MediaItem> queue;
  final int? queueIndex;
  final List<int>? shuffleIndices;
  final AudioServiceRepeatMode repeatMode;
  final AudioServiceShuffleMode shuffleMode;

  const QueueState(this.queue, this.queueIndex, this.shuffleIndices,
      this.repeatMode, this.shuffleMode);

  bool get hasPrevious =>
      repeatMode != AudioServiceRepeatMode.none || (queueIndex ?? 0) > 0;
  bool get hasNext =>
      repeatMode != AudioServiceRepeatMode.none ||
      (queueIndex ?? 0) + 1 < queue.length;

  List<int> get indices =>
      shuffleIndices ?? List.generate(queue.length, (i) => i);
}
