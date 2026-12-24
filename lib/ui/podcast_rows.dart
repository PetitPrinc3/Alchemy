import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../api/definitions.dart';
import '../api/episode_progress.dart';
import '../api/music_library.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import 'components.dart';
import 'detail_page.dart';
import 'elements.dart';
import 'library.dart';
import 'menu.dart';
import 'theme.dart';
import 'tiles.dart';

/// Plays an episode from where it was left, then those that go with it.
Future<void> playEpisode(ShowEpisode episode, Show show) async {
  final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
  if (player.mediaItem.value?.id == episode.id) return player.play();
  final List<ShowEpisode> known = await musicLibrary.knownEpisodes(
    show.id ?? '',
    episode.id ?? '',
  );
  final int index = known.indexWhere((e) => e.id == episode.id);
  await player.playShowEpisode(
    show,
    index < 0 ? [episode] : known,
    index: max(0, index),
  );
}

void _openMenu(BuildContext context, ShowEpisode episode, Show show) {
  final bool isStarted = episodeProgress.of(episode.id) != null;
  MenuSheet().defaultShowEpisodeMenu(
    show,
    episode,
    context: context,
    options: [
      if (isStarted)
        GroupRow(
          icon: LineIcons.replay,
          title: 'Start from the beginning'.i18n,
          trailing: const SizedBox.shrink(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            final AudioPlayerHandler player = GetIt.I<AudioPlayerHandler>();
            if (player.mediaItem.value?.id == episode.id) {
              player
                ..seek(Duration.zero)
                ..play();
            } else {
              episodeProgress.restart(episode.id!);
              playEpisode(episode, show);
            }
          },
        ),
      // The one in the player would be left unfinished again a second later
      if (GetIt.I<AudioPlayerHandler>().mediaItem.value?.id != episode.id)
        GroupRow(
          icon: LineIcons.check,
          title: 'Mark as listened to'.i18n,
          trailing: const SizedBox.shrink(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            episodeProgress.finish(episode.id!, episode.duration);
          },
        ),
    ],
  );
}

/// Episodes left unfinished. Nothing for who does not listen to podcasts.
class ResumeRow extends StatelessWidget {
  const ResumeRow({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([episodeProgress, network, musicLibrary]),
    builder: (context, _) {
      final List<(ShowEpisode, Show)> episodes = [
        for (final (ShowEpisode episode, Show show) in episodeProgress.started())
          // Without a network, only those on the device
          if (musicLibrary.isPlayable(episode.id)) (episode, show),
      ];
      if (episodes.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle('Resume'.i18nOr('Podcasts')),
          SizedBox(
            height: _ResumeCard.heightOf(context),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: pageMargin),
              itemCount: episodes.length,
              separatorBuilder: (context, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) => _ResumeCard(
                episodes[i].$1,
                episodes[i].$2,
                key: ValueKey(episodes[i].$1.id),
                // Alone, it takes the whole width
                width: episodes.length == 1
                    ? MediaQuery.sizeOf(context).width - 2 * pageMargin
                    : 288,
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _ResumeCard extends StatefulWidget {
  final ShowEpisode episode;
  final Show show;
  final double width;
  const _ResumeCard(
    this.episode,
    this.show, {
    required this.width,
    super.key,
  });

  static double heightOf(BuildContext context) =>
      max(84, 28 + MediaQuery.textScalerOf(context).scale(58));

  @override
  State<_ResumeCard> createState() => _ResumeCardState();
}

class _ResumeCardState extends State<_ResumeCard> with LiveTrack {
  @override
  String? get liveId => widget.episode.id;

  String get _left {
    final Listened? listened = episodeProgress.of(widget.episode.id);
    if (listened == null || listened.left <= Duration.zero) return '';
    final Duration left = Duration(
      minutes: (listened.left.inSeconds / 60).ceil(),
    );
    return '%s left'.i18n.replaceFirst('%s', formatLength(left));
  }

  void _toggle() => playing == PlayingState.PLAYING
      ? GetIt.I<AudioPlayerHandler>().pause()
      : playEpisode(widget.episode, widget.show);

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final Color liquid = Theme.of(context).primaryColor;
    final double? fraction = episodeProgress.of(widget.episode.id)?.fraction;
    return SizedBox(
      width: widget.width,
      child: Material(
        color: palette.tile,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _toggle,
          onLongPress: () => _openMenu(context, widget.episode, widget.show),
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Cover(widget.episode.image ?? widget.show.image, size: 56),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.episode.title ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            [_left, widget.show.name ?? '']
                                .where((s) => s.isNotEmpty)
                                .join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.2,
                              color: palette.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(
                      playing == PlayingState.PLAYING
                          ? LineIcons.pause
                          : LineIcons.play,
                      size: 22,
                      color: liquid,
                      semanticLabel: playing == PlayingState.PLAYING
                          ? 'Pause'.i18n
                          : 'Play'.i18n,
                    ),
                    const SizedBox(width: 16),
                  ],
                ),
              ),
              LinearProgressIndicator(
                value: fraction ?? 0,
                minHeight: 3,
                color: liquid,
                backgroundColor: palette.raised,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The last episodes of the podcasts in the library, not opened yet.
class NewEpisodesRow extends StatelessWidget {
  const NewEpisodesRow({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([podcastNews, episodeProgress, userLibrary]),
    builder: (context, _) {
      final List<(ShowEpisode, Show)> episodes = podcastNews.latest();
      if (episodes.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle(
            'New episodes'.i18nOr('Podcasts'),
            onTap: () => push(context, const LibraryShows()),
          ),
          CardList(
            count: episodes.length,
            size: 160,
            titleLines: 2,
            builder: (context, i) {
              final (ShowEpisode episode, Show show) = episodes[i];
              return MediaCard(
                key: ValueKey(episode.id),
                image: episode.image ?? show.image,
                size: 160,
                title: episode.title ?? '',
                titleLines: 2,
                subtitle: [
                  episode.publishedDate,
                  show.name,
                ].where((s) => s?.isNotEmpty ?? false).join(', '),
                onTap: () => playEpisode(episode, show),
                onHold: () => _openMenu(context, episode, show),
              );
            },
          ),
        ],
      );
    },
  );
}
