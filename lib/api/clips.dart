import 'dart:async';

import '../exports/foreign_library.dart';
import '../utils/cover_url.dart';
import '../utils/track_match.dart';
import '../utils/video_title.dart';
import 'definitions.dart';
import 'page_cache.dart';
import 'waiting.dart';

/// YouTube Music puts music videos in its lists, next to the songs. A video has
/// no cover, only one of its frames, no album, and sometimes noises or a scene
/// that the song does not have.
bool isClip(Track track) =>
    !Waiting.owns(track.id) && CoverUrl.isVideo(track.image?.full);

String _keyOf(Track track) {
  final MusicMatch song = isClip(track)
      ? songsOfVideo(
          track.title ?? '',
          artists: [?track.artists?.firstOrNull?.name],
        ).first
      : MusicMatch(
          title: track.title ?? '',
          artists: [?track.artists?.firstOrNull?.name],
        );
  return trackKey(song.title, song.artists.firstOrNull);
}

/// The same tracks, whose clips are shown as their song once it is found.
List<Track> asSongs(Iterable<Track> tracks) => [
  for (final Track track in tracks) isClip(track) ? Waiting.clip(track) : track,
];

/// For a list that can do without some of its tracks: the clips of songs that
/// are already there go away, and all of them when there are [enough] songs.
List<Track> preferSongs(Iterable<Track> tracks, {int enough = 25}) {
  // Some may come from a list that already went through this
  final List<Track> all = tracks.map(Waiting.videoOf).toList();
  final List<Track> songs = [
    for (final Track track in all)
      if (!isClip(track)) track,
  ];
  if (songs.length >= enough) return songs;
  final Set<String> keys = songs.map(_keyOf).toSet();
  return asSongs(all.where((t) => !isClip(t) || keys.add(_keyOf(t))));
}

/// The song of a clip that is among [songs], or null.
Track? songAmong(Iterable<Track> songs, Track clip) {
  final String key = _keyOf(clip);
  return songs.where((t) => !isClip(t) && _keyOf(t) == key).firstOrNull;
}

final ClipSongs clipSongs = ClipSongs(pageCache);

/// The songs of the clips seen lately: each is looked for once, and its cover is
/// there at once the next time.
class ClipSongs {
  ClipSongs(this._cache);

  final PageCache _cache;
  static const String _page = 'clips';
  static const int _most = 1500;

  /// By video. Null when there is only the video.
  final Map<String, Track?> _songs = {};

  Future<void> open() async {
    final Object? saved = await _cache.read(_page);
    if (saved is! Map) return;
    for (final MapEntry(key: video, value: song) in saved.entries) {
      _songs['$video'] = song is Map<String, dynamic>
          ? Track.fromJson(song)
          : null;
    }
  }

  bool knows(String? video) => _songs.containsKey(video);
  Track? operator [](String? video) => _songs[video];

  Timer? _saving;

  void remember(String video, Track? song) {
    _songs.remove(video);
    _songs[video] = song;
    if (_songs.length > _most) _songs.remove(_songs.keys.first);
    // They come one after the other: written once for all of them
    _saving ??= Timer(const Duration(seconds: 5), () {
      _saving = null;
      unawaited(_cache.write(_page, _songs));
    });
  }
}
