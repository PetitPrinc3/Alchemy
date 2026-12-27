import '../utils/cover_url.dart';
import 'definitions.dart';

/// Fewer would leave a hole, or show the same one twice.
const int _parts = 4;

class _Found {
  _Found(this.image, this.place) : isVideo = CoverUrl.isVideo(image.full);

  final ImageDetails image;
  final int place;
  final bool isVideo;
  int count = 0;
}

/// The cover of a list that has none of its own: the four that come most often
/// in it, or the first of them when there are not enough.
///
/// The frame of a video only takes the place that no cover wants. [now] tells what
/// a track turned out to be, if it had to be found.
ImageDetails? coverOf(Iterable<Track> tracks, {Track Function(Track)? now}) {
  final Map<String, _Found> covers = {};
  for (final Track track in tracks) {
    final ImageDetails? image =
        track.image?.full == null ? now?.call(track).image : track.image;
    final String? url = image?.full;
    if (url == null || url.isEmpty) continue;
    (covers[url] ??= _Found(image!, covers.length)).count++;
  }
  final List<_Found> found = covers.values.toList()
    ..sort((a, b) {
      if (a.isVideo != b.isVideo) return a.isVideo ? 1 : -1;
      return a.count != b.count ? b.count - a.count : a.place - b.place;
    });
  // The same picture can come at two sizes. Read for the first ones only: this
  // runs each time the library is drawn
  final Set<String> seen = {};
  final List<ImageDetails> parts = found
      .map((cover) => cover.image)
      .where((image) => seen.add(CoverUrl.keyOf(image.full!)))
      .take(_parts)
      .toList();
  final ImageDetails? first = parts.firstOrNull;
  if (first == null || parts.length < _parts) return first;
  return ImageDetails(
    fullUrl: first.fullUrl,
    thumbUrl: first.thumbUrl,
    parts: parts,
  );
}
