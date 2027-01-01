import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:alchemy_surfaces/phone_music.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:photo_view/photo_view.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../api/http_client.dart';
import '../translations.i18n.dart';
import '../utils/cover_colors.dart';
import '../utils/cover_url.dart';
import '../utils/connectivity.dart';
import '../utils/data_use.dart';
import 'waiting_cover.dart';

ImagesDatabase imagesDatabase = ImagesDatabase();

/// Where images come from (offline folder, network, assets) and their palettes.
class ImagesDatabase {
  static const int _maxPalettes = 120;

  /// The pictures that were read, shared with the notification of the player.
  /// Under the name of the default one, which keeps five times less: the covers
  /// of a large library were read again and again.
  late final BaseCacheManager files = CacheManager(Config(
    DefaultCacheManager.key,
    maxNrOfCacheObjects: 1000,
    fileService: HttpFileService(httpClient: pictureClient),
  ));

  String? _offlineDirectory;
  final Set<String> _offlineHashes = {};

  // Insertion order = least recently used first
  final Map<String, Future<CoverColors>> _palettes = {};
  final Map<String, CoverColors> _known = {};

  /// Lists the offline covers once, at startup.
  ///
  /// Images can then be resolved synchronously. Asking the platform for the
  /// folder and stat-ing a file for every tile made each cover flash its
  /// placeholder while scrolling.
  Future<void> indexOfflineImages() async {
    try {
      final Directory? storage = await getExternalStorageDirectory();
      if (storage == null) return;
      final Directory images =
          Directory(p.join(storage.path, 'offline', 'images'));
      _offlineDirectory = images.path;
      if (!await images.exists()) return;
      await for (final FileSystemEntity file in images.list()) {
        _offlineHashes.add(p.basenameWithoutExtension(file.path));
      }
    } catch (_) {
      // No offline covers: the network ones are used
    }
  }

  void registerOfflineImage(String imageHash) => _offlineHashes.add(imageHash);

  /// Path of the offline copy of [url], if there is one.
  String? offlinePath(String url) {
    if (url.startsWith('file:')) return Uri.parse(url).toFilePath();
    if (_offlineDirectory == null || _offlineHashes.isEmpty) return null;
    if (!url.startsWith('http')) return null;
    final String hash = CoverUrl.keyOf(url);
    if (!_offlineHashes.contains(hash)) return null;
    return p.join(_offlineDirectory!, '$hash.jpg');
  }

  // ---- Covers inside the files of the phone: phone://cover/ID-DATE ----

  static final RegExp _phoneCover = RegExp(r'^phone://\w+/(\d+)-(\d+)$');
  static bool isPhoneCover(String url) => url.startsWith('phone:');

  /// Null for the files that have none
  final Map<String, String?> _phoneCovers = {};
  final Map<String, Future<String?>> _phoneRequests = {};

  bool isWithoutCover(String url) =>
      _phoneCovers.containsKey(url) && _phoneCovers[url] == null;

  /// Path of a picture taken out of a file, null if there is none.
  Future<String?> phoneCover(String url) async {
    if (_phoneCovers.containsKey(url)) return _phoneCovers[url];
    return _phoneRequests[url] ??= _readPhoneCover(url).whenComplete(() {
      _phoneRequests.remove(url);
    });
  }

  Future<String?> _readPhoneCover(String url) async {
    final RegExpMatch? address = _phoneCover.firstMatch(url);
    if (address == null) return null;
    return _phoneCovers[url] = await PhoneMusic()
        .cover(int.parse(address[1]!), int.parse(address[2]!));
  }

  /// The same, if it was already read
  String? knownPhoneCover(String url) => _phoneCovers[url];

  /// Same image, at the size it is shown: a small card does not need a poster.
  static String sizedUrl(String url, int size) => CoverUrl.sized(url, size);

  ImageProvider getProvider(String url) {
    if (url.isEmpty) return const AssetImage('assets/cover.jpg');
    if (isPhoneCover(url)) return PhoneCover(url);
    if (!url.startsWith('http')) return AssetImage(url);
    final String? offline = offlinePath(url);
    if (offline != null) return FileImage(File(offline));
    return CachedNetworkImageProvider(url, cacheManager: files);
  }

  /// Reads a picture that is about to be shown. A failure says nothing: it is
  /// asked for again when its time comes.
  Future<void> fetch(String url) async {
    if (!url.startsWith('http') || offlinePath(url) != null) return;
    try {
      await files.getSingleFile(url);
    } catch (_) {}
  }

  /// Whether it can be shown without asking anyone.
  Future<bool> isRead(String url) async {
    if (!url.startsWith('http') || offlinePath(url) != null) return true;
    try {
      return await files.getFileFromCache(url) != null;
    } catch (_) {
      return false;
    }
  }

  /// Colors of an image, shared between every screen showing this cover.
  Future<CoverColors> colorsOf(String url) {
    // The smallest size is enough, and usually already in the cache
    final String key = sizedUrl(url, 140);

    final Future<CoverColors>? known = _palettes.remove(key);
    if (known != null) return _palettes[key] = known;

    if (_palettes.length >= _maxPalettes) {
      _palettes.remove(_palettes.keys.first);
    }
    final Future<CoverColors> colors = _readColors(getProvider(key));
    _palettes[key] = colors;
    colors.then<void>((value) {
      if (_known.length >= _maxPalettes) _known.remove(_known.keys.first);
      _known[key] = value;
    }, onError: (_) {
      _palettes.remove(key); // Try again next time
    });
    return colors;
  }

  /// Colors already read, without waiting
  CoverColors? knownColors(String url) => _known[sizedUrl(url, 140)];

  /// `ColorScheme.fromImageProvider` clusters the pixels on the UI thread, which
  /// freezes the screen for several frames: at each new track, in the middle of
  /// the player animations. A 48 px thumbnail and a histogram give a close
  /// enough answer in a fraction of a millisecond.
  static Future<CoverColors> _readColors(ImageProvider provider) async {
    final Completer<ui.Image> completer = Completer<ui.Image>();
    final ImageStream stream = ResizeImage(provider, width: 48, height: 48)
        .resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool synchronous) {
        if (!completer.isCompleted) completer.complete(info.image.clone());
        info.dispose();
      },
      onError: (Object error, StackTrace? stackTrace) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      },
    );
    stream.addListener(listener);
    try {
      final ui.Image image =
          await completer.future.timeout(const Duration(seconds: 15));
      final ByteData? pixels = await image.toByteData();
      image.dispose();
      return CoverColors.from(pixels!.buffer.asUint8List());
    } finally {
      stream.removeListener(listener);
    }
  }

  /// Color of the app, when it follows the cover
  Future<Color> getPrimaryColor(String url) async =>
      Color((await colorsOf(url)).accent);
}

/// Picture inside a music file of the phone, read when it is first shown.
@immutable
class PhoneCover extends ImageProvider<PhoneCover> {
  final String url;
  const PhoneCover(this.url);

  @override
  Future<PhoneCover> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
          PhoneCover key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _read(decode),
        scale: 1,
        debugLabel: url,
      );

  Future<ui.Codec> _read(ImageDecoderCallback decode) async {
    final String? path = await imagesDatabase.phoneCover(url);
    if (path == null) throw StateError('No cover in this file: $url');
    return decode(await ui.ImmutableBuffer.fromUint8List(
        await File(path).readAsBytes()));
  }

  @override
  bool operator ==(Object other) => other is PhoneCover && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

class CachedImage extends StatelessWidget {
  final String url;
  final double? width;
  final double? height;
  final bool circular;
  final bool fullThumb;
  final bool rounded;

  const CachedImage(
      {super.key,
      required this.url,
      this.height,
      this.width,
      this.circular = false,
      this.fullThumb = false,
      this.rounded = false});

  /// Width, in physical pixels, at which the image is worth decoding.
  ///
  /// A 1000x1000 cover takes 4 MB once decoded, even when shown in a 48 px tile.
  /// Sizes are rounded up to a few steps so that a cover shown in two places can
  /// share the same decoded image.
  int _decodeWidth(BuildContext context) {
    double size = max(width ?? 0, height ?? 0);
    if (size == 0 || !size.isFinite) size = MediaQuery.sizeOf(context).width;
    final double pixels = size * MediaQuery.devicePixelRatioOf(context);
    return DataUse.coverSizes.firstWhere(
      (int step) => step >= pixels,
      orElse: () => DataUse.coverSizes.last,
    );
  }

  /// Ready to be drawn, before it is on screen. A failure says nothing: another
  /// image takes its place.
  Future<void> load(BuildContext context) => precacheImage(
        ResizeImage(
          imagesDatabase.getProvider(dataUse.cover(url, _decodeWidth(context))),
          width: _decodeWidth(context),
        ),
        context,
        onError: (_, _) {},
      );

  Widget _fallback(int decodeWidth, {bool full = true}) => Image.asset(
        url.contains('artist')
            ? (full ? 'assets/artist.jpg' : 'assets/artist_thumb.jpg')
            : (full ? 'assets/cover.jpg' : 'assets/cover_thumb.jpg'),
        width: width,
        height: height,
        cacheWidth: decodeWidth,
        fit: BoxFit.cover,
      );

  @override
  Widget build(BuildContext context) {
    final int decodeWidth = _decodeWidth(context);
    final String? offline = imagesDatabase.offlinePath(url);

    Widget image;
    if (offline != null) {
      image = Image.file(
        File(offline),
        width: width,
        height: height,
        cacheWidth: decodeWidth,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) => _fallback(decodeWidth),
      );
    } else if (ImagesDatabase.isPhoneCover(url)) {
      image = imagesDatabase.isWithoutCover(url)
          ? _fallback(decodeWidth)
          : Image(
              image: ResizeImage(PhoneCover(url), width: decodeWidth),
              width: width,
              height: height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              frameBuilder: (context, child, frame, _) =>
                  frame == null ? _fallback(decodeWidth, full: fullThumb) : child,
              errorBuilder: (context, error, stackTrace) =>
                  _fallback(decodeWidth),
            );
    } else if (!url.startsWith('http')) {
      image = Image.asset(
        url.isNotEmpty ? url : 'assets/cover.jpg',
        width: width,
        height: height,
        cacheWidth: decodeWidth,
      );
    } else {
      image = Retried(
        id: url,
        builder: (context, attempt, isOver, onFailed) => CachedNetworkImage(
          key: ValueKey(attempt),
          imageUrl: dataUse.cover(url, decodeWidth),
          cacheManager: imagesDatabase.files,
          width: width,
          height: height,
          memCacheWidth: decodeWidth,
          fit: BoxFit.cover,
          fadeInDuration: const Duration(milliseconds: 180),
          fadeOutDuration: const Duration(milliseconds: 120),
          placeholder: (context, url) =>
              _fallback(decodeWidth, full: fullThumb),
          errorWidget: (context, url, error) {
            onFailed(error);
            return _fallback(decodeWidth);
          },
        ),
      );
    }

    if (rounded) {
      return ClipRRect(borderRadius: BorderRadius.circular(8.0), child: image);
    }
    if (circular) return ClipOval(child: image);
    return image;
  }
}

/// Shows an image in full screen, to zoom in. Pinch in to close it.
void showImageViewer(BuildContext context, String url) {
  Navigator.of(context).push(PageRouteBuilder(
    opaque: false, // transparent background
    transitionsBuilder: (context, animation, secondaryAnimation, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (context, a, b) => _ImageViewer(url),
  ));
}

class _ImageViewer extends StatefulWidget {
  final String url;
  const _ImageViewer(this.url);

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  final PhotoViewController _controller = PhotoViewController();
  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _controller.outputStateStream.listen((value) {
      // Once only, even if the picture is scaled out slowly
      if (_isClosing || !mounted || (value.scale ?? 1) >= 0.16) return;
      _isClosing = true;
      Navigator.pop(context);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhotoView(
        imageProvider: imagesDatabase.getProvider(widget.url),
        maxScale: 8.0,
        minScale: 0.1,
        controller: _controller,
        backgroundDecoration:
            const BoxDecoration(color: Color.fromARGB(0xCC, 0, 0, 0)),
      );
}

class ZoomableImage extends StatelessWidget {
  final String url;
  final bool rounded;
  final double? width;

  const ZoomableImage(
      {super.key, required this.url, this.rounded = false, this.width});

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: () => showImageViewer(context, url),
        child: Semantics(
          label: 'Album art'.i18n,
          child: CachedImage(
            url: url,
            rounded: rounded,
            width: width,
            fullThumb: true,
          ),
        ),
      );
}
