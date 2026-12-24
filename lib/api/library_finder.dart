import 'dart:async';

import '../exports/foreign_library.dart';
import '../utils/track_match.dart';
import 'catalog.dart';
import 'definitions.dart';
import 'listening.dart';
import 'music_pages.dart';
import 'user_library.dart';
import 'waiting.dart';

/// Finds the library of the user on YouTube Music, item by item.
final Waiting waiting = Waiting(
  search: _search,
  onFound: (kind, wanted, item) {
    unawaited(userLibrary.replace(kind, Waiting.idFor(kind, wanted), item));
    if (item is Track) listening.learn(wanted, item);
  },
  onMissing: (kind, wanted) =>
      unawaited(userLibrary.setMissing(kind, Waiting.idFor(kind, wanted))),
  saved: (id) => userLibrary.wanted(id) ?? listening.wanted(id),
);

Future<Object?> _search(LibraryKind kind, MusicMatch wanted) async {
  switch (kind) {
    case LibraryKind.tracks:
      final String? id = wanted.id;
      if (id == null) return (await catalog.finder.findTrack(wanted))?.item;
      try {
        return await catalog.track(id);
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
      return (await catalog.podcasts.search(
        wanted.title,
        limit: 10,
      )).where((s) => artistKey(s.name ?? '') == name).firstOrNull;
    case LibraryKind.playlists:
      return null;
  }
}
