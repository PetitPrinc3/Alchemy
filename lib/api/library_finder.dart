import 'dart:async';

import 'package:logging/logging.dart';

import '../exports/foreign_library.dart';
import '../utils/track_match.dart';
import 'catalog.dart';
import 'clips.dart';
import 'definitions.dart';
import 'listening.dart';
import 'music_pages.dart';
import 'user_library.dart';
import 'waiting.dart';

/// Finds the library of the user on YouTube Music, item by item.
final Waiting waiting = Waiting(
  search: _search,
  known: (item) => switch (item) {
    Track(:final id) when Waiting.isClip(id) => _knownSong(
      Waiting.videoOf(item),
    ),
    _ => null,
  },
  onFound: (kind, wanted, item) {
    // A clip of a list: the library does not have it
    if (wanted.item != null) return;
    unawaited(userLibrary.replace(kind, Waiting.idFor(kind, wanted), item));
    if (item is Track) listening.learn(wanted, item);
  },
  onMissing: (kind, wanted) =>
      unawaited(userLibrary.setMissing(kind, Waiting.idFor(kind, wanted))),
  saved: (id) => userLibrary.wanted(id) ?? listening.wanted(id),
);

Track? _knownSong(Track video) =>
    clipSongs.knows(video.id) ? clipSongs[video.id] ?? video : null;

/// The song that a clip was made for, or the clip.
Future<Track> _songOf(Track video) async {
  if (_knownSong(video) case final Track known) return known;
  try {
    final Track? song = await catalog.songOf(video);
    clipSongs.remember(video.id!, song);
    return song ?? video;
  } on YouTubeException catch (e) {
    // The video still plays
    Logger.root.info('No song for ${video.title}: $e');
    return video;
  }
}

Future<Object?> _search(LibraryKind kind, MusicMatch wanted) async {
  switch (kind) {
    case LibraryKind.tracks:
      if (wanted.item case final Track video) return _songOf(video);
      final String? id = wanted.id;
      if (id == null) return (await catalog.finder.findTrack(wanted))?.item;
      try {
        final Track track = await catalog.track(id);
        return isClip(track) ? await _songOf(track) : track;
      } on NoSuchTrack {
        // Taken down: maybe it is there under another address
        if (wanted.title.isEmpty) return null;
        return (await catalog.finder.findTrack(wanted))?.item;
      }
    case LibraryKind.albums:
      return (await catalog.finder.findAlbum(wanted))?.item;
    case LibraryKind.artists:
      final String name = artistKey(wanted.title);
      return (await catalog.searchOnly<Artist>(
        wanted.title,
        MusicFilter.artists,
      )).where((a) => artistKey(a.name ?? '') == name).firstOrNull;
    case LibraryKind.shows:
      final String name = artistKey(wanted.title);
      final String? by = wanted.artists.map(artistKey).firstOrNull;
      final List<Show> same = [
        for (final Show s in await catalog.podcasts.search(wanted.title))
          if (artistKey(s.name ?? '') == name) s,
      ];
      // Others give the same name to theirs
      return same
              .where((s) => by != null && artistKey(s.authors ?? '') == by)
              .firstOrNull ??
          same.firstOrNull;
    case LibraryKind.playlists:
      return null;
  }
}
