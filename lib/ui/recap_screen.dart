import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/intl.dart';

import '../api/definitions.dart';
import '../api/listening.dart';
import '../api/made_lists.dart';
import '../exports/foreign_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'details_screens.dart';
import 'elements.dart';
import 'theme.dart';
import 'tiles.dart';

/// A year of music, with what other services know of it. Made here, for nobody
/// else.
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  late final List<int> _years = listening.years;
  late int _year = _years.firstOrNull ?? DateTime.now().year;

  @override
  Widget build(BuildContext context) {
    final List<Heard> months = listening.monthsOf(_year);
    final Heard total = months.fold(Heard(), (sum, m) => sum..add(m));
    final List<(String, Heard)> artists = listening.topArtists(
      year: _year,
      count: 8,
    );
    final List<Track> tracks = [
      for (final PlayedTrack t in listening.top(year: _year, count: 100))
        t.toTrack(),
    ];
    return AlchemyPage(
      title: 'My year in music'.i18n,
      children: [
        if (_years.length > 1)
          ChipRow<int>(
            selected: _year,
            onSelected: (year) => setState(() => _year = year),
            labels: {for (final int year in _years) year: '$year'},
          ),
        if (_years.isEmpty)
          StatusView(
            icon: LineIcons.arrow_time,
            title: 'Too early to tell'.i18n,
            message:
                'Listen for a while, or bring your history from another service.'
                    .i18n,
          )
        else ...[
          _Total(total, tracks: listening.tracks, year: _year),
          SectionTitle('Month by month'.i18n),
          _Months(months),
          SectionTitle('Artists'.i18n),
          for (final (int i, (String name, Heard heard)) in artists.indexed)
            _ArtistRow(
              i + 1,
              name,
              heard,
              share: heard.plays / max(1, artists.first.$2.plays),
            ),
          SectionTitle(
            'Tracks'.i18n,
            onTap: () => push(
              context,
              PlaylistDetails(
                Playlist(
                  id: MadeLists.topOf(_year),
                  title: MadeLists.titleOf(MadeLists.topOf(_year)),
                ),
              ),
            ),
          ),
          for (final Track track in tracks.take(5))
            TrackTile(
              track,
              key: ValueKey('$_year ${track.id}'),
              onTap: () => GetIt.I<AudioPlayerHandler>().playFromTrackList(
                tracks,
                track.id ?? '',
                QueueSource(
                  id: MadeLists.topOf(_year),
                  text: MadeLists.titleOf(MadeLists.topOf(_year)),
                  source: 'made',
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Total extends StatelessWidget {
  final Heard total;
  final Iterable<PlayedTrack> tracks;
  final int year;
  const _Total(this.total, {required this.tracks, required this.year});

  @override
  Widget build(BuildContext context) {
    final NumberFormat format = NumberFormat.decimalPattern();
    final Color liquid = Theme.of(context).primaryColor;
    final Color onLiquid = Theme.of(context).colorScheme.onPrimary;
    final List<PlayedTrack> played = tracks
        .where((t) => t.total(year).plays > 0)
        .toList();
    final int artists = {for (final t in played) artistKey(t.artist)}.length;
    // Some services do not tell for how long
    final int hours = total.seconds ~/ 3600;
    final bool hasHours = hours > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
        decoration: BoxDecoration(
          color: liquid,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              format.format(hasHours ? hours : total.plays),
              style: displayStyle(44, color: onLiquid),
            ),
            Text(
              hasHours ? 'hours of music'.i18n : 'plays'.i18n,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: onLiquid,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '%a tracks by %b artists'.i18n
                  .replaceFirst('%a', format.format(played.length))
                  .replaceFirst('%b', format.format(artists)),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: onLiquid,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Twelve bars. The best month says how much, the others compare to it.
class _Months extends StatelessWidget {
  final List<Heard> months;
  const _Months(this.months);

  static const double _height = 110;

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool hasTime = months.any((m) => m.seconds > 0);
    double valueOf(Heard m) => (hasTime ? m.seconds : m.plays).toDouble();
    final double most = max(1, months.map(valueOf).reduce(max));
    final int best = months.indexWhere((m) => valueOf(m) == most);
    String label(Heard m) {
      if (!hasTime) return '${m.plays}';
      final int hours = (m.seconds / 3600).round();
      return hours > 0 ? '$hours h' : '${m.seconds ~/ 60} min';
    }

    final DateFormat names = DateFormat.MMMM(
      Localizations.localeOf(context).languageCode,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (int i, Heard month) in months.indexed)
            Expanded(
              child: Semantics(
                label:
                    '${names.format(DateTime(2026, i + 1))}: ${label(month)}',
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (i == best)
                      // Wider than its bar
                      SizedBox(
                        height: 20,
                        child: OverflowBox(
                          maxWidth: 70,
                          child: Text(
                            label(month),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    Container(
                      height: max(3, _height * valueOf(month) / most),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: valueOf(month) == 0
                            ? palette.raised
                            : Theme.of(context).primaryColor,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(5),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      names.format(DateTime(2026, i + 1))[0].toUpperCase(),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ArtistRow extends StatelessWidget {
  final int rank;
  final String name;
  final Heard heard;

  /// Of what the first one has
  final double share;
  const _ArtistRow(this.rank, this.name, this.heard, {required this.share});

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 7, pageMargin, 7),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              '$rank',
              style: TextStyle(
                fontSize: 15,
                color: palette.secondaryText,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: share.clamp(0.02, 1),
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: Theme.of(context).primaryColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Text(
            '${heard.plays} ${(heard.plays == 1 ? 'play' : 'plays').i18n}',
            style: TextStyle(fontSize: 14, color: palette.secondaryText),
          ),
        ],
      ),
    );
  }
}
