import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../api/definitions.dart';
import '../api/download.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/cover_colors.dart';
import 'cached_image.dart';
import 'components.dart';
import 'elements.dart';
import 'menu.dart';
import 'theme.dart';

/// Loads a page that comes in several versions: known, then fresh.
///
/// Loads it again by itself when the network returns, if what is on screen dates
/// from before.
mixin PageLoader<P extends Object, W extends StatefulWidget> on State<W> {
  P? page;
  bool isLoading = true;
  bool hasFailed = false;
  bool _isFresh = false;
  StreamSubscription<P>? _subscription;

  Stream<P> open();

  /// Called with each version
  void onPage(P page) {}

  /// What the button of this page would play. It is made ready while the page is
  /// looked at, to start at once.
  Future<MediaItem?> findFirst() async => null;
  Timer? _ahead;

  void _prepareFirst() {
    _ahead?.cancel();
    // Not for a page that is only passed through
    _ahead = Timer(const Duration(milliseconds: 700), () async {
      final MediaItem? first = await findFirst();
      if (first != null && mounted) {
        await GetIt.I<AudioPlayerHandler>().getReady(first);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    load();
    network.addListener(_onNetwork);
  }

  @override
  void dispose() {
    network.removeListener(_onNetwork);
    _ahead?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  void _onNetwork() {
    if (network.isOnline && !_isFresh && !isLoading) load();
  }

  Future<void> load() {
    final Completer<void> done = Completer<void>();
    _subscription?.cancel();
    if (!isLoading) setState(() => isLoading = true);
    void finish({bool failed = false}) {
      if (!done.isCompleted) done.complete();
      if (!mounted) return;
      setState(() {
        isLoading = false;
        hasFailed = failed && page == null;
        _isFresh = !failed && network.isOnline;
      });
    }

    _subscription = open().listen(
      (P value) {
        if (!mounted) return;
        setState(() {
          page = value;
          hasFailed = false;
        });
        onPage(value);
        _prepareFirst();
      },
      onError: (Object e) {
        if (e is! PageUnavailable) Logger.root.warning('Page not loaded', e);
        finish(failed: true);
      },
      onDone: finish,
      cancelOnError: true,
    );
    return done.future;
  }
}

/// Colors of the panel at the top of a page.
@immutable
class PanelColors {
  final Color panel;
  final Color text;
  final Color soft;
  final Color button;
  final Color onButton;
  const PanelColors({
    required this.panel,
    required this.text,
    required this.soft,
    required this.button,
    required this.onButton,
  });

  factory PanelColors.of(CoverColors c) => PanelColors(
        panel: Color(c.panel),
        text: Colors.white,
        soft: Color(c.soft),
        button: Color(c.light),
        onButton: Color(c.onLight),
      );

  /// What you love is always gold
  static const PanelColors loved = PanelColors(
    panel: AlchemyColors.gold,
    text: AlchemyColors.onGold,
    soft: Color(0xFF5C3F0A),
    button: AlchemyColors.onGold,
    onButton: AlchemyColors.gold,
  );

  bool get isLight => panel.computeLuminance() > 0.35;
}

/// Page of an album, an artist, a playlist or a podcast.
///
/// A panel in the colors of the cover, then the list. In landscape, the panel
/// stays on the left and only the list scrolls.
class DetailPage extends StatefulWidget {
  final ImageDetails? image;

  /// Takes the place of the image, at the size it is given
  final Widget Function(double size)? cover;
  final bool isRound;

  /// The favorites: gold, with a heart as a cover
  final bool isLoved;
  final String title;
  final String? subtitle;
  final VoidCallback? onSubtitleTap;

  /// Small facts under the title: number of tracks, duration...
  final List<String> facts;
  final String? description;

  /// Buttons after the main one
  final List<Widget> actions;

  final VoidCallback? onShuffle;
  final VoidCallback? onPlay;

  /// Of the main button, "Listen" by default
  final String? playLabel;
  final VoidCallback onMore;
  final Future<void> Function() onRefresh;

  /// Called near the end of the page
  final VoidCallback? onEnd;
  final List<Widget> slivers;

  const DetailPage({
    required this.image,
    required this.title,
    required this.onMore,
    required this.onRefresh,
    required this.slivers,
    this.cover,
    this.isRound = false,
    this.isLoved = false,
    this.subtitle,
    this.onSubtitleTap,
    this.facts = const [],
    this.description,
    this.actions = const [],
    this.onShuffle,
    this.onPlay,
    this.playLabel,
    this.onEnd,
    super.key,
  });

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  static const double _coverSize = 148;
  static const double _barHeight = 56;
  static const Duration _fade = Duration(milliseconds: 360);

  final ScrollController _scroll = ScrollController();
  final GlobalKey _panel = GlobalKey();

  /// From 0, the panel is there, to 1, only its bar is left
  final ValueNotifier<double> _folded = ValueNotifier<double>(0);
  CoverColors? _cover;
  String? _coverUrl;
  bool _isDescriptionOpen = false;

  PanelColors get _colors => widget.isLoved
      ? PanelColors.loved
      : PanelColors.of(_cover ?? CoverColors.plain);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onMove);
    _readColors();
  }

  @override
  void didUpdateWidget(DetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _readColors();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _folded.dispose();
    super.dispose();
  }

  void _onMove() {
    final double height =
        (_panel.currentContext?.findRenderObject() as RenderBox?)?.size.height ??
            260;
    // Done when the end of the panel gets under the bar
    final double bar = MediaQuery.paddingOf(context).top + _barHeight;
    _folded.value =
        ((_scroll.offset - height + bar + 60) / 56).clamp(0.0, 1.0);
  }

  Future<void> _readColors() async {
    final String? url = widget.image?.thumb;
    if (widget.isLoved || url == null || url == _coverUrl) return;
    _coverUrl = url;
    // Seen before: right from the first frame
    final CoverColors? known = imagesDatabase.knownColors(url);
    if (known != null) {
      _cover = known;
      return;
    }
    try {
      final CoverColors colors = await imagesDatabase.colorsOf(url);
      if (mounted) setState(() => _cover = colors);
    } catch (_) {
      // No cover: the colors of the app
    }
  }

  bool _onScroll(ScrollNotification scroll) {
    if (scroll.metrics.axis == Axis.vertical &&
        scroll.metrics.extentAfter < 600) {
      widget.onEnd?.call();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final PanelColors colors = _colors;
    final Brightness icons =
        colors.isLight ? Brightness.dark : Brightness.light;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: icons,
      ),
      child: Scaffold(
        body: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: MediaQuery.orientationOf(context) == Orientation.landscape
              ? _landscape(colors)
              : _portrait(colors),
        ),
      ),
    );
  }

  /// Everything on the panel is written in its colors.
  Widget _onPanel(PanelColors colors, Widget child) => Theme(
        data: Theme.of(context).copyWith(
          iconTheme: IconThemeData(color: colors.text),
        ),
        child: IconTheme(
          data: IconThemeData(color: colors.text, size: 24),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: colors.text),
            child: child,
          ),
        ),
      );

  Widget _backButton() => IconButton(
        icon: Icon(
          LineIcons.chevron_start,
          semanticLabel: MaterialLocalizations.of(context).backButtonTooltip,
        ),
        onPressed: () => Navigator.of(context).maybePop(),
      );

  Widget _moreButton() => IconButton(
        icon: Icon(LineIcons.more_horizontal, semanticLabel: 'Options'.i18n),
        onPressed: widget.onMore,
      );

  Widget _coverImage(double size) {
    if (widget.isLoved) return LovedCover(size: size);
    if (widget.cover case final Widget Function(double) cover) {
      return cover(size);
    }
    return GestureDetector(
      // The covers of a playlist are those of its tracks: nothing more to see
      onTap: widget.image?.full == null || widget.image?.parts != null
          ? null
          : () => showImageViewer(context, widget.image!.full!),
      child: Cover(widget.image, size: size, isRound: widget.isRound),
    );
  }

  Widget _portrait(PanelColors colors) {
    final double top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Refreshable(
          widget.onRefresh,
          top: top + _barHeight,
          child: CustomScrollView(
            controller: _scroll,
            // Short pages can be pulled too
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: AnimatedContainer(
                  key: _panel,
                  duration: _fade,
                  padding: EdgeInsets.only(top: top + _barHeight + 6),
                  decoration: BoxDecoration(
                    color: colors.panel,
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(40),
                    ),
                  ),
                  child: _onPanel(colors, _header(colors, _coverSize)),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ...widget.slivers,
              const SliverToBoxAdapter(child: MiniBarSpace()),
            ],
          ),
        ),
        // The buttons stay there; the title joins them once it is hidden
        ValueListenableBuilder<double>(
          valueListenable: _folded,
          child: _onPanel(
            colors,
            Row(
              children: [
                const SizedBox(width: 6),
                _backButton(),
                Expanded(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _folded,
                    builder: (context, folded, title) => Opacity(
                      opacity: ((folded - 0.4) / 0.6).clamp(0.0, 1.0),
                      child: title,
                    ),
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: displayStyle(16),
                    ),
                  ),
                ),
                _moreButton(),
                const SizedBox(width: 6),
              ],
            ),
          ),
          // Same color as the panel, at any moment: only what goes under it shows
          // that there is a bar
          builder: (context, folded, child) => TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: colors.panel),
            duration: _fade,
            child: child,
            builder: (context, color, child) => Container(
              height: top + _barHeight,
              padding: EdgeInsets.only(top: top),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(24 * folded),
                ),
              ),
              child: child,
            ),
          ),
        ),
      ],
    );
  }

  Widget _landscape(PanelColors colors) => Row(
        children: [
          AnimatedContainer(
            duration: _fade,
            width: MediaQuery.sizeOf(context).width * 0.42,
            decoration: BoxDecoration(
              color: colors.panel,
              borderRadius: const BorderRadiusDirectional.horizontal(
                end: Radius.circular(40),
              ),
            ),
            child: _onPanel(
              colors,
              SafeArea(
                right: false,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [_backButton(), _moreButton()],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _header(colors, 112),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              left: false,
              child: Refreshable(
                widget.onRefresh,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    const SliverToBoxAdapter(child: SizedBox(height: 10)),
                    ...widget.slivers,
                    const SliverToBoxAdapter(child: MiniBarSpace()),
                  ],
                ),
              ),
            ),
          ),
        ],
      );

  Widget _header(PanelColors colors, double coverSize) {
    final String? description = widget.description?.trim();
    final TextStyle soft =
        TextStyle(fontSize: 14, height: 1.4, color: colors.soft);
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _coverImage(coverSize),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedText(widget.title, maxLines: 3),
                    const SizedBox(height: 8),
                    if (widget.facts.isNotEmpty)
                      Text(widget.facts.join(', '), style: soft),
                    if (widget.subtitle?.isNotEmpty ?? false)
                      InkWell(
                        onTap: widget.onSubtitleTap,
                        child: Text(
                          widget.subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: widget.onSubtitleTap == null
                              ? soft
                              : soft.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.text,
                                ),
                        ),
                      ),
                    const SizedBox(height: 2),
                  ],
                ),
              ),
            ],
          ),
          if (description != null && description.isNotEmpty)
            GestureDetector(
              onTap: () =>
                  setState(() => _isDescriptionOpen = !_isDescriptionOpen),
              child: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  alignment: Alignment.topCenter,
                  child: Text(
                    description,
                    maxLines: _isDescriptionOpen ? null : 2,
                    overflow:
                        _isDescriptionOpen ? null : TextOverflow.ellipsis,
                    style: soft,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 54,
                  child: FilledButton.icon(
                    onPressed: widget.onPlay,
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.button,
                      foregroundColor: colors.onButton,
                      disabledBackgroundColor:
                          colors.button.withValues(alpha: 0.4),
                      disabledForegroundColor:
                          colors.onButton.withValues(alpha: 0.6),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(19),
                      ),
                    ),
                    icon: const Icon(LineIcons.play, size: 19),
                    label: Text(
                      widget.playLabel ?? 'Listen'.i18nOr('Play'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: colors.onButton,
                          ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              for (final Widget action in [
                if (widget.onShuffle != null)
                  IconButton(
                    icon: Icon(LineIcons.shuffle, semanticLabel: 'Shuffle'.i18n),
                    onPressed: widget.onShuffle,
                  ),
                ...widget.actions,
              ])
                SizedBox(width: 45, child: Center(child: action)),
            ],
          ),
        ],
      ),
    );
  }
}

/// The heart on gold, wherever the favorites need a cover.
class LovedCover extends StatelessWidget {
  final double size;
  final double? radius;
  const LovedCover({required this.size, this.radius, super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFFFDB8C),
          borderRadius: BorderRadius.circular(radius ?? Cover.radiusFor(size)),
        ),
        child: Icon(
          LineIcons.heart_fill,
          size: size * 0.52,
          color: AlchemyColors.onGold,
        ),
      );
}

/// Heart of an album, an artist, a playlist or a podcast.
class LoveButton extends StatelessWidget {
  final bool Function() isLoved;
  final Future<void> Function(bool value) onChanged;
  const LoveButton({required this.isLoved, required this.onChanged, super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: musicLibrary,
        builder: (context, _) {
          final bool value = isLoved();
          return IconButton(
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (child, animation) =>
                  ScaleTransition(scale: animation, child: child),
              child: Icon(
                value ? LineIcons.heart_fill : LineIcons.heart,
                key: ValueKey(value),
                color: value ? AlchemyColors.gold : null,
                semanticLabel: value ? 'Unlove'.i18n : 'Love'.i18n,
              ),
            ),
            onPressed: () => onChanged(!value),
          );
        },
      );
}

/// Puts a list of tracks on the device, shows how far it is, or removes it.
class DownloadButton extends StatelessWidget {
  final bool Function() isRequested;
  final List<Track>? tracks;
  final int? total;
  final Future<void> Function() onAdd;
  final Future<void> Function() onRemove;

  /// What is removed, for the question asked before
  final String name;

  const DownloadButton({
    required this.isRequested,
    required this.tracks,
    required this.onAdd,
    required this.onRemove,
    required this.name,
    this.total,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([
          offlineLibrary,
          downloadManager.progress,
          downloadManager.preparing,
          network,
        ]),
        builder: (context, _) {
          if (!isRequested()) {
            return IconButton(
              icon: Icon(LineIcons.download, semanticLabel: 'Download'.i18n),
              onPressed: network.isOffline
                  ? null
                  : () {
                      MenuSheet().showDownloadStartedToast();
                      onAdd().catchError((Object e) => toast(
                          'Please check your connection and try again later...'
                              .i18n));
                    },
            );
          }
          final int count = total ?? tracks?.length ?? 0;
          final int here = offlineLibrary.countAvailable(tracks);
          final bool isDone = count == 0 || here >= count;
          return IconButton(
            onPressed: () async {
              final bool isSure = await confirm(
                context,
                title: isDone
                    ? 'Remove from the device'.i18n
                    : 'Stop this download'.i18n,
                message: (isDone
                        ? '"%s" will no longer be available offline. It stays in your library.'
                            .i18n
                        : 'The tracks of "%s" that are already on the device are removed too. It stays in your library.'
                            .i18n)
                    .replaceFirst('%s', name),
                action: isDone ? 'Remove'.i18n : 'Stop'.i18n,
              );
              if (isSure) await onRemove();
            },
            icon: isDone
                ? Icon(
                    LineIcons.download_fill,
                    semanticLabel: 'Downloaded'.i18n,
                  )
                : Semantics(
                    label: '$here / $count',
                    child: SizedBox.square(
                      dimension: 24,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CircularProgressIndicator(
                            value: here / count,
                            strokeWidth: 2.5,
                            color: IconTheme.of(context).color,
                            backgroundColor: IconTheme.of(context)
                                .color
                                ?.withValues(alpha: 0.25),
                          ),
                          const Icon(LineIcons.arrow_bottom, size: 11),
                        ],
                      ),
                    ),
                  ),
          );
        },
      );
}

/// "1 h 24" or "42 min"
String formatLength(Duration? duration) {
  if (duration == null || duration == Duration.zero) return '';
  final int minutes = (duration.inSeconds / 60).round();
  return minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} h ${'${minutes % 60}'.padLeft(2, '0')}';
}
