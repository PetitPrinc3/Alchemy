import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:audio_service/audio_service.dart';
import 'package:alchemy/fonts/line_icons.dart';
import 'package:alchemy/ui/library_screen.dart';
import 'package:alchemy/ui/restartable.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get_it/get_it.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:logging/logging.dart';
import 'package:move_to_background/move_to_background.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:quick_actions/quick_actions.dart';
//import 'package:restart_app/restart_app.dart';

import 'api/definitions.dart';
import 'api/download.dart';
import 'api/google_account.dart';
import 'api/listening.dart';
import 'api/music_library.dart';
import 'api/other_versions.dart';
import 'api/user_library.dart';
import 'api/version_finder.dart';
import 'service/alerts.dart';
import 'service/audio_service.dart';
import 'service/surfaces.dart';
import 'service/sync.dart';
import 'service/updates.dart';
import 'settings.dart';
import 'startup.dart';
import 'translations.i18n.dart';
import 'ui/bottom_bar.dart';
import 'ui/logo.dart';
import 'ui/components.dart';
import 'ui/details_screens.dart';
import 'ui/downloaded_screen.dart';
import 'ui/home_screen.dart';
import 'ui/migration_screen.dart';
import 'ui/links.dart';
import 'ui/lyrics.dart';
import 'ui/menu.dart';
import 'ui/settings_screen.dart';
import 'ui/settings/updates_screen.dart';
import 'ui/welcome_screen.dart';
import 'ui/expandable_player.dart';
import 'ui/search.dart';
import 'ui/shared.dart';
import 'ui/theme.dart';
import 'utils/connectivity.dart';
import 'utils/navigator_keys.dart';

late Function updateTheme;

/// Shown while the player starts. Takes over from the launch screen of Android
/// without a cut: same background, same flask, at the same place and size.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  static const double logoSize = 160;

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: AlchemyColors.night,
        child: Center(child: LiveLogo(size: logoSize, isFilling: true)),
      );
}

class PlayerBarState with ChangeNotifier {
  bool _playerBarState = false;
  bool get state => _playerBarState;
  void setPlayerBarState(bool state) {
    // Called on every playback event, listened to by every screen
    if (_playerBarState == state) return;
    _playerBarState = state;
    notifyListeners();
  }
}

PlayerBarState playerBarState = PlayerBarState();

/// Tab on screen. Tabs stay alive when hidden: those showing data that may have
/// changed listen to it to refresh when they come back.
final ValueNotifier<int> selectedTab = ValueNotifier(0);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await prepareRun();
  // Shared by the screens, Android Auto and the widgets
  unawaited(startServices());

  runApp(const Restartable(child: AlchemyApp()));

  // Ask once the app is on screen instead of delaying the first frame
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (await Permission.notification.isDenied) {
      await Permission.notification.request();
    }
  });
}

class AlchemyApp extends StatefulWidget {
  const AlchemyApp({super.key});

  @override
  _AlchemyAppState createState() => _AlchemyAppState();
}

class _AlchemyAppState extends State<AlchemyApp> {
  @override
  void initState() {
    //Make update theme global
    updateTheme = _updateTheme;
    _updateTheme();
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
  }

  void _updateTheme() {
    setState(() {
      settings.themeData;
    });
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        systemNavigationBarColor: settings.themeData.bottomAppBarTheme.color,
        systemNavigationBarIconBrightness: settings.isDark
            ? Brightness.light
            : Brightness.dark,
        statusBarColor: Colors.transparent,
      ),
    );
    Future.microtask(() => settings.save());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Alchemy',
      debugShowCheckedModeBanner: false,
      shortcuts: <ShortcutActivator, Intent>{
        ...WidgetsApp.defaultShortcuts,
        LogicalKeySet(LogicalKeyboardKey.select):
            const ActivateIntent(), // DPAD center key, for remote controls
      },
      theme: settings.themeData,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: supportedLocales,
      home: PopScope(
        canPop: false, // Prevent full app exit
        onPopInvokedWithResult: (bool didPop, Object? result) async {
          if (playerSheet.isOpen) {
            playerSheet.close();
            return;
          }

          // When at least 1 layer inside a custom navigator screen,
          // let the back button move back down the custom navigator stack
          if (customNavigatorKey.currentState?.canPop() ?? false) {
            await customNavigatorKey.currentState!.maybePop();
            return;
          }

          // When on a root screen of the custom navigator, move app to background with back button
          await MoveToBackground.moveTaskToBack();
          return;
        },
        child: I18n(initialLocale: settings.locale, child: const _FirstScreen()),
      ),
      navigatorKey: mainNavigatorKey,
    );
  }
}

/// The welcome, once, then the app.
class _FirstScreen extends StatefulWidget {
  const _FirstScreen();

  @override
  State<_FirstScreen> createState() => _FirstScreenState();
}

class _FirstScreenState extends State<_FirstScreen> {
  bool _wantsImport = false;

  void _start({bool withImport = false}) {
    setState(() {
      settings.isWelcomed = true;
      _wantsImport = withImport;
    });
    inBackground('settings', settings.save);
  }

  @override
  Widget build(BuildContext context) => settings.isWelcomed
      ? MainScreen(opensImporter: _wantsImport)
      : WelcomeScreen(
          onStart: _start,
          onImport: () => _start(withImport: true),
        );
}

class MainScreen extends StatefulWidget {
  /// Shows where to import music from, once it is ready
  final bool opensImporter;
  const MainScreen({this.opensImporter = false, super.key});

  @override
  _MainScreenState createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen>
    with SingleTickerProviderStateMixin {
  late final AppLifecycleListener _lifeCycleListener;
  static const List<Widget> _screens = [
    HomeScreen(),
    SearchScreen(),
    LibraryScreen(),
    SettingsScreen(),
  ];
  Future<void>? _initialization;
  int _selected = 0;

  /// Tabs opened at least once. The others are not built yet.
  final Set<int> _openedTabs = {0};
  final FocusScopeNode _navigationFocus = FocusScopeNode();
  final FocusNode _screenFocus = FocusNode();
  final FocusNode _keyboardFocus = FocusNode();
  StreamSubscription? _urlLinkStream;
  int _keyPressed = 0;

  @override
  void initState() {
    _lifeCycleListener = AppLifecycleListener(
      onStateChange: _onLifeCycleChanged,
    );
    _initialization = _init();
    selectedTab
      ..value = 0
      ..addListener(_onTab);
    super.initState();
  }

  /// Only what the first screen needs is awaited: the audio player.
  /// Everything else runs on its own, and one failure does not stop the rest.
  Future<void> _init() async {
    inBackground('display mode', _setDisplayMode);
    await startServices();

    // These need the activity
    inBackground('download manager', downloadManager.init);
    inBackground('quick actions', _prepareQuickActions);
    inBackground('deep links', _setupDeepLinks);
    inBackground('shortcut', _loadPreloadInfo);
    if (mounted) {
      surfaces.onOpen = _openFromWidget;
      GetIt.I<AudioPlayerHandler>().onRefused = _onRefused;
      _replacements = otherVersions.found.listen(_onReplaced);
    }
    if (widget.opensImporter) inBackground('import', _openImporter);
    inBackground('new episodes', () async {
      await localLibraryReady;
      alerts.start();
    });
    inBackground('update check', updater.checkDaily);
    inBackground('google account',
        () => googleAccount.use(settings.refusedTracks == RefusedTracks.account));
  }

  /// With the Google account of the user: what is wrong is for the settings.
  void _onRefused(Track track, String reason) {
    if (!GoogleAccount.failures.contains(reason)) return;
    otherVersions.note(track, reason);
    inBackground('google account', googleAccount.refresh);
  }

  StreamSubscription<Refused>? _replacements;
  final List<Refused> _replaced = [];

  /// A whole playlist can be downloaded: said once for all of them.
  void _onReplaced(Refused about) {
    _replaced.add(about);
    if (_replaced.length > 1) return;
    Timer(const Duration(milliseconds: 1500), () {
      toast(_replaced.length == 1
          ? 'YouTube refuses “%s”: another version plays'
              .i18n
              .replaceFirst('%s', _replaced.first.original.title ?? '')
          : 'YouTube refuses %s tracks: other versions replace them'
              .i18n
              .replaceFirst('%s', '${_replaced.length}'));
      _replaced.clear();
    });
  }

  Future<void> _openImporter() async {
    // The page it opens on is not built yet
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final BuildContext? context = customNavigatorKey.currentContext;
    if (context != null && context.mounted) await openImporter(context);
  }

  /// Waits for the pages when the app opens on this one.
  Future<void> _screensReady() async {
    await _initialization;
    for (int i = 0; i < 60 && customNavigatorKey.currentState == null; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> _push(Widget page) async {
    await _screensReady();
    await customNavigatorKey.currentState
        ?.push(MaterialPageRoute<void>(builder: (context) => page));
  }

  /// From the notification of an episode
  static const String _podcastScreen = 'podcast:';

  Future<void> _openPodcast(String id) async {
    await localLibraryReady;
    await _push(ShowScreen(userLibrary.shows
        .firstWhere((show) => show.id == id, orElse: () => Show(id: id))));
  }

  /// Over the player, like from its button.
  Future<void> _openLyrics() async {
    final MediaItem? item = GetIt.I<AudioPlayerHandler>().mediaItem.value;
    if (item == null || LyricsScreen.isOpen) return;
    await _screensReady();
    playerSheet.open();
    await mainNavigatorKey.currentState?.push(MaterialPageRoute<void>(
        builder: (context) => LyricsScreen(track: Track.fromMediaItem(item))));
  }

  Future<void> _openShared(String screen) async {
    await localLibraryReady;
    await _screensReady();
    final Widget? page = await pageOfShared(screen);
    if (page != null) await _push(page);
  }

  /// Shortcut of a widget, or notification
  void _openFromWidget(String screen) {
    if (screen == 'lyrics') {
      inBackground('shortcut', _openLyrics);
      return;
    }
    playerSheet.close();
    switch (screen) {
      case 'search':
        _selectTab(1);
      case 'downloads':
        _selectTab(2);
        inBackground('shortcut', () => _push(const DownloadedScreen()));
      case 'player':
        playerSheet.open();
      case 'updates':
        inBackground('shortcut', () => _push(const UpdatesScreen()));
      default:
        inBackground(
          'shortcut',
          () => screen.startsWith(sharedScreen)
              ? _openShared(screen)
              : screen.startsWith(_podcastScreen)
              ? _openPodcast(screen.substring(_podcastScreen.length))
              : _startPreload(screen),
        );
    }
  }

  Future<void> _setDisplayMode() async {
    if ((settings.displayMode ?? -1) >= 0) {
      final modes = await FlutterDisplayMode.supported;
      if (modes.length - 1 >= settings.displayMode!.toInt()) {
        await FlutterDisplayMode.setPreferredMode(
          modes[settings.displayMode!.toInt()],
        );
      }
    }
  }

  void _prepareQuickActions() {
    const QuickActions quickActions = QuickActions();
    quickActions.initialize(_startPreload);

    //Actions
    quickActions.setShortcutItems([
      ShortcutItem(
        type: 'favorites',
        localizedTitle: 'Favorites'.i18n,
        icon: 'ic_favorites',
      ),
      ShortcutItem(type: 'flow', localizedTitle: 'Flow'.i18n, icon: 'ic_flow'),
    ]);
  }

  Future<void> _startPreload(String type) async {
    // Launched from a shortcut, the player may still be starting
    await _initialization;
    await network.ready;
    if (type == 'flow') {
      await GetIt.I<AudioPlayerHandler>().playFromMix(Mix(id: 'flow'));
      return;
    }
    if (type == 'favorites') {
      final Playlist loved = await musicLibrary
          .lovedTracks()
          .firstWhere((list) => list.tracks?.isNotEmpty ?? false);
      final Track first = loved.tracks!.firstWhere(
        (t) => musicLibrary.isPlayable(t.id),
        orElse: () => loved.tracks!.first,
      );
      await GetIt.I<AudioPlayerHandler>()
          .playFromPlaylist(loved, first.id ?? '');
    }
  }

  Future<void> _loadPreloadInfo() async {
    String info =
        await DownloadManager.platform.invokeMethod('getPreloadInfo') ?? '';
    if (info.isEmpty) return;
    await _startPreload(info);
  }

  @override
  void dispose() {
    surfaces.onOpen = null;
    GetIt.I<AudioPlayerHandler>().onRefused = null;
    _replacements?.cancel();
    _urlLinkStream?.cancel();
    _lifeCycleListener.dispose();
    selectedTab.removeListener(_onTab);
    _navigationFocus.dispose();
    _screenFocus.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  void _onLifeCycleChanged(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.detached:
        Logger.root.info('App detached.');
        // The player goes on without the screens, for the car and the widgets.
        // Swiping the app away stops it, see `onTaskRemoved`.
      case AppLifecycleState.hidden:
        // Android may close the app from now on, without a word
        inBackground('library', userLibrary.flush);
        inBackground('listening', listening.flush);
        inBackground('sync', librarySync.onHidden);
      case AppLifecycleState.resumed:
        inBackground('player', surfaces.checkPlayback);
        // The app can stay open for weeks
        inBackground('copy', makeCopyIfDue);
        inBackground('sync', syncIfDue);
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
    }
  }

  /// Opens the link that started the app, then those received while it runs.
  Future<void> _setupDeepLinks() async {
    final AppLinks appLinks = AppLinks();
    await network.ready;
    if (!mounted) return;
    // The stream also delivers the initial link
    _urlLinkStream = appLinks.stringLinkStream.listen((String link) {
      Logger.root.info('Opening deeplink: $link');
      inBackground('link', () => openLink(link));
    });
  }

  void _handleKey(
    KeyEvent event,
    FocusScopeNode navigationBarFocusNode,
    FocusNode screenFocusNode,
  ) {
    FocusNode? primaryFocus = FocusManager.instance.primaryFocus;

    // Movement to navigation bar and back
    if (event is KeyDownEvent) {
      final logicalKey = event.logicalKey;
      final keyCode = logicalKey.keyId;

      if (logicalKey == LogicalKeyboardKey.tvContentsMenu) {
        // Menu key on Android TV
        focusToNavbar(navigationBarFocusNode);
      } else if (keyCode == 0x100070000127) {
        // EPG key on Hisense TV (example, you need to find correct LogicalKeyboardKey or define it)
        focusToNavbar(navigationBarFocusNode);
      } else if (logicalKey == LogicalKeyboardKey.arrowLeft ||
          logicalKey == LogicalKeyboardKey.arrowRight) {
        if ((_keyPressed == LogicalKeyboardKey.arrowLeft.keyId &&
                logicalKey == LogicalKeyboardKey.arrowRight) ||
            (_keyPressed == LogicalKeyboardKey.arrowRight.keyId &&
                logicalKey == LogicalKeyboardKey.arrowLeft)) {
          // LEFT + RIGHT
          focusToNavbar(navigationBarFocusNode);
        }
        _keyPressed = logicalKey.keyId;
        Future.delayed(const Duration(milliseconds: 100), () {
          _keyPressed = 0;
        });
      } else if (logicalKey == LogicalKeyboardKey.arrowDown) {
        // If it's bottom row, go to navigation bar
        var row = primaryFocus?.parent;
        if (row != null) {
          var column = row.parent;
          if (column?.children.last == row) {
            focusToNavbar(navigationBarFocusNode);
          }
        }
      } else if (logicalKey == LogicalKeyboardKey.arrowUp) {
        if (navigationBarFocusNode.hasFocus) {
          screenFocusNode
              .parent!
              .parent
              ?.children
              .last // children.last is used for handling "playlists" screen in library. The inner navigator can hold 2 screens.
              .nextFocus(); // nextFocus is used instead of requestFocus because it focuses on last, bottom, non-visible tile of main page
        }
      }
    }
  }

  void focusToNavbar(FocusScopeNode navigatorFocusNode) {
    navigatorFocusNode.requestFocus();
    navigatorFocusNode.focusInDirection(
      TraversalDirection.down,
    ); // If player bar is hidden, focus won't be visible, so go down once more
  }

  /// Goes to a tab, or back to its root if it is already the current one.
  void _selectTab(int index) {
    customNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    if (index == _selected) return;
    setState(() {
      _selected = index;
      _openedTabs.add(index);
    });
    selectedTab.value = index;
  }

  /// Asked from a page
  void _onTab() {
    if (selectedTab.value != _selected) _selectTab(selectedTab.value);
  }

  static const List<(IconData, IconData, String)> _tabs = [
    (LineIcons.house, LineIcons.house_fill, 'Home'),
    (LineIcons.search, LineIcons.search_fill, 'Search'),
    (LineIcons.heart, LineIcons.heart_fill, 'Library'),
    (LineIcons.settings, LineIcons.settings, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _initialization,
      builder: (context, snapshot) {
        // While audio_service is initializing
        if (snapshot.connectionState != ConnectionState.done) {
          return const SplashScreen();
        }

        final bool isDark = settings.isDark;
        final Brightness icons = isDark ? Brightness.light : Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: icons,
            systemNavigationBarColor: Theme.of(context).scaffoldBackgroundColor,
            systemNavigationBarIconBrightness: icons,
          ),
          child: OrientationBuilder(
            builder: (context, orientation) => KeyboardListener(
              focusNode: _keyboardFocus,
              onKeyEvent: (event) =>
                  _handleKey(event, _navigationFocus, _screenFocus),
              // The player is above everything, navigation bar included: it
              // grows from the mini bar to the whole screen.
              child: Stack(
                children: [
                  _buildApp(orientation == Orientation.landscape),
                  const Positioned.fill(child: ExpandablePlayer()),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildApp(bool isLandscape) {
    return Scaffold(
      // Pages go on behind the round shoulders of the bar
      extendBody: true,
      bottomNavigationBar: isLandscape
          ? null
          : FocusScope(
              node: _navigationFocus,
              child: BottomBar(
                selected: _selected,
                onSelect: _selectTab,
                tabs: _tabs,
              ),
            ),
      body: Row(
        children: [
          if (isLandscape) _buildRail(),
          Expanded(
            child: Column(
              children: [
                const OfflineStrip(),
                Expanded(
                  child: _UnderStrip(
                    // Screens open in here, under the player and above the
                    // tabs. The back button is handled by the PopScope above.
                    child: Navigator(
                      key: customNavigatorKey,
                      onGenerateRoute: (route) => MaterialPageRoute(
                        settings: route,
                        builder: (context) => Focus(
                          focusNode: _screenFocus,
                          skipTraversal: true,
                          canRequestFocus: false,
                          child: _buildTabs(),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Tabs keep their content and scroll position. Rebuilding them at each
  /// visit meant loading everything again.
  Widget _buildTabs() => IndexedStack(
        index: _selected,
        children: [
          for (int i = 0; i < _screens.length; i++)
            TickerMode(
              enabled: i == _selected,
              child: ExcludeFocus(
                excluding: i != _selected,
                child: _openedTabs.contains(i)
                    ? _screens[i]
                    : const SizedBox.shrink(),
              ),
            ),
        ],
      );

  Widget _buildRail() => LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: FocusScope(
                node: _navigationFocus,
                child: NavigationRail(
                  selectedIndex: _selected,
                  onDestinationSelected: _selectTab,
                  groupAlignment: 0,
                  labelType: NavigationRailLabelType.all,
                  backgroundColor: AlchemyPalette.of(context).background,
                  selectedIconTheme:
                      IconThemeData(color: Theme.of(context).primaryColor),
                  unselectedIconTheme:
                      IconThemeData(color: Settings.secondaryText),
                  selectedLabelTextStyle:
                      TextStyle(color: Theme.of(context).primaryColor),
                  unselectedLabelTextStyle:
                      TextStyle(color: Settings.secondaryText),
                  destinations: [
                    for (final (icon, activeIcon, label) in _tabs)
                      NavigationRailDestination(
                        icon: Icon(icon),
                        selectedIcon: Icon(activeIcon),
                        label: Text(label.i18n),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// The strip is already below the status bar: what is under it does not need to
/// leave room for it again.
class _UnderStrip extends StatelessWidget {
  final Widget child;
  const _UnderStrip({required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: network,
        child: child,
        builder: (context, child) => MediaQuery.removePadding(
          context: context,
          removeTop: OfflineStrip.isVisible,
          child: child!,
        ),
      );
}
