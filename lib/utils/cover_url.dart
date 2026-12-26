import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Addresses of covers. The same picture exists at every size: only the end of
/// its address changes.
abstract final class CoverUrl {
  // https://lh3.googleusercontent.com/NAME=w544-h544-l90-rj
  static final RegExp _box = RegExp(r'=w\d+-h\d+');
  static final RegExp _square = RegExp(r'=s\d+');
  static final RegExp _end = RegExp(r'=[ws]\d+[^/]*$');

  // https://is1-ssl.mzstatic.com/image/thumb/.../600x600bb.jpg
  static final RegExp _apple = RegExp(r'/\d+x\d+(\w*)\.(\w+)$');

  // https://i.ytimg.com/vi/ID/hqdefault.jpg?sqp=...
  static final RegExp _video = RegExp(r'\.ytimg\.com/vi(?:_webp)?/([\w-]+)/');

  /// Whether it is a frame of a video rather than a cover.
  static bool isVideo(String? url) => url?.contains(_video) ?? false;

  static bool _isApple(String url) => url.contains('.mzstatic.com/');

  /// The same image, [size] pixels wide if it exists at that size.
  static String sized(String url, int size) {
    if (url.contains(_box)) {
      return url.replaceFirst(_box, '=w$size-h$size');
    }
    if (url.contains(_square)) return url.replaceFirst(_square, '=s$size');
    if (_isApple(url)) {
      return url.replaceFirstMapped(
          _apple, (m) => '/${size}x$size${m[1]}.${m[2]}');
    }
    return url;
  }

  /// The same image for a list. Pictures of videos only have a few sizes, with a
  /// name for each.
  static String small(String url) {
    final String? video = _video.firstMatch(url)?[1];
    return video != null
        ? 'https://i.ytimg.com/vi/$video/mqdefault.jpg'
        : sized(url, 180);
  }

  /// Name for a copy of this image, the same whatever its size.
  static String keyOf(String url) {
    final String? video = _video.firstMatch(url)?[1];
    if (video != null) return 'vi_$video';
    final String plain = _isApple(url)
        ? url.replaceFirst(_apple, '')
        : url.replaceFirst(_end, '');
    return md5.convert(utf8.encode(plain)).toString().substring(0, 20);
  }
}
