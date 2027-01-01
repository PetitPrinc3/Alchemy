import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:alchemy_surfaces/phone_music.dart';
import 'package:audio_service/audio_service.dart';
import 'package:get_it/get_it.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api/backup.dart';
import 'api/cache.dart';
import 'api/download.dart';
import 'api/episode_progress.dart';
import 'api/music_library.dart';
import 'api/phone_library.dart';
import 'main.dart';
import 'service/audio_service.dart';
import 'service/service_locator.dart';
import 'service/surfaces.dart';
import 'service/sync.dart';
import 'settings.dart';
import 'translations.i18n.dart';
import 'ui/cached_image.dart';
import 'ui/menu.dart' show toast;
import 'utils/connectivity.dart';
import 'utils/json_file.dart';
import 'utils/logging.dart';

/// Reads what the first frame needs.
Future<void> prepareRun() async {
  await initializeLogging();
  Logger.root.info('Starting Alchemy...');
  await Future.wait([
    Settings().loadSettings().then((loaded) {
      settings = loaded;
      // The first covers depend on it. Not before: the settings say what is
      // allowed on mobile data
      return dataUse.check();
    }),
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
  inBackground('copy', _startCopies);
}

Future<void> _openLocalLibrary() async {
  for (final Future<void> Function() step in [
    downloadManager.openLibrary,
    musicLibrary.init,
    _openPhoneLibrary,
  ]) {
    try {
      await step();
    } catch (e, st) {
      Logger.root.severe('Local library partly unavailable', e, st);
    }
  }
  _localLibrary.complete();
  // The files themselves can take a moment: nothing waits for them
  inBackground('music of the phone', refreshPhoneMusic);
}

/// Once the app has nothing better to do.
Future<void> _startCopies() async {
  final String folder = (await getApplicationDocumentsDirectory()).path;
  await autoCopy.open(JsonFile(p.join(folder, 'copies.json')));
  await librarySync.open(
    JsonFile(p.join(folder, 'sync.json')),
    JsonFile(p.join(folder, 'sync_base.json')),
  );
  await Future<void>.delayed(const Duration(seconds: 20));
  await syncIfDue();
  await makeCopyIfDue();
}

/// Tells the user when the sync needs them, and only then.
Future<void> syncIfDue() async {
  if (!librarySync.isOn) return;
  await network.ready;
  final bool wasWaiting = librarySync.needsUser;
  await librarySync.syncIfDue();
  if (librarySync.needsUser && !wasWaiting) {
    toast('The sync of your library needs you. See the settings.'.i18n);
  }
}

/// Tells the user when their copies stop, and only then.
Future<void> makeCopyIfDue() async {
  if (await autoCopy.makeIfDue()) {
    toast('The copy of your library could not be made. See the settings.'.i18n);
  }
}

final PhoneMusic _phoneMusic = PhoneMusic();

Future<void> _openPhoneLibrary() async {
  final String folder = (await getApplicationDocumentsDirectory()).path;
  await phoneLibrary.open(
    JsonFile(p.join(folder, 'phone_library.json')),
    scan: _phoneMusic.scan,
  );
  _phoneMusic.listen(() => inBackground('music of the phone', refreshPhoneMusic));
}

/// Reads the music files again. Does not ask for the permission.
Future<void> refreshPhoneMusic() async {
  final PhoneMusicAccess access = await _phoneMusic.access();
  await phoneLibrary.refresh(isAllowed: access.isGranted);
}

/// Asks for the permission, then reads the files. False if the system no longer
/// asks: it can only be changed in its settings.
Future<bool> askForPhoneMusic() async {
  final PhoneMusicAccess access = await _phoneMusic.access();
  bool canAsk = true;
  if (!access.isGranted) {
    final PermissionStatus answer =
        await (access.sdk >= 33 ? Permission.audio : Permission.storage)
            .request();
    canAsk = !answer.isPermanentlyDenied;
  }
  await refreshPhoneMusic();
  return canAsk;
}

/// Starts what plays the music, then watches the network.
Future<void> startSession() async {
  // Reads downloaded files too: needed even without a network
  try {
    await surfaces.streamAddress();
  } catch (e) {
    // Asked for again by the first track
    Logger.root.severe('The local server did not start: $e');
  }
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
