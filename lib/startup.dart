import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:audio_service/audio_service.dart';
import 'package:get_it/get_it.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:logging/logging.dart';

import 'api/cache.dart';
import 'api/deezer.dart';
import 'api/download.dart';
import 'api/episode_progress.dart';
import 'api/music_library.dart';
import 'main.dart';
import 'service/audio_service.dart';
import 'service/service_locator.dart';
import 'service/surfaces.dart';
import 'settings.dart';
import 'ui/cached_image.dart';
import 'utils/connectivity.dart';
import 'utils/logging.dart';

/// Reads what the first frame needs.
Future<void> prepareRun() async {
  await initializeLogging();
  Logger.root.info('Starting Alchemy...');
  await Future.wait([
    Settings().loadSettings().then((loaded) => settings = loaded),
    Cache.load().then((loaded) => cache = loaded),
    imagesDatabase.indexOfflineImages(),
  ]);
}

final Completer<void> _localLibrary = Completer<void>();

/// Completes once downloads and saved pages can be read.
Future<void> get localLibraryReady => _localLibrary.future;

Future<void>? _services;

/// Starts everything that does not need a screen. Android Auto, the widgets and
/// a headset can start the app without ever showing one: nothing here may depend
/// on a widget being built.
Future<void> startServices() => _services ??= _startServices();

Future<void> _startServices() async {
  // Set by a widget once there is a screen. The car does not have one.
  // ignore: invalid_use_of_visible_for_testing_member
  I18n.define(settings.locale ?? PlatformDispatcher.instance.locale);

  unawaited(_openLocalLibrary());
  await setupServiceLocator();
  final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
  await player.waitForPlayerInitialization();
  player.playbackState.listen((state) {
    playerBarState.setPlayerBarState(
      state.processingState != AudioProcessingState.idle &&
          player.mediaItem.value != null,
    );
  });

  await localLibraryReady;
  inBackground('session', startSession);
  inBackground('episodes', () => episodeProgress.ready);
  inBackground('saved queue', player.loadQueueFromFile);
  inBackground('Last.fm', player.authorizeLastFM);
  inBackground('surfaces', () => surfaces.start(player));
}

Future<void> _openLocalLibrary() async {
  for (final Future<void> Function() step in [
    downloadManager.openLibrary,
    musicLibrary.init,
  ]) {
    try {
      await step();
    } catch (e, st) {
      Logger.root.severe('Local library partly unavailable', e, st);
    }
  }
  _localLibrary.complete();
}

/// Connects to the account. Called again after logging in.
Future<void> startSession() async {
  if (settings.arl == null) return;
  deezerAPI.keyBag.arl = settings.arl;
  // Reads downloaded files too: needed even without a network
  await surfaces.startServer(settings.arl);
  network.forgetSession();
  await network.start(forced: settings.forceOffline);
}

/// Offline mode chosen by the user, kept until they turn it off.
Future<void> setOfflineMode(bool value) async {
  settings.forceOffline = value;
  await settings.save();
  await network.setForced(value);
}

/// One failure does not stop the rest.
void inBackground(String name, FutureOr<void> Function() task) {
  Future.sync(task).catchError((Object e, StackTrace st) {
    Logger.root.severe('Startup task failed: $name', e, st);
  });
}
