import 'definitions.dart';
import 'podcasts.dart';
import 'youtube_podcasts.dart';

/// Where to share an item from.
String linkTo(Object item) {
  String page(String path, [Map<String, String>? query]) =>
      Uri.https('music.youtube.com', path, query).toString();
  return switch (item) {
    Track(:final id) => page('/watch', {'v': id ?? ''}),
    Album(:final id) => page('/browse/$id'),
    Artist(:final id) => page('/channel/$id'),
    Playlist(:final id) => page('/playlist', {'list': id ?? ''}),
    Show(:final id) when YouTubePodcasts.owns(id) => page('/browse/$id'),
    Show(:final id) when Podcasts.appleIdOf(id) != null =>
      'https://podcasts.apple.com/podcast/id${Podcasts.appleIdOf(id)}',
    Show(:final feed) => feed ?? '',
    ShowEpisode(:final url) => url ?? '',
    _ => '',
  };
}

final RegExp _applePodcast = RegExp(r'^/(?:.+/)?id(\d+)/?$');

/// The podcast that a link of Apple Podcasts leads to, or null. The one of an
/// episode opens its podcast.
MusicLink? readPodcastLink(String url) {
  final Uri? uri = Uri.tryParse(url.trim());
  if (uri?.host != 'podcasts.apple.com') return null;
  final String? id = _applePodcast.firstMatch(uri!.path)?[1];
  return id == null ? null : MusicLink(type: LinkType.SHOW, id: 'pod_$id');
}

/// What a link of YouTube leads to, or null.
MusicLink? readYouTubeLink(String url) {
  final Uri? uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return null;
  final List<String> path =
      uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final String host = uri.host.replaceFirst(RegExp(r'^(www|m)\.'), '');
  if (host == 'youtu.be') {
    return path.isEmpty
        ? null
        : MusicLink(type: LinkType.TRACK, id: path.first);
  }
  if (host != 'music.youtube.com' && host != 'youtube.com') return null;
  if (path.isEmpty) return null;
  final String? video = uri.queryParameters['v'];
  final String? list = uri.queryParameters['list'];
  return switch (path.first) {
    'watch' when video != null => MusicLink(type: LinkType.TRACK, id: video),
    'watch' ||
    'playlist' when list != null =>
      MusicLink(type: LinkType.PLAYLIST, id: list),
    'shorts' ||
    'live' when path.length > 1 =>
      MusicLink(type: LinkType.TRACK, id: path[1]),
    'podcast' when path.length > 1 =>
      MusicLink(type: LinkType.TRACK, id: path[1]),
    'channel' when path.length > 1 =>
      MusicLink(type: LinkType.ARTIST, id: path[1]),
    'browse' when path.length > 1 && path[1].startsWith('MPRE') =>
      MusicLink(type: LinkType.ALBUM, id: path[1]),
    'browse' when path.length > 1 && path[1].startsWith('VL') =>
      MusicLink(type: LinkType.PLAYLIST, id: path[1].substring(2)),
    'browse' when path.length > 1 && YouTubePodcasts.owns(path[1]) =>
      MusicLink(type: LinkType.SHOW, id: path[1]),
    'browse' when path.length > 1 && path[1].startsWith('UC') =>
      MusicLink(type: LinkType.ARTIST, id: path[1]),
    _ => null,
  };
}
