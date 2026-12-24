import '../utils/track_match.dart';

/// Finds on YouTube Music what comes from another service: searches for it, then
/// compares the results with what is wanted.
class TrackFinder {
  const TrackFinder({required this.tracks, required this.albums});

  /// The results of a search, in their order
  final Future<List<MusicMatch>> Function(String query) tracks;
  final Future<List<MusicMatch>> Function(String query) albums;

  /// Null if the track is not there.
  Future<MusicMatch?> findTrack(MusicMatch wanted) => _find(wanted, tracks);

  /// Null if the album is not there.
  Future<MusicMatch?> findAlbum(MusicMatch wanted) => _find(wanted, albums);

  static Future<MusicMatch?> _find(
    MusicMatch wanted,
    Future<List<MusicMatch>> Function(String query) search,
  ) async {
    for (final String query in queriesFor(wanted)) {
      final MusicMatch? match = bestMatch(wanted, await search(query));
      if (match?.id != null) return match;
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
      // YouTube Music knows the code of a recording, whatever its title there
      ?wanted.isrc,
      '$artist ${title.name}'.trim(),
      title.name,
    }..remove('');
  }
}
