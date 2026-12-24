import 'package:logging/logging.dart';

import '../translations.i18n.dart';
import 'catalog.dart';
import 'definitions.dart';
import 'list_making.dart';
import 'listening.dart';
import 'page_cache.dart';
import 'tastes.dart';
import 'user_library.dart';

final MadeLists madeLists = MadeLists();

/// Playlists that Alchemy makes for its user, from what it knows of them. The
/// rest of the world only sees a few tracks being asked for.
class MadeLists {
  static const String prefix = 'made_';
  static const String discoveries = '${prefix}discoveries';
  static const String forgotten = '${prefix}forgotten';
  static const String _top = '${prefix}top_';

  static bool owns(String? id) => id?.startsWith(prefix) ?? false;
  static String topOf(int year) => '$_top$year';

  /// The year of a list of the most played tracks, or null.
  static int? yearOf(String id) =>
      id.startsWith(_top) ? int.tryParse(id.substring(_top.length)) : null;

  static String titleOf(String id) => switch (id) {
    discoveries => 'Discoveries of the week'.i18n,
    forgotten => 'Forgotten tracks'.i18n,
    _ => 'My top of %s'.i18n.replaceFirst('%s', '${yearOf(id) ?? ''}'),
  };

  static String? aboutOf(String id) => switch (id) {
    discoveries =>
      'Close to what you like, and new to you. Changes on Mondays.'.i18n,
    forgotten => 'You played them a lot, and not for a while.'.i18n,
    _ => null,
  };

  /// Those that have something in them, without their tracks.
  List<Playlist> get available {
    final DateTime now = DateTime.now();
    final List<int> years = listening.years;
    return [
      if (!Tastes.now().isEmpty) _empty(discoveries),
      if (forgottenTracks(listening.tracks, now).length >= _fewest)
        _empty(forgotten),
      for (final int year in years.take(3))
        if (listening.top(year: year, count: _fewest).length == _fewest)
          _empty(topOf(year)),
    ];
  }

  static const int _fewest = 10;

  static Playlist _empty(String id) => Playlist(id: id, title: titleOf(id));

  Future<Playlist> open(String id) async {
    final int? year = yearOf(id);
    final List<Track> tracks = switch (id) {
      discoveries => await _discoveries(),
      forgotten => [
        for (final PlayedTrack t in forgottenTracks(
          listening.tracks,
          DateTime.now(),
        ))
          t.toTrack(),
      ],
      _ => [
        for (final PlayedTrack t in listening.top(year: year, count: 100))
          t.toTrack(),
      ],
    };
    return Playlist(
      id: id,
      title: titleOf(id),
      description: aboutOf(id),
      tracks: tracks,
      trackCount: tracks.length,
      image: tracks.map((t) => t.image).nonNulls.firstOrNull,
      duration: UserLibrary.lengthOf(tracks),
    );
  }

  // ---- Discoveries ----

  static const int _seeds = 10;

  Future<List<Track>> _discoveries() async {
    final String week = weekOf(DateTime.now());
    final Object? saved = await pageCache.read(discoveries);
    if (saved case {
      'week': final String of,
      'tracks': final List tracks,
    } when of == week && tracks.isNotEmpty) {
      return [
        for (final Object? t in tracks)
          if (t is Map<String, dynamic>) Track.fromJson(t),
      ];
    }
    final List<Track> seeds = await catalog.seeds(_seeds);
    final List<Track> around = [];
    Object? failure;
    // A few at a time: it is only done once a week
    for (int i = 0; i < seeds.length; i += 3) {
      final List<List<Track>> lists = await Future.wait([
        for (final Track seed in seeds.skip(i).take(3))
          catalog.radio(seed.id!).catchError((Object e) {
            failure = e;
            Logger.root.info('No discoveries around ${seed.title}: $e');
            return <Track>[];
          }),
      ]);
      lists.forEach(around.addAll);
    }
    if (around.isEmpty && failure != null) throw failure!;
    final List<Track> chosen = discover(around, Tastes.now());
    if (chosen.isNotEmpty) {
      await pageCache.write(discoveries, {'week': week, 'tracks': chosen});
    }
    return chosen;
  }
}
