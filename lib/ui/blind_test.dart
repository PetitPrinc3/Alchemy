import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../api/blind_questions.dart';
import '../api/blind_test.dart';
import '../api/cache.dart';
import '../api/deezer.dart';
import '../api/definitions.dart';
import '../api/phone_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'elements.dart';
import 'theme.dart';
import 'tiles.dart';
import 'wave.dart';

/// Liquid behind the pages of the game. Its height tells something: the time
/// left, or the score.
class _GamePage extends StatelessWidget {
  final String title;
  final double Function() level;
  final Widget? trailing;
  final Widget child;
  const _GamePage({
    required this.title,
    required this.level,
    required this.child,
    this.trailing,
  });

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
              // Texts are above it: kept close to the background
              color: Color.lerp(palette.background,
                  Theme.of(context).primaryColor, isDark ? 0.42 : 0.35)!,
              level: level,
            ),
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 60,
                    child: Row(
                      children: [
                        const SizedBox(width: 8),
                        IconButton(
                          icon: Icon(
                            LineIcons.cross,
                            semanticLabel: 'Close'.i18n,
                          ),
                          iconSize: 20,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Blind test'.i18n,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.secondaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: 56, child: Center(child: trailing)),
                      ],
                    ),
                  ),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chooses what to guess: titles or artists.
class BlindTestChoiceScreen extends StatefulWidget {
  final Playlist playlist;
  const BlindTestChoiceScreen(this.playlist, {super.key});

  @override
  State<BlindTestChoiceScreen> createState() => _BlindTestChoiceScreenState();
}

class _BlindTestChoiceScreenState extends State<BlindTestChoiceScreen> {
  BlindTestRanking? _ranking;

  @override
  void initState() {
    super.initState();
    GetIt.I<AudioPlayerHandler>().pause();
    _loadRanking();
  }

  bool get _isOfficial =>
      settings.blindTestType == BlindTestType.DEEZER &&
      !network.isOffline &&
      !PhoneLibrary.owns(widget.playlist.id);

  Future<void> _loadRanking() async {
    if (!_isOfficial) return;
    try {
      final BlindTestRanking? ranking =
          await BlindTestGame.of(widget.playlist, BlindTestSubType.TRACKS)
              .ranking();
      if (mounted) setState(() => _ranking = ranking);
    } catch (e) {
      Logger.root.info('Ranking not loaded: $e');
    }
  }

  void _start(BlindTestSubType type) =>
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (context) => BlindTestScreen(type, widget.playlist)));

  int _bestOnDevice(BlindTestSubType type) =>
      cache.blindTestScores['${widget.playlist.id}_${type.name}'] ?? 0;

  String? _bestOf(BlindTestSubType type) {
    if (_isOfficial) return null;
    final int best = _bestOnDevice(type);
    return best == 0 ? null : '${'Best score'.i18n} : $best';
  }

  @override
  Widget build(BuildContext context) => _GamePage(
        title: widget.playlist.title ?? '',
        level: () => 0.36,
        child: Column(
          children: [
            const Spacer(),
            Cover(widget.playlist.image, size: 200),
            if (_ranking != null)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Text(
                  [
                    '${'Best score'.i18n} : ${_ranking!.best}',
                    if (_ranking!.rank != null) '#${_ranking!.rank}',
                  ].join('   '),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const Spacer(),
            Text('Choose your game'.i18n, style: displayStyle(19)),
            const SizedBox(height: 4),
            Group(
              children: [
                GroupRow(
                  icon: LineIcons.double_note,
                  iconColor: Theme.of(context).primaryColor,
                  title: 'Titles'.i18n,
                  subtitle: _bestOf(BlindTestSubType.TRACKS) ??
                      'Guess the title of each extract'.i18n,
                  onTap: () => _start(BlindTestSubType.TRACKS),
                ),
                GroupRow(
                  icon: LineIcons.human_circle,
                  iconColor: Theme.of(context).primaryColor,
                  title: 'Artists'.i18n,
                  subtitle: _bestOf(BlindTestSubType.ARTISTS) ??
                      'Guess who is playing'.i18n,
                  onTap: () => _start(BlindTestSubType.ARTISTS),
                ),
              ],
            ),
            if (network.isOffline)
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 12, 36, 0),
                child: Text(
                  'Offline, the game is made of your downloads.'.i18n,
                  textAlign: TextAlign.center,
                ),
              ),
            const SizedBox(height: 28),
          ],
        ),
      );
}

class BlindTestScreen extends StatefulWidget {
  final BlindTestSubType type;
  final Playlist playlist;
  const BlindTestScreen(this.type, this.playlist, {super.key});

  @override
  State<BlindTestScreen> createState() => _BlindTestScreenState();
}

class _BlindTestScreenState extends State<BlindTestScreen>
    with WidgetsBindingObserver {
  final AudioPlayerHandler _player = GetIt.I<AudioPlayerHandler>();
  late final BlindTestGame _game = BlindTestGame.of(widget.playlist, widget.type);
  int _index = 0;
  bool _isReady = false;
  String? _error;

  /// The extract of the current question is playing
  bool _isPlaying = false;

  /// Answer given, and the right one. Null while guessing.
  String? _given;
  String? _good;
  Timer? _clock;
  int _seconds = blindExtract.inSeconds;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (!_isOver) _player.clearQueue();
    super.dispose();
  }

  bool _isOver = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isPlaying) return;
    if (state == AppLifecycleState.paused) {
      _player.pause();
    } else if (state == AppLifecycleState.resumed) {
      _player.play();
    }
  }

  BlindQuestion get _question => _game.questions[_index];

  Duration get _left {
    if (!_isPlaying) return blindExtract;
    final Duration left =
        blindExtract - _player.playbackState.value.position;
    return left.isNegative ? Duration.zero : left;
  }

  Future<void> _start() async {
    try {
      await _game.load();
      if (!mounted) return;
      setState(() => _isReady = true);
      await _ask(0);
    } on NotEnoughTracks {
      _fail(network.isOffline
          ? 'Not enough downloaded tracks in this playlist to play.'.i18n
          : 'Not enough tracks in this playlist to play.'.i18n);
    } catch (e) {
      Logger.root.warning('Blind test not started: $e');
      _fail('Please check your connection and try again later...'.i18n);
    }
  }

  void _fail(String message) {
    _clock?.cancel();
    if (mounted) setState(() => _error = message);
  }

  Future<void> _ask(int index) async {
    _isPlaying = false;
    setState(() {
      _index = index;
      _given = _good = null;
      _seconds = blindExtract.inSeconds;
    });
    try {
      await _game.play(_player, _question);
    } catch (e) {
      // One extract missing does not end the game
      Logger.root.warning('Extract skipped: $e');
      if (mounted) await _next();
      return;
    }
    if (!mounted) return;
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  void _tick() {
    final Duration position = _player.playbackState.value.position;
    if (!_isPlaying) {
      // Until the new extract starts, the position is that of the previous one
      if (_player.playbackState.value.playing &&
          position > Duration.zero &&
          position < const Duration(seconds: 4)) {
        _isPlaying = true;
      }
      return;
    }
    final int seconds = (_left.inMilliseconds / 1000).ceil();
    if (seconds != _seconds) setState(() => _seconds = seconds);
    if (seconds == 0) _answer('');
  }

  Future<void> _answer(String id) async {
    if (_given != null || !_isPlaying) return;
    final Duration left = _left;
    _clock?.cancel();
    setState(() => _given = id);
    HapticFeedback.selectionClick();
    try {
      final String good = await _game.answer(_question, id, left);
      if (!mounted) return;
      setState(() => _good = good);
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      if (mounted) await _next();
    } catch (e) {
      Logger.root.warning('Answer refused: $e');
      _fail('Please check your connection and try again later...'.i18n);
    }
  }

  Future<void> _next() async {
    if (_index + 1 < _game.questions.length) return _ask(_index + 1);
    _isOver = true;
    _clock?.cancel();
    await _player.clearQueue();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (context) => BlindTestResults(_game)));
  }

  @override
  Widget build(BuildContext context) {
    final int total = _game.questions.length;
    return _GamePage(
      title: widget.playlist.title ?? '',
      // Empties as the extract plays
      level: () => _error != null
          ? 0.1
          : 0.94 * _left.inMilliseconds / blindExtract.inMilliseconds,
      trailing: total == 0 ? null : Text('${_index + 1}/$total'),
      child: _error != null
          ? StatusView(icon: LineIcons.warning, title: _error!)
          : !_isReady
              ? const Center(child: CircularProgressIndicator())
              : _buildQuestion(context),
    );
  }

  Widget _buildQuestion(BuildContext context) => Column(
        children: [
          const Spacer(),
          Text(
            '$_seconds',
            style: displayStyle(64),
            semanticsLabel: '$_seconds s',
          ),
          Text(
            '${_game.points} pt',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin),
            child: widget.type == BlindTestSubType.TRACKS
                ? Column(
                    children: [
                      for (final Track choice in _question.choices)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _titleChoice(choice),
                        ),
                    ],
                  )
                : Column(
                    children: [
                      for (int i = 0; i < _question.choices.length; i += 2)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              Expanded(
                                  child: _artistChoice(_question.choices[i])),
                              const SizedBox(width: 10),
                              Expanded(
                                child: i + 1 < _question.choices.length
                                    ? _artistChoice(_question.choices[i + 1])
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 22),
        ],
      );

  Widget _choice(Track choice, Widget Function(Color text) content) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool isGood = _good != null && choice.id == _good;
    final bool isBad = _good != null && !isGood && choice.id == _given;
    final Color color = isGood
        ? const Color(0xFF5ED27E)
        : isBad
            ? const Color(0xFFFF8A8A)
            : palette.surface;
    final Color text = isGood || isBad ? AlchemyColors.night : palette.text;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: _given == null || isGood || choice.id == _given ? 1 : 0.55,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => _answer(choice.id ?? ''),
            child: content(text),
          ),
        ),
      ),
    );
  }

  Widget _titleChoice(Track choice) => _choice(
        choice,
        (text) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 62),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: Text(
                choice.title ?? '',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: text,
                ),
              ),
            ),
          ),
        ),
      );

  Widget _artistChoice(Track choice) {
    final Artist? artist = choice.artists?.firstOrNull;
    return _choice(
      choice,
      (text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        child: Column(
          children: [
            Cover(artist?.image, size: 88, isRound: true),
            const SizedBox(height: 10),
            Text(
              artist?.name ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BlindTestResults extends StatefulWidget {
  final BlindTestGame game;
  const BlindTestResults(this.game, {super.key});

  @override
  State<BlindTestResults> createState() => _BlindTestResultsState();
}

class _BlindTestResultsState extends State<BlindTestResults> {
  BlindTestRanking? _ranking;
  late List<Track> _tracks = [
    for (final BlindQuestion question in widget.game.questions)
      if (question.track != null) question.track!,
  ];

  BlindTestGame get _game => widget.game;

  @override
  void initState() {
    super.initState();
    _finish();
    _completeTracks();
  }

  Future<void> _finish() async {
    try {
      final BlindTestRanking ranking = await _game.finish();
      if (mounted) setState(() => _ranking = ranking);
    } catch (e) {
      Logger.root.warning('Score not saved: $e');
    }
  }

  /// The official game only gives names, which is not enough to play them.
  Future<void> _completeTracks() async {
    if (_game is LocalGame || !await isConnected()) return;
    try {
      final List<Track> tracks = await deezerAPI.completeTracks(_tracks);
      if (mounted && tracks.isNotEmpty) setState(() => _tracks = tracks);
    } catch (e) {
      Logger.root.info('Played tracks not completed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final BlindTestRanking? ranking = _ranking;
    final int most = _game.questions.length * maxBlindPoints;
    return _GamePage(
      title: _game.playlist.title ?? '',
      level: () => most == 0 ? 0 : 0.1 + 0.8 * _game.points / most,
      trailing: IconButton(
        icon: Icon(LineIcons.replay, semanticLabel: 'Play again'.i18n),
        onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
                builder: (context) =>
                    BlindTestScreen(_game.type, _game.playlist))),
      ),
      child: ListView(
        children: [
          const SizedBox(height: 18),
          Text(
            '${_game.points}',
            textAlign: TextAlign.center,
            style: displayStyle(56),
          ),
          Text(
            [
              'points'.i18n,
              if (ranking != null && ranking.best > 0)
                '${'Best score'.i18n} : ${ranking.best}',
            ].join('   '),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (ranking?.top.isNotEmpty ?? false)
            Group(
              title: 'Leaderboard'.i18n,
              note: ranking!.rank == null
                  ? null
                  : 'You are number %s out of %s.'
                      .i18n
                      .replaceFirst('%s', '${ranking.rank}')
                      .replaceFirst('%s', '${ranking.players ?? '?'}'),
              children: [
                for (final (int i, (String name, int score))
                    in ranking.top.indexed)
                  GroupRow(
                    leading: SizedBox(
                      width: 28,
                      child: Text(
                        '${i + 1}',
                        style: displayStyle(
                          16,
                          color: i == 0 ? AlchemyColors.gold : palette.text,
                        ),
                      ),
                    ),
                    title: name,
                    value: '$score',
                  ),
              ],
            ),
          SectionTitle('Played tracks'.i18n),
          for (final (int i, Track track) in _tracks.indexed)
            TrackTile(
              track,
              onTap: () => GetIt.I<AudioPlayerHandler>().playFromTrackList(
                _tracks,
                track.id ?? '',
                QueueSource(
                  id: _game.playlist.id,
                  text: 'Blind test'.i18n,
                  source: 'track',
                ),
              ),
              key: ValueKey('${track.id}_$i'),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
