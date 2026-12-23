import '../utils/track_match.dart';

/// Finds on Deezer what comes from another service.
///
/// Deezer used to answer to "which track has this ISRC?" on its public API. It
/// closes in January 2027: the search of the app is used instead, then its
/// results are compared with what is wanted, ISRC first.
class TrackFinder {
  const TrackFinder({required this.tracks, required this.albums});

  /// The results of a search, in the order of Deezer
  final Future<List<MusicMatch>> Function(String query) tracks;
  final Future<List<MusicMatch>> Function(String query) albums;

  /// The id of the track, or null if Deezer does not have it.
  Future<String?> findTrack(MusicMatch wanted) => _find(wanted, tracks);

  /// The id of the album, or null if Deezer does not have it.
  Future<String?> findAlbum(MusicMatch wanted) => _find(wanted, albums);

  static Future<String?> _find(
    MusicMatch wanted,
    Future<List<MusicMatch>> Function(String query) search,
  ) async {
    for (final String query in queriesFor(wanted)) {
      final MusicMatch? match = bestMatch(wanted, await search(query));
      if (match?.id != null) return match!.id;
    }
    return null;
  }

  /// What to search for, most precise first.
  static Set<String> queriesFor(MusicMatch wanted) {
    final ParsedTitle title = ParsedTitle(wanted.title);
    final String artist = wanted.artists.firstOrNull?.trim() ?? '';
    return {
      // A remix is lost among the other versions without its author
      '$artist ${title.name} ${[...title.details, ...title.marks].join(' ')}'
          .trim(),
      '$artist ${title.name}'.trim(),
      title.name,
    }..remove('');
  }
}
