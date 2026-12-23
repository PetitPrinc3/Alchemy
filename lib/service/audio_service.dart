import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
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
import '../api/deezer.dart';
import '../api/episode_progress.dart';
import '../api/definitions.dart';
import '../api/lastfm.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../ui/android_auto.dart';
import '../ui/cached_image.dart';
import '../ui/theme.dart';
import '../utils/json_file.dart';
import '../utils/mediaitem_converter.dart';
import 'queue_order.dart';

Future<AudioPlayerHandler> initAudioService() async {
  return await AudioService.init(
    builder: () => AudioPlayerHandler(),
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
      androidStopForegroundOnPause: true,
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
  late AudioPlayer _player;
  final QueueOrder _randomOrder = QueueOrder();
  late final _playlist =
      ConcatenatingAudioSource(children: [], shuffleOrder: _randomOrder);
  // Prevent MediaItem change while shuffling or otherwise rearranging the queue by just_audio internals
  bool _rearranging = false;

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

  /// Of the buttons on both sides of the play button, for a podcast
  static const Duration jumpLength = Duration(seconds: 10);
  Timer? _episodeTimer;

  Future<void> _init() async {
    await _startSession();
    _playerInitializedCompleter.complete();

    // Broadcast the current queue when just_audio sequence changes.
    // Only emit value when MediaItem list contents is different from previous queue
    _player.sequenceStateStream
        .map((state) {
          try {
            return state.effectiveSequence
                .map((source) => source.tag as MediaItem)
                .toList();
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
      _player.shuffleIndicesStream.whereType<List<int>>(),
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
    _mediaItemSub = Rx.combineLatest3<int?, List<MediaItem>, bool, MediaItem?>(
        _player.currentIndexStream, queue, _player.shuffleModeEnabledStream,
        (index, queue, shuffleModeEnabled) {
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
        unawaited(_onQueueEnd().catchError((Object e) {
          Logger.root.warning('Could not extend the queue: $e');
        }));
      }

      _resumeEpisode(item);
      //Save queue
      _scheduleQueueSave();
      //Add to history
      _addToHistory(item);
    });

    // Propagate all events from the audio player to AudioService clients.
    _player.playbackEventStream
        .listen(_broadcastState, onError: (Object _) {});
    _player.errorStream.listen(_onPlaybackError);

    // The heart of the notification follows the one of the app
    musicLibrary.addListener(() => _broadcastState(_player.playbackEvent));

    _player.shuffleModeEnabledStream
        .listen((enabled) => _broadcastState(_player.playbackEvent));

    _player.loopModeStream
        .listen((mode) => _broadcastState(_player.playbackEvent));

    // Every now and then too: Android may close the app without a warning
    _player.playingStream.distinct().listen((isPlaying) {
      _episodeTimer?.cancel();
      if (isPlaying) {
        _episodeTimer = Timer.periodic(
            const Duration(seconds: 10), (_) => _saveEpisode());
      } else {
        _saveEpisode();
        unawaited(episodeProgress.flush());
      }
    });

    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed && _player.playing) {
        final MediaItem? last = _loadedItem;
        if (last != null && isPodcast(last)) {
          episodeProgress.finish(last.id, _player.duration ?? last.duration);
        }
        stop();
        _player.seek(Duration.zero, index: 0);
      }
    });

    // When 75% of item played, save loggedTrackId to cache & log listen (if enabled)
    AudioService.position.listen((position) {
      if (mediaItem.value == null || !playbackState.value.playing) {
        return;
      }
      if (mediaItem.value!.id == '0') return; // Blind test

      final Duration? duration = mediaItem.value!.duration;
      if (duration != null && position.inSeconds > duration.inSeconds * 0.75) {
        if (cache.loggedTrackId == mediaItem.value!.id) return;
        cache.loggedTrackId = mediaItem.value!.id;
        cache.save();

        //Log to Deezer
        if (settings.logListen && !PhoneLibrary.owns(mediaItem.value!.id)) {
          musicLibrary.logListen(mediaItem.value!.id);
        }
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
    if (_playlist.children.isEmpty) return;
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
        await musicLibrary.loveTrack(track, !cache.checkTrackFavorite(track));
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
    return sources[index].tag as MediaItem?;
  }

  void _saveEpisode() {
    // While another queue is loading, the position belongs to nothing
    if (_requestedIndex != -1) return;
    final MediaItem? item = _loadedItem;
    if (item == null || !isPodcast(item)) return;
    episodeProgress.save(
        item.id, _player.position, _player.duration ?? item.duration);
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
    final AudioSource source = _playlist.children[index];
    final Object? item = source is IndexedAudioSource ? source.tag : null;
    return item is MediaItem && isPodcast(item)
        ? episodeProgress.startOf(item.id)
        : Duration.zero;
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
    if (local == null && !isInFile) return item;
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

  /// Plays the extract of a question of a blind test, without its name.
  ///
  /// The official ones come with a [mediaToken]. For the others, a downloaded
  /// track plays from the device, starting anywhere.
  Future<void> playBlindTest({
    String? mediaToken,
    Track? track,
    String? cover,
  }) async {
    const Duration length = Duration(seconds: 30);
    final MediaItem item = MediaItem(
      id: '0',
      title: 'Blind test'.i18n,
      duration: length,
      artist: 'Alchemy',
      artUri: cover == null ? null : Uri.parse(cover),
    );

    final AudioSource source;
    if (mediaToken == null && musicLibrary.isOnDevice(track?.id)) {
      final int room = track!.duration.inSeconds - length.inSeconds;
      final Duration start = Duration(
          seconds: room <= 20 ? 0 : 10 + Random().nextInt(room - 19));
      source = ClippingAudioSource(
        child: ProgressiveAudioSource(Uri.parse(phoneLibrary.uriOf(track.id) ??
            'http://localhost:36958/?id=${track.id}')),
        start: start,
        end: start + length,
        tag: item,
      );
    } else {
      final String url = mediaToken != null
          ? await deezerAPI.getMediaPreview(mediaToken)
          : await deezerAPI.getTrackPreview(track?.id ?? '');
      if (!url.startsWith('http')) {
        throw Exception('No extract for ${track?.id ?? 'this question'}');
      }
      source = ProgressiveAudioSource(Uri.parse(url), tag: item);
    }

    await _player.pause();
    await _playlist.clear();
    await _playlist.add(source);
    await setShuffleMode(AudioServiceShuffleMode.none);
    await skipToQueueItem(0);
    unawaited(_player.play());
  }

  @override
  Future<void> pause() async {
    _player.pause();
  }

  @override
  Future<void> stop() async {
    Logger.root.info('stopping player');
    _saveEpisode();
    await episodeProgress.flush();
    await _player.stop();
    await super.stop();
    Logger.root.info('saving queue');
    _saveQueueToFile();
  }

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    final res = await _itemToSource(mediaItem);
    if (res != null) {
      await _playlist.add(res);
    }
  }

  @override
  Future<void> addQueueItems(List<MediaItem> mediaItems) async {
    await _playlist.addAll(await _itemsToSources(mediaItems));
  }

  @override
  Future<void> insertQueueItem(int index, MediaItem mediaItem) async {
    //-1 == play next
    if (index == -1) index = currentIndex + 1;
    final res = await _itemToSource(mediaItem);
    if (res != null) {
      await _playlist.insert(index, res);
    }
  }

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    try {
      await _playlist.clear();
    } catch (e) {
      Logger.root.log(Level.WARNING, 'Unable to clear queue.');
    }
    if (queue.isNotEmpty) {
      await _playlist.addAll(await _itemsToSources(queue));
    } else {
      try {
        GetIt.I<AudioHandler>().stop();
      } catch (e) {
        Logger.root.warning("Can't stop audioHandler.");
      }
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

      await _playlist.removeAt(shuffledIndex);
    } else {
      await _playlist.removeAt(index);
    }
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    await _playlist.removeAt(index);
  }

  /// Moves a track of the queue, as it is shown: in the random order too.
  Future<void> moveQueueItem(int from, int to) async {
    _rearranging = true;
    try {
      if (_player.shuffleModeEnabled) {
        _randomOrder.move(from, to);
        await _player.shuffle();
      } else {
        await _playlist.move(from, to);
      }
    } finally {
      _rearranging = false;
    }
    // The current track may have another place now
    currentIndex = _getQueueIndex(_player.currentIndex ?? 0,
        shuffleModeEnabled: _player.shuffleModeEnabled);
    playbackState.add(playbackState.value.copyWith(queueIndex: currentIndex));
  }

  @override
  Future<void> skipToNext() {
    _saveEpisode();
    return _player.seekToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    final MediaItem? item = _loadedItem;
    // Going back to the beginning of an episode would lose where it was left
    if (item != null && isPodcast(item)) {
      _saveEpisode();
      await _player.seekToPrevious();
      return;
    }
    if ((_player.position.inSeconds) <= 5) {
      _player.seekToPrevious();
    } else {
      _player.seek(Duration.zero);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _playlist.children.length) return;
    _saveEpisode();
    final int source =
        _player.shuffleModeEnabled ? _player.shuffleIndices[index] : index;
    await _player.seek(_startOf(source), index: source);
  }

  @override
  Future<void> seek(Duration position) async {
    final MediaItem? item = _loadedItem;
    await _player.seek(position);
    if (item == null || !isPodcast(item)) return;
    // Back to the beginning, on purpose this time
    position < const Duration(seconds: 10)
        ? episodeProgress.restart(item.id)
        : episodeProgress.save(
            item.id, position, _player.duration ?? item.duration);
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
      await _player.shuffle();
    }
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

    if (settings.ignoreInterruptions == true) {
      _player = AudioPlayer(handleInterruptions: false);
      // Handle audio interruptions. (ignore)
      session.interruptionEventStream.listen((_) {});
      // Handle unplugged headphones. (ignore)
      session.becomingNoisyEventStream.listen((_) {});
    } else {
      _player = AudioPlayer();
    }

    _loadEmptyPlaylist()
        .then((_) => Logger.root.info('audio player initialized!'));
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
        cache.checkTrackFavorite(Track(id: item.id));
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
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[_player.processingState]!,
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

  Future<void> _loadEmptyPlaylist() async {
    try {
      Logger.root.info('Loading empty playlist...');
      await _player.setAudioSource(_playlist);
    } catch (e) {
      Logger.root.severe('Error loading empty playlist: $e');
    }
  }

  Future<List<AudioSource>> _itemsToSources(List<MediaItem> mediaItems) async {
    // The same for the whole queue: asking the platform again for every track
    // made long playlists slow to start.
    final String offlineDirectory = await _getOfflineDirectory();
    final int quality = await getStreamQuality();
    final sources = await Future.wait(mediaItems.map((mi) => _itemToSource(mi,
        offlineDirectory: offlineDirectory, quality: quality)));
    return sources.whereType<AudioSource>().toList();
  }

  String? _offlineDirectory;
  Future<String> _getOfflineDirectory() async => _offlineDirectory ??=
      p.join((await getExternalStorageDirectory())!.path, 'offline/');

  Future<AudioSource?> _itemToSource(MediaItem mi,
      {String? offlineDirectory, int? quality}) async {
    final String? url = await _getTrackUrl(
      mi,
      offlineDirectory ?? await _getOfflineDirectory(),
      quality ?? await getStreamQuality(),
    );
    if (url == null) return null;
    if (url.startsWith('http')) {
      return ProgressiveAudioSource(Uri.parse(url), tag: mi);
    }
    return AudioSource.uri(Uri.parse(url), tag: mi);
  }

  Future<String?> _getTrackUrl(
      MediaItem mediaItem, String offlineDirectory, int quality) async {
    // A file of the phone, played as it is. Its address was saved with the queue
    // for when the files are not listed yet.
    if (PhoneLibrary.owns(mediaItem.id)) {
      final Object? saved =
          jsonDecode(mediaItem.extras?['playbackDetails'] ?? 'null');
      return phoneLibrary.uriOf(mediaItem.id) ??
          (saved is List ? saved.firstOrNull as String? : null);
    }

    //Check if offline
    File f = File(p.join(offlineDirectory, mediaItem.id));
    if (await f.exists()) {
      //return f.path;
      //Stream server URL
      return 'http://localhost:36958/?id=${mediaItem.id}';
    }

    //Show episode direct link
    if (mediaItem.extras?['showUrl'] != null) {
      return mediaItem.extras?['showUrl'];
    }

    //Due to current limitations of just_audio, quality fallback moved to DeezerDataSource in ExoPlayer
    //This just returns fake url that contains metadata
    List? streamPlaybackDetails =
        jsonDecode(mediaItem.extras?['playbackDetails'] ?? 'null');
    String streamItemId = mediaItem.id;

    //If Deezer provided a FALLBACK track, use the playbackDetails and id from the fallback track
    //for streaming (original stream unavailable)
    if (mediaItem.extras?['fallbackId'] != null) {
      streamItemId = mediaItem.extras?['fallbackId'];
      streamPlaybackDetails =
          jsonDecode(mediaItem.extras?['playbackDetailsFallback'] ?? 'null');
    }

    if ((streamPlaybackDetails ?? []).length < 3) return null;
    String url =
        'http://localhost:36958/?q=$quality&id=${mediaItem.id}&streamTrackId=$streamItemId&trackToken=${streamPlaybackDetails?[2]}&mv=${streamPlaybackDetails?[1]}&md5origin=${streamPlaybackDetails?[0]}';
    return url;
  }

  /// Get requested stream quality based on connection and settings.
  Future<int> getStreamQuality() async {
    int quality = settings.getQualityInt(settings.mobileQuality);
    List<ConnectivityResult> conn = await Connectivity().checkConnectivity();
    if (conn.contains(ConnectivityResult.wifi)) {
      quality = settings.getQualityInt(settings.wifiQuality);
    }
    return quality;
  }

  /// Load new queue of MediaItems to just_audio & seek to given index & position
  Future _loadQueueAtIndex(List<MediaItem> newQueue, int index,
      {Duration position = Duration.zero}) async {
    //Set requested index
    _requestedIndex = index;

    //Clear old playlist from just_audio
    await _playlist.clear();

    // Convert new queue to AudioSources playlist & add to just_audio (Concurrent approach)
    await _playlist.addAll(await _itemsToSources(newQueue));

    //Seek to correct position & index
    try {
      await _player.seek(position, index: index);
    } catch (e, st) {
      Logger.root.severe('Error loading tracks', e, st);
    }
    _requestedIndex = -1;
  }

  //Replace queue, play specified item index
  Future _loadQueueAndPlayAtIndex(
      QueueSource newQueueSource, List<MediaItem> newQueue, int index) async {
    _saveEpisode();
    await episodeProgress.ready;
    // Pauze platback if playing (Player seems to crash on some devices otherwise)
    await pause();
    //Set requested index
    _requestedIndex = index;

    queueSource = newQueueSource;
    await updateQueue(newQueue);
    await setShuffleMode(AudioServiceShuffleMode.none);
    await skipToQueueItem(index);

    play();
    _requestedIndex = -1;
  }

  /// Attempt to load more tracks when queue ends
  Future _onQueueEnd() async {
    //Flow
    if (queueSource == null || PhoneLibrary.owns(queueSource?.id)) return;

    List<Track> tracks = [];
    if (network.isOffline) {
      // Endless sources go on with what is on the device
      switch (queueSource?.source) {
        case 'flow' || 'smartradio' || 'libraryshuffle' || 'mix':
          tracks = await musicLibrary.offlineFlow(length: 50);
      }
      await _extendQueue(tracks);
      return;
    }
    switch (queueSource?.source) {
      case 'flow':
        tracks = await deezerAPI.flow();
        break;
      //SmartRadio/Artist radio
      case 'smartradio':
        tracks = await deezerAPI.smartRadio(queueSource!.id ?? '');
        break;
      //Library shuffle
      case 'libraryshuffle':
        tracks = await deezerAPI.libraryShuffle(start: queue.value.length);
        break;
      case 'mix':
        tracks = await deezerAPI.playMix(queueSource!.id ?? '');
        break;
      case 'playlist':
        // Get current position
        int pos = queue.value.length;
        // Load 25 more tracks from playlist
        tracks =
            await deezerAPI.playlistTracksPage(queueSource!.id!, pos, nb: 25);
        break;
      default:
        Logger.root.info('Reached end of queue source: ${queueSource?.source}');
        break;
    }

    await _extendQueue(tracks);
  }

  Future<void> _extendQueue(List<Track> tracks) async {
    // Deduplicate tracks already in queue with the same id
    final Set<String> queueIds = queue.value.map((mi) => mi.id).toSet();
    tracks.removeWhere((track) => queueIds.contains(track.id));
    List<MediaItem> extraTracks =
        tracks.map<MediaItem>((t) => t.toMediaItem()).toList();
    if (extraTracks.isNotEmpty) await addQueueItems(extraTracks);
  }

  bool _isRecovering = false;
  int _failures = 0;

  /// A track could not be played. The player alone would just stop there.
  Future<void> _onPlaybackError(PlayerException error) async {
    Logger.root.severe('Playback error: $error');
    if (error.message == 'Connection aborted' || _isRecovering) return;
    _isRecovering = true;
    try {
      await _recover();
    } catch (e, st) {
      Logger.root.severe('Could not recover from a playback error', e, st);
    } finally {
      _isRecovering = false;
    }
  }

  /// Goes on with the next track that can be played: without a network, one that
  /// is on the device.
  Future<void> _recover() async {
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
      // Several in a row: something else is wrong, do not run through the queue
      if (++_failures > 3) {
        _failures = 0;
        await pause();
        return;
      }
      for (int i = failed + 1; i < items.length && next == null; i++) {
        if (musicLibrary.isPlayable(items[i].id)) next = i;
      }
      Fluttertoast.showToast(
          msg: "'%s' can't be played".i18n.replaceFirst('%s', items[failed].title),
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
    _requestedIndex = next;
    await setShuffleMode(AudioServiceShuffleMode.none);
    await _playlist.clear();
    await _playlist.addAll(await _itemsToSources(items));
    await _player.setAudioSource(_playlist, initialIndex: next);
    _requestedIndex = -1;
    if (wasPlaying) unawaited(_player.play());
  }

  Future<void> _addToHistory(MediaItem item) async {
    // Id = '0' is a blindtestpreview track which should not be logged to history
    if (!_player.playing || item.id == '0') return;
    if (item.extras?['showUrl'] != null) return;

    _failures = 0;

    // Scrobble to LastFM, later if there is no network
    if (settings.lastFMPassword != null && _loggedTrackId != item.id) {
      _loggedTrackId = item.id;
      unawaited(musicLibrary.scrobble({
        'track': item.title,
        'artist': item.artist ?? '',
        'album': item.album,
      }));
    }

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
  void _scheduleQueueSave() {
    _queueSaveTimer?.cancel();
    _queueSaveTimer = Timer(const Duration(seconds: 2), _saveQueueToFile);
  }

  JsonFile? _queueFile;
  Future<JsonFile> _getQueueFile() async =>
      _queueFile ??= JsonFile(await _getQueueFilePath());

  //Export queue to JSON
  Future _saveQueueToFile() async {
    _queueSaveTimer?.cancel();
    // Nothing to save before the previous one is back
    if (queue.value.isEmpty || !_queueRestored.isCompleted) return;
    await (await _getQueueFile()).write({
      'index': _player.currentIndex,
      'queue': queue.value
          .map<Map<String, dynamic>>(
              (mi) => MediaItemConverter.mediaItemToMap(mi))
          .toList(),
      'position': _player.position.inMilliseconds,
      'queueSource': (queueSource ?? QueueSource()).toJson(),
      'loopMode': LoopMode.values.indexOf(_player.loopMode)
    });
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
    await stop();
    await _player.dispose();
  }

  //Restore queue & playback info from path
  Future loadQueueFromFile() async {
    try {
      final Object? json = await (await _getQueueFile()).read();
      // Something was started meanwhile: do not replace it
      if (json is! Map<String, dynamic> || _playlist.children.isNotEmpty) return;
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
      await _loadQueueAtIndex(savedQueue, lastIndex, position: lastPos);
      Logger.root.info('saved queue loaded from file!');
    } finally {
      if (!_queueRestored.isCompleted) _queueRestored.complete();
    }
  }

  Future removeSavedQueueFile() async => (await _getQueueFile()).delete();

  Future authorizeLastFM() async {
    if (settings.lastFMPassword == null) return;
    // Signs in when there is something to send
    musicLibrary.scrobbler = (data, date) async {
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
    musicLibrary.scrobbler = null;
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
    // Update quality by reconverting all items in the queue to new AudioSources
    if (_player.playing) {
      // Pauze playback if playing (Player seems to crash on some devices otherwise)
      await pause();
      await _loadQueueAtIndex(queue.value, queueState.queueIndex ?? 0,
          position: _player.position);
      await _player.play();
    } else {
      await _loadQueueAtIndex(queue.value, queueState.queueIndex ?? 0,
          position: _player.position);
    }
  }

  //Play track from album
  Future playFromAlbum(Album album, String trackId) async {
    await playFromTrackList(album.tracks ?? [], trackId,
        QueueSource(id: album.id, text: album.title, source: 'album'));
  }

  //Play mix by track
  Future playMix(String trackId, String trackTitle) async {
    List<Track> tracks;
    if (await isConnected()) {
      tracks = await deezerAPI.playMix(trackId);
    } else {
      final Track? track = await offlineLibrary.track(trackId);
      final Artist? artist = track?.artists?.firstOrNull;
      tracks = artist == null
          ? await musicLibrary.offlineFlow()
          : await musicLibrary.offlineMixAround(artist);
    }
    if (tracks.isEmpty) return _tellNothingOffline();
    await playFromTrackList(
        tracks,
        tracks[0].id ?? '',
        QueueSource(
            id: trackId,
            text: 'Mix based on'.i18n + ' $trackTitle',
            source: 'mix'));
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

  //Load smart track list as queue, start from beginning
  Future playFromSmartTrackList(SmartTrackList stl) async {
    //Load from API if no tracks
    if ((stl.tracks?.length ?? 0) == 0) {
      if (!await isConnected()) {
        // Flow made on the device
        stl.tracks = await musicLibrary.offlineFlow();
        if (stl.tracks!.isEmpty) return _tellNothingOffline();
      } else if (stl.id == 'flow') {
        //Flow songs cannot be accessed by smart track list call
        stl.tracks = await deezerAPI.flow(type: stl.flowType);
      } else {
        stl = await deezerAPI.smartTrackList(stl.id ?? '') ?? SmartTrackList();
      }
    }
    QueueSource queueSource = QueueSource(
        id: stl.id,
        source: (stl.id == 'flow') ? 'flow' : 'smarttracklist',
        text: stl.title ??
            ((stl.id == 'flow') ? 'Flow'.i18n : 'Smart track list'.i18n));
    if (stl.tracks?.isEmpty ?? true) return;
    await playFromTrackList(
        stl.tracks!, stl.tracks!.first.id ?? '', queueSource);
  }

  void _tellNothingOffline() => _showError(
      'Nothing to play offline yet. Download some music first.'.i18n);

  int? get audioSessionId => _player.androidAudioSessionId;
  Stream<int?> get audioSessionIdStream => _player.androidAudioSessionIdStream;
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
