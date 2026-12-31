import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:share_plus/share_plus.dart';

import '../api/definitions.dart';
import '../api/download.dart';
import '../api/episode_progress.dart';
import '../api/music_library.dart';
import '../api/music_links.dart';
import '../api/offline_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/navigator_keys.dart';
import 'components.dart';
import 'detail_page.dart';
import 'details_screens.dart';
import 'menu.dart';
import 'theme.dart';
import 'tiles.dart';

/// What an episode is about: its first lines, then all of it when it is tapped.
class EpisodeNotes extends StatefulWidget {
  const EpisodeNotes(
    this.episode,
    this.show, {
    this.isOpen = false,
    super.key,
  });

  final ShowEpisode episode;
  final Show show;

  /// Nothing else is there to be seen
  final bool isOpen;

  @override
  State<EpisodeNotes> createState() => _EpisodeNotesState();
}

class _EpisodeNotesState extends State<EpisodeNotes> {
  static const int _lines = 4;

  late String _text = widget.episode.description?.trim() ?? '';
  late bool _isOpen = widget.isOpen;
  bool _isWhole = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final String text =
        await musicLibrary.episodeNotes(widget.episode, widget.show);
    if (!mounted) return;
    setState(() {
      _text = text;
      _isWhole = true;
    });
  }

  bool _isLong(double width, TextStyle style) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: _text, style: style),
      maxLines: _lines,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width);
    final bool isLong = painter.didExceedMaxLines;
    painter.dispose();
    return isLong;
  }

  @override
  Widget build(BuildContext context) {
    if (_text.isEmpty) {
      if (!widget.isOpen) return const SizedBox.shrink();
      return _isWhole
          ? _padded(Text(
              'Nothing was written about this episode.'.i18n,
              style: TextStyle(
                height: 1.45,
                color: AlchemyPalette.of(context).secondaryText,
              ),
            ))
          : const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            );
    }
    final TextStyle style =
        DefaultTextStyle.of(context).style.copyWith(height: 1.45);
    if (_isOpen) return _padded(Text(_text, style: style));
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isLong =
            _isLong(constraints.maxWidth - 2 * _margin, style);
        return InkWell(
          onTap: isLong ? () => setState(() => _isOpen = true) : null,
          child: _padded(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _text,
                maxLines: _lines,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
              if (isLong)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Read more'.i18n,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).primaryColor,
                    ),
                  ),
                ),
            ],
          )),
        );
      },
    );
  }

  static const double _margin = 20;

  Widget _padded(Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(_margin, 4, _margin, 14),
        child: child,
      );
}

/// What is left to listen to matters more than the length once it is started.
String lengthLeft(ShowEpisode episode) {
  final Listened? listened = episodeProgress.of(episode.id);
  if (listened == null) return formatLength(episode.duration);
  if (listened.isDone) return 'Listened to'.i18n;
  if (listened.left <= Duration.zero) return formatLength(episode.duration);
  final Duration left =
      Duration(minutes: (listened.left.inSeconds / 60).ceil());
  return '%s left'.i18n.replaceFirst('%s', formatLength(left));
}

/// All about an episode, and what can be done with it. The same from the page of
/// its podcast, the player and the queue.
Future<void> showEpisodeDetails(
  BuildContext context,
  ShowEpisode episode,
  Show show, {
  VoidCallback? onPlay,
  bool leadsToShow = true,
  VoidCallback? onNavigate,
}) {
  final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
  final bool isInPlayer = player.mediaItem.value?.id == episode.id;
  final bool isOnDevice = offlineLibrary.hasTrack(episode.id);
  return showAlchemySheet<void>(
    context,
    header: SheetHeader(
      image: episode.image ?? show.image,
      title: episode.title ?? '',
      subtitle: [
        lengthLeft(episode),
        episode.publishedDate ?? '',
        if (leadsToShow) show.name ?? '',
      ].where((part) => part.isNotEmpty).join(', '),
    ),
    children: (sheet) {
      void close() => Navigator.of(sheet).pop();
      return [
        EpisodeNotes(episode, show, isOpen: true),
        if (episodeProgress.startOf(episode.id) > Duration.zero &&
            musicLibrary.isPlayable(episode.id) &&
            (isInPlayer || onPlay != null))
          GroupRow(
            icon: LineIcons.replay,
            title: 'Start from the beginning'.i18n,
            onTap: () {
              close();
              if (isInPlayer) {
                player.seek(Duration.zero);
                player.play();
              } else {
                episodeProgress.restart(episode.id!);
                onPlay!();
              }
            },
          ),
        GroupRow(
          icon: isOnDevice ? LineIcons.trash : LineIcons.download,
          title: isOnDevice ? 'Remove from the device'.i18n : 'Download'.i18n,
          onTap: () {
            close();
            _toggleDownload(episode, show);
          },
        ),
        if (leadsToShow)
          GroupRow(
            icon: LineIcons.podcast,
            title: 'Go to the podcast'.i18n,
            onTap: () {
              close();
              onNavigate?.call();
              customNavigatorKey.currentState?.push(
                  MaterialPageRoute(builder: (context) => ShowScreen(show)));
            },
          ),
        GroupRow(
          icon: LineIcons.share,
          title: 'Share'.i18n,
          onTap: () => SharePlus.instance
              .share(ShareParams(text: linkTo(episode))),
        ),
      ];
    },
  );
}

Future<void> _toggleDownload(ShowEpisode episode, Show show) async {
  if (offlineLibrary.hasTrack(episode.id)) {
    await offlineLibrary.removeEpisodes([episode.id!]);
  } else {
    MenuSheet().showDownloadStartedToast();
    await downloadManager.addOfflineEpisode(episode, show: show);
  }
}
