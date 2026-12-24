import 'dart:async';
import 'dart:convert';

import 'package:alchemy_surfaces/phone_music.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../translations.i18n.dart';
import '../utils/json_file.dart';
import '../utils/text_search.dart';
import 'definitions.dart';

final PhoneLibrary phoneLibrary = PhoneLibrary();

/// Tracks of one folder of the phone.
@immutable
class PhoneFolder {
  const PhoneFolder(this.path, this.tracks);

  final String path;
  final List<Track> tracks;

  String get name => p.basename(path);
}

/// The music files of the phone: tracks, albums and artists read from their tags.
///
/// None of it needs a network, and the files never leave the phone. Its ids all
/// start with [prefix].
class PhoneLibrary extends ChangeNotifier {
  static const String prefix = 'phone_';

  /// Whether something is from the phone, from its id.
  static bool owns(String? id) => id?.startsWith(prefix) ?? false;

  /// Shorter ones are mostly sounds of games and voice messages.
  static const Duration shortest = Duration(seconds: 30);

  Future<List<PhoneMusicFile>> Function()? _scan;
  JsonFile? _file;

  Map<String, PhoneMusicFile> _files = const {};
  Map<String, Track> _tracks = const {};
  Map<String, Album> _albums = const {};
  Map<String, Artist> _artists = const {};
  List<PhoneFolder> _folders = const [];
  _Index? _index;

  Set<String> _hiddenFolders = {};
  bool _hasShort = false;

  bool? _isAllowed;
  final Completer<void> _ready = Completer<void>();

  /// Null until it is known.
  bool? get isAllowed => _isAllowed;

  /// Completes after the first look at the files, allowed or not.
  Future<void> get ready => _ready.future;

  List<Track> get tracks => _tracks.values.toList();
  List<Album> get albums => _albums.values.toList();
  List<Artist> get artists => _artists.values.toList();
  List<PhoneFolder> get folders => _folders;
  Set<String> get hiddenFolders => Set.unmodifiable(_hiddenFolders);
  bool get hasShort => _hasShort;
  int get trackCount => _tracks.length;
  bool get isEmpty => _tracks.isEmpty;

  // ---- Reading the phone ----

  /// Reads what Alchemy saved. The files come with [refresh].
  Future<void> open(
    JsonFile file, {
    required Future<List<PhoneMusicFile>> Function() scan,
  }) async {
    _file = file;
    _scan = scan;
    final Object? saved = await file.read();
    if (saved is! Map<String, dynamic>) return;
    _hiddenFolders = {...?(saved['hiddenFolders'] as List?)?.cast<String>()};
    _hasShort = saved['hasShort'] as bool? ?? false;
  }

  Future<void> _save() async => _file?.write({
        'hiddenFolders': _hiddenFolders.toList(),
        'hasShort': _hasShort,
      });

  bool _isScanning = false;
  bool _scanAgain = false;
  List<PhoneMusicFile> _found = const [];

  /// Lists the files again. [isAllowed] tells whether the permission is there.
  Future<void> refresh({required bool isAllowed}) async {
    _isAllowed = isAllowed;
    if (!isAllowed) {
      _found = const [];
      await _build();
    } else if (_isScanning) {
      _scanAgain = true;
      return;
    } else {
      _isScanning = true;
      try {
        do {
          _scanAgain = false;
          _found = await _scan!();
        } while (_scanAgain);
        await _build();
      } catch (e, st) {
        Logger.root.severe('Music of the phone not read', e, st);
      } finally {
        _isScanning = false;
      }
    }
    if (!_ready.isCompleted) _ready.complete();
    notifyListeners();
  }

  /// The same for the same file, from one start to the next.
  static String _hash(String text) =>
      md5.convert(utf8.encode(text)).toString().substring(0, 16);

  /// Without accents nor case, to compare
  static String keyOf(String? name) {
    final String plain = normalizeText(name ?? '');
    return plain.isEmpty ? (name ?? '').toLowerCase() : plain;
  }

  static String artistIdOf(String name) => '${prefix}artist_${_hash(keyOf(name))}';

  static final RegExp _separators =
      RegExp(r'\s*[;\u0000]\s*|\s+/\s+|\s+(?:feat|ft)\.?\s+', caseSensitive: false);

  static List<Artist> _artistsOf(String? names) => [
        for (final String name in (names ?? '').split(_separators))
          if (name.trim().isNotEmpty)
            Artist(id: artistIdOf(name.trim()), name: name.trim()),
      ];

  /// Without a tag, Android gives the name of the folder: not an album, for these.
  static const Set<String> _notAlbums = {
    '0', 'audio', 'documents', 'download', 'downloads', 'media', 'music',
    'musique', 'telegram', 'telegram audio', 'whatsapp audio', //
  };

  static ImageDetails _coverOf(PhoneMusicFile file, {String type = 'cover'}) {
    final String url = 'phone://$type/${file.id}-${file.modified}';
    return ImageDetails(fullUrl: url, thumbUrl: url, type: type);
  }

  static int _byText(String? a, String? b) => keyOf(a).compareTo(keyOf(b));

  /// Makes tracks, albums and artists out of the files.
  Future<void> _build() async {
    final List<PhoneMusicFile> found = [
      for (final PhoneMusicFile file in _found)
        if (file.path.isNotEmpty &&
            (_hasShort || file.duration >= shortest) &&
            !_hiddenFolders.contains(p.dirname(file.path)))
          file,
    ];
    final Map<String, PhoneMusicFile> files = {};
    final Map<String, Track> unsorted = {};
    final Map<String, String> albumOf = {};
    final Map<String, String> albumTitles = {};
    final Map<String, String?> albumArtists = {};

    int done = 0;
    for (final PhoneMusicFile file in found) {
      // Thousands of files: leaves room for the frames in between
      if (++done % 250 == 0) await Future<void>.delayed(Duration.zero);
      final String id = '$prefix${_hash(file.path)}';
      final String folder = p.basename(p.dirname(file.path));
      final String? album = file.album == folder &&
              _notAlbums.contains(folder.toLowerCase())
          ? null
          : file.album;
      final List<Artist> artists = _artistsOf(file.artist);
      String? albumId;
      if (album != null) {
        // Two albums can have the same name: "Greatest Hits". Without the artist
        // of the album, those of one folder go together
        final String owner =
            file.albumArtist ?? p.dirname(file.path);
        albumId = '${prefix}album_${_hash('${keyOf(album)}|${keyOf(owner)}')}';
        albumOf[id] = albumId;
        albumTitles[albumId] ??= album;
        albumArtists[albumId] ??= file.albumArtist;
      }
      files[id] = file;
      unsorted[id] = Track(
        id: id,
        title: file.title ?? p.basenameWithoutExtension(file.path),
        duration: file.duration,
        artists: artists,
        album: Album(id: albumId, title: album ?? ''),
        image: _coverOf(file),
        trackNumber: file.track % 1000,
        diskNumber: file.track >= 1000 ? file.track ~/ 1000 : 1,
        addedDate: file.added,
        // Enough to play it before the files are listed, at the next start
        uri: file.uri,
      );
    }
    await Future<void>.delayed(Duration.zero);

    // By title from here: the lists made from it are sorted too
    final Map<String, Track> tracks = _sorted(unsorted, (t) => t.title);
    final Map<String, List<(int, Track)>> albumTracks = {};
    final Map<String, List<Track>> folders = {};
    int position = 0;
    for (final MapEntry(key: id, value: track) in tracks.entries) {
      // As one number: disc, then number, then title
      final int rank = (track.diskNumber! * 1000 + track.trackNumber!) * 1000000;
      if (albumOf[id] case final String album) {
        (albumTracks[album] ??= []).add((rank + position, track));
      }
      (folders[p.dirname(files[id]!.path)] ??= []).add(track);
      position++;
    }
    await Future<void>.delayed(Duration.zero);

    final Map<String, Album> albums = {};
    for (final MapEntry(key: id, value: ranked) in albumTracks.entries) {
      final List<Track> list = [
        for (final (_, Track t) in ranked..sort((a, b) => a.$1.compareTo(b.$1)))
          t,
      ];
      final PhoneMusicFile first = files[list.first.id]!;
      // One cover for the album: read once, shared by its tracks
      final ImageDetails image = _coverOf(first);
      final Map<String?, Artist> all = {
        for (final Track t in list)
          if (t.artists?.firstOrNull case final Artist a) a.id: a,
      };
      final String? owner = albumArtists[id];
      albums[id] = Album(
        id: id,
        title: albumTitles[id],
        artists: owner != null
            ? _artistsOf(owner)
            : all.length > 1
                ? [Artist(name: 'Various artists'.i18n)]
                : all.values.toList(),
        tracks: list,
        image: image,
        type: AlbumType.ALBUM,
        library: true,
        releaseDate: first.year > 0 ? '${first.year}' : null,
      );
      for (final Track t in list) {
        t
          ..image = image
          ..album = Album(id: id, title: albumTitles[id], image: image);
      }
    }

    final Map<String, Artist> artists = {};
    final Map<String, List<Track>> artistTracks = {};
    for (final Track track in tracks.values) {
      for (final Artist artist in track.artists!) {
        // "Daft Punk" rather than "daft punk", when files do not agree
        final Artist known = artists[artist.id!] ??= artist;
        if (known.name == known.name!.toLowerCase()) {
          artists[artist.id!] = artist;
        }
        (artistTracks[artist.id!] ??= []).add(track);
      }
    }
    final Map<String, List<Album>> artistAlbums = {};
    for (final Album album in albums.values) {
      for (final String? id in {
        for (final Artist a in album.artists!) a.id,
        for (final Track t in album.tracks!) t.artists?.firstOrNull?.id,
      }) {
        if (id != null) (artistAlbums[id] ??= []).add(album);
      }
    }
    for (final MapEntry(key: id, value: artist) in artists.entries) {
      final List<Album> list = (artistAlbums[id] ?? [])
        ..sort((a, b) => (b.releaseDate ?? '').compareTo(a.releaseDate ?? ''));
      final List<Track> songs = artistTracks[id]!;
      artists[id] = Artist(
        id: id,
        name: artist.name,
        albums: list,
        topTracks: songs,
        image: _coverOf(files[songs.first.id]!, type: 'artist'),
        library: true,
      );
    }

    _files = files;
    _tracks = tracks;
    _albums = _sorted(albums, (a) => a.title);
    _artists = _sorted(artists, (a) => a.name);
    _folders = [
      for (final MapEntry(key: path, value: list) in folders.entries)
        PhoneFolder(path, list),
    ]..sort((a, b) => _byText(a.name, b.name));
    _index = null;
  }

  static Map<String, T> _sorted<T>(
      Map<String, T> items, String? Function(T item) name) {
    final List<(String, String, T)> list = [
      for (final MapEntry(key: id, value: item) in items.entries)
        (keyOf(name(item)), id, item),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return {for (final (_, String id, T item) in list) id: item};
  }

  // ---- Items ----

  /// Those copied last first.
  List<Album> recentAlbums({int count = 20}) {
    final List<Track> latest = tracks
      ..sort((a, b) => (b.addedDate ?? 0).compareTo(a.addedDate ?? 0));
    final Set<String> ids = {
      for (final Track t in latest)
        if (t.album?.id case final String id) id,
    };
    return [for (final String id in ids.take(count)) _albums[id]!];
  }

  /// Before the files are listed, what was saved is trusted.
  bool has(String? id) => _tracks.containsKey(id) || !_ready.isCompleted;

  Track? track(String id) => _tracks[id];
  Album? album(String id) => _albums[id];
  Artist? artist(String id) => _artists[id];

  /// Address that the player reads.
  String? uriOf(String? id) => _files[id]?.uri;

  /// "FLAC 912 kbps"
  String? qualityOf(String? id) {
    final PhoneMusicFile? file = _files[id];
    if (file == null) return null;
    final String format =
        p.extension(file.path).replaceFirst('.', '').toUpperCase();
    final int length = file.duration.inMilliseconds;
    return length == 0
        ? format
        : '$format ${(file.size * 8 / length).round()} kbps';
  }

  int countAvailable(Iterable<Track> tracks) =>
      tracks.where((t) => owns(t.id) && has(t.id)).length;

  // ---- What is read ----

  Future<void> setHidden(String folder, bool isHidden) async {
    isHidden ? _hiddenFolders.add(folder) : _hiddenFolders.remove(folder);
    await _build();
    notifyListeners();
    await _save();
  }

  Future<void> setHasShort(bool value) async {
    _hasShort = value;
    await _build();
    notifyListeners();
    await _save();
  }

  // ---- Search ----

  /// Best matches first.
  SearchResults search(String text, {int limit = 100}) {
    final String query = normalizeText(text);
    final _Index index = _index ??= _Index(
      tracks: [
        for (final Track t in _tracks.values)
          (
            normalizeText(t.title ?? ''),
            normalizeText('${t.artistString} ${t.album?.title ?? ''}'),
            t,
          ),
      ],
      albums: [
        for (final Album a in _albums.values)
          (normalizeText(a.title ?? ''), normalizeText(a.artistString ?? ''), a),
      ],
      artists: [
        for (final Artist a in _artists.values)
          (normalizeText(a.name ?? ''), '', a),
      ],
    );
    int best = 0;
    List<(int, T)> find<T>(List<(String, String, T)> entries) {
      final List<(int, T)> found = [
        for (final (String title, String context, T item) in entries)
          if (matchScore(query, title, context) case final int score
              when score > 0)
            (score, item),
      ]..sort((a, b) => b.$1.compareTo(a.$1));
      if (found.isNotEmpty && found.first.$1 > best) best = found.first.$1;
      return found;
    }

    final List<(int, Track)> tracks = find(index.tracks);
    final List<(int, Album)> albums = find(index.albums);
    final List<(int, Artist)> artists = find(index.artists);
    // Guesses for a typo only help when nothing has the words as typed
    List<T> keep<T>(List<(int, T)> found) => [
          for (final (int score, T item) in found.take(limit))
            if (score >= 35 || best < 35) item,
        ];
    return SearchResults(
      tracks: keep(tracks),
      albums: keep(albums),
      artists: keep(artists),
    );
  }
}

class _Index {
  const _Index({
    required this.tracks,
    required this.albums,
    required this.artists,
  });

  final List<(String, String, Track)> tracks;
  final List<(String, String, Album)> albums;
  final List<(String, String, Artist)> artists;
}
