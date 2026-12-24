import '../utils/track_match.dart';
import 'foreign_library.dart';

/// Reads the files of Spotify, by what they hold: their names have changed more
/// than once. Two archives exist, "account data" and "extended streaming
/// history": both can be read together.
class SpotifyExport {
  final List<MusicMatch> _tracks = [];
  final List<MusicMatch> _albums = [];
  final List<String> _artists = [];
  final List<MusicMatch> _shows = [];
  final List<ForeignPlaylist> _playlists = [];

  /// The account data only has the last year, the other archive has it all: they
  /// must not be added up.
  final Listens _lastYear = Listens();
  final Listens _wholeLife = Listens();
  bool _isKnown = false;

  /// False if this file is something else.
  bool add(Object? json) {
    final bool isKnown = switch (json) {
      {'tracks': final List tracks, 'albums': _} => _readLibrary(json, tracks),
      {'playlists': final List playlists} => _readPlaylists(playlists),
      [final Map first, ...] => _readHistory(json as List, first),
      _ => false,
    };
    _isKnown |= isKnown;
    return isKnown;
  }

  static List<Map<dynamic, dynamic>> _maps(Object? list) =>
      list is List ? list.whereType<Map>().toList() : const [];

  static MusicMatch? _match(Object? title, Object? artist, Object? album) =>
      title is! String || title.isEmpty
      ? null
      : MusicMatch(
          title: title,
          artists: [if (artist is String && artist.isNotEmpty) artist],
          album: album is String && album.isNotEmpty ? album : null,
        );

  bool _readLibrary(Object? json, List<dynamic> tracks) {
    final Map<dynamic, dynamic> library = json as Map;
    _tracks.addAll([
      for (final Map t in _maps(tracks))
        ?_match(t['track'], t['artist'], t['album']),
    ]);
    _albums.addAll([
      for (final Map a in _maps(library['albums']))
        ?_match(a['album'], a['artist'], null),
    ]);
    _artists.addAll([
      for (final Map a in _maps(library['artists']))
        if (a['name'] case final String name) name,
    ]);
    _shows.addAll([
      for (final Map s in _maps(library['shows']))
        ?_match(s['name'], s['publisher'], null),
    ]);
    return true;
  }

  bool _readPlaylists(List<dynamic> playlists) {
    for (final Map list in _maps(playlists)) {
      final List<MusicMatch> tracks = [
        for (final Map item in _maps(list['items']))
          if (item['track'] case final Map t)
            ?_match(t['trackName'], t['artistName'], t['albumName']),
      ];
      if (tracks.isEmpty) continue;
      _playlists.add(ForeignPlaylist('${list['name'] ?? 'Spotify'}', tracks));
    }
    return true;
  }

  bool _readHistory(List<dynamic> json, Map<dynamic, dynamic> first) {
    if (first.containsKey('ms_played')) {
      for (final Map play in _maps(json)) {
        final MusicMatch? track = _match(
          play['master_metadata_track_name'],
          play['master_metadata_album_artist_name'],
          play['master_metadata_album_album_name'],
        );
        final DateTime? at = DateTime.tryParse('${play['ts']}');
        if (track == null || at == null) continue;
        _wholeLife.add(track, at.toLocal(), time: _time(play['ms_played']));
      }
      return true;
    }
    if (!first.containsKey('msPlayed')) return false;
    for (final Map play in _maps(json)) {
      // Podcasts have a file of their own, with other names
      final MusicMatch? track = _match(
        play['trackName'],
        play['artistName'],
        null,
      );
      final DateTime? at = DateTime.tryParse('${play['endTime']}Z');
      if (track == null || at == null) continue;
      _lastYear.add(track, at.toLocal(), time: _time(play['msPlayed']));
    }
    return true;
  }

  static Duration _time(Object? milliseconds) =>
      Duration(milliseconds: milliseconds is num ? milliseconds.round() : 0);

  /// Null if none of the files came from Spotify.
  ForeignLibrary? get library => !_isKnown
      ? null
      : ForeignLibrary(
          service: Service.spotify,
          tracks: _tracks,
          albums: _albums,
          artists: _artists,
          shows: _shows,
          playlists: _playlists,
          listens: _wholeLife.isEmpty ? _lastYear : _wholeLife,
        );
}
