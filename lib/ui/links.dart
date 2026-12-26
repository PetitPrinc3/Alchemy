import 'dart:async';

import 'package:flutter/material.dart';

import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/offline_library.dart';
import '../utils/navigator_keys.dart';
import 'details_screens.dart';
import 'menu.dart';

/// Opens a link in the app, or answers false if it leads nowhere. Pages load by
/// themselves, saved ones included.
Future<bool> openLink(String url) async {
  final MusicLink? link = await catalog.parseLink(url);
  final String? id = link?.id;
  if (id == null) {
    // The feed of a podcast, or the page of one
    final Show? show = await catalog.podcasts.at(url);
    if (show == null) return false;
    unawaited(customNavigatorKey.currentState
        ?.push(MaterialPageRoute(builder: (context) => ShowScreen(show))));
    return true;
  }

  final Widget page;
  switch (link!.type) {
    case LinkType.TRACK:
      final Track track =
          await offlineLibrary.track(id) ?? await catalog.track(id);
      final BuildContext? context = mainNavigatorKey.currentContext;
      if (context == null || !context.mounted) return false;
      MenuSheet().defaultTrackMenu(track, context: context);
      return true;
    case LinkType.ALBUM:
      page = AlbumDetails(Album(id: id));
    case LinkType.ARTIST:
      page = ArtistDetails(Artist(id: id));
    case LinkType.PLAYLIST:
      page = PlaylistDetails(Playlist(id: id));
    case LinkType.SHOW:
      page = ShowScreen(Show(id: id));
    default:
      return false;
  }
  unawaited(customNavigatorKey.currentState
      ?.push(MaterialPageRoute(builder: (context) => page)));
  return true;
}
