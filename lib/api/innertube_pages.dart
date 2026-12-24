import 'dart:async';

import 'package:alchemy_music/alchemy_music.dart';
import 'package:http/http.dart' as http;

import '../utils/json_view.dart';
import '../utils/network.dart';
import 'definitions.dart';
import 'http_client.dart';
import 'music_pages.dart';

/// Asks for one page, as in [InnerTubeX.ask].
typedef PageRequest = Future<Object> Function(
    String page, Map<String, Object?> about);

/// The pages of YouTube Music, as InnerTubeX reads them: the library that
/// Metrolist and other apps keep up to date.
class InnerTubePages implements MusicPages {
  InnerTubePages({
    required this.language,
    required this.country,
    PageRequest? request,
  }) : _request = request ?? InnerTubeX.ask<Object>;

  final String Function() language;
  final String Function() country;
  final PageRequest _request;

  Future<JsonView> _ask(String page, Map<String, Object?> about,
      {String? language}) async {
    if (isRequestBlocked?.call() ?? false) throw const OfflineException();
    try {
      return JsonView(await _request(page, {
        'language': language ?? this.language(),
        'country': country(),
        ...about,
      }));
    } on MusicPageException catch (e) {
      if (e.failure == MusicFailure.network) {
        onRequestFailed?.call();
        throw http.ClientException('$e');
      }
      throw YouTubeException('$e');
    }
  }

  // ---- Items ----

  static List<Artist> _artists(JsonView names) => [
        for (final JsonView name in names.items)
          Artist(id: name['id'].string, name: name['title'].string),
      ];

  static Track _track(JsonView song, {Album? album}) {
    final JsonView from = song['album'];
    final ImageDetails? cover = album?.image ?? coverOf(song['image'].string);
    return Track(
      id: song['id'].string,
      title: song['title'].string,
      duration: Duration(seconds: song['seconds'].number ?? 0),
      artists: _artists(song['artists']),
      album: Album(
        id: album?.id ?? from['id'].string,
        title: album?.title ?? from['title'].string ?? '',
        image: cover,
      ),
      image: cover,
      explicit: song['explicit'].value == true,
      diskNumber: 1,
    );
  }

  static List<Track> _tracks(JsonView songs, {Album? album}) => [
        for (final JsonView song in songs.items)
          if (song['type'].value == 'song') _track(song, album: album),
      ];

  static Album _album(JsonView album) => Album(
        id: album['id'].string,
        title: album['title'].string,
        artists: _artists(album['artists']),
        image: coverOf(album['image'].string),
        releaseDate: album['year'].number?.toString(),
      );

  static final RegExp _digit = RegExp(r'\d');

  static List<String> _parts(String? text) =>
      [for (final String part in (text ?? '').split('•')) part.trim()];

  static Artist _artist(JsonView artist) => Artist(
        id: artist['id'].string,
        name: artist['title'].string,
        image: coverOf(artist['image'].string, type: 'artist'),
        // "Artist • 12.5M monthly audience"
        fans: readCount(_parts(artist['subtitle'].string)
            .where((part) => part.contains(_digit))
            .firstOrNull),
        radio: true,
      );

  static Playlist _playlist(JsonView playlist) {
    final String? author = playlist['author'].string;
    return Playlist(
      id: playlist['id'].string,
      title: playlist['title'].string,
      image: coverOf(playlist['image'].string, type: 'playlist'),
      user: author == null ? null : User(name: author),
    );
  }

  static Object? _item(JsonView item) => switch (item['type'].value) {
        'song' => _track(item),
        'album' => _album(item),
        'artist' => _artist(item),
        'playlist' => _playlist(item),
        'link' => Mood(
            item['title'].string ?? '',
            BrowseTarget(item['id'].string ?? '', item['params'].string),
            color: item['color'].number,
          ),
        _ => null,
      };

  static BrowseTarget? _more(JsonView section) {
    final String? id = section['more']['id'].string;
    return id == null
        ? null
        : BrowseTarget(id, section['more']['params'].string);
  }

  static List<T> _all<T>(JsonView items) =>
      items.items.map(_item).whereType<T>().toList();

  // ---- Search ----

  @override
  void forgetVisitor() => unawaited(InnerTubeX.forgetVisitor());

  @override
  Future<List<Object>> search(String query, {MusicFilter? filter}) async {
    final JsonView found =
        await _ask('search', {'query': query, 'filter': filter?.name});
    return [
      for (final Object item in _all<Object>(found))
        // Among everything, the artist of a song is not always told
        if (item is! Mood && !(item is Track && item.artists!.isEmpty)) item,
    ];
  }

  @override
  Future<List<String>> suggestions(String query) async => [
        for (final JsonView text
            in (await _ask('suggestions', {'query': query})).items)
          ?text.string,
      ];

  // ---- Pages ----

  @override
  Future<Album> album(String id) async {
    final JsonView page = await _ask('album', {'id': id});
    final Album album = _album(page);
    album.tracks = _tracks(page['songs'],
        album: Album(id: id, title: album.title, image: album.image));
    for (final (int i, Track track) in album.tracks!.indexed) {
      track.trackNumber = i + 1;
    }
    album.type = albumTypeFor(album.tracks!.length);
    return album;
  }

  @override
  Future<Playlist> playlist(String id, {int limit = 100}) async {
    final JsonView page = await _ask('playlist', {'id': id, 'limit': limit});
    final List<Track> tracks = _tracks(page['songs']);
    return _playlist(page)
      ..id = id
      ..description = page['description'].string
      ..image ??= tracks.firstOrNull?.image
      ..tracks = tracks
      ..trackCount = page['isWhole'].value == true
          ? tracks.length
          : readTrackCount(_parts(page['count'].string), tracks.length) ??
              tracks.length
      ..duration =
          tracks.fold<Duration>(Duration.zero, (sum, t) => sum + t.duration);
  }

  /// The section with the songs of an artist: the first that leads to all of
  /// them. A new video can come before.
  static JsonView _songs(JsonView page) {
    JsonView? first;
    for (final JsonView section in page['sections'].items) {
      if (section['items'][0]['type'].value != 'song') continue;
      if (_more(section)?.id.startsWith('VL') ?? false) return section;
      if (section['title'].string != null) first ??= section;
    }
    return first ?? const JsonView(null);
  }

  /// Albums, then singles and EPs.
  static List<JsonView> _releases(JsonView page) => [
        for (final JsonView section in page['sections'].items)
          if (section['items'][0]['type'].value == 'album') section,
      ];

  static List<Album> _albums(JsonView section, AlbumType type, Artist by) => [
        for (final Album album in _all<Album>(section['items']))
          album
            ..type = type
            ..artists = album.artists!.isEmpty
                ? [Artist(id: by.id, name: by.name)]
                : album.artists,
      ];

  static AlbumType _typeAt(int section) =>
      section == 0 ? AlbumType.ALBUM : AlbumType.SINGLE;

  @override
  Future<Artist> artist(String id) async {
    final JsonView page = await _ask('artist', {'id': id});
    final String? about = page['description'].string;
    final Artist artist = _artist(page)
      ..fans = readCount(page['fans'].string)
      ..biography = about == null ? null : Bio(summary: about, full: about)
      ..topTracks = _tracks(_songs(page)['items'])
      ..relatedArtists = []
      ..playlists = []
      ..featuredIn = [];
    final Map<String?, Album> albums = {
      for (final (int i, JsonView section) in _releases(page).indexed)
        for (final Album album in _albums(section, _typeAt(i), artist))
          album.id: album,
    };
    artist.albums = albums.values.toList();
    for (final JsonView section in page['sections'].items) {
      artist.relatedArtists!.addAll(_all<Artist>(section['items']));
      artist.playlists!.addAll(_all<Playlist>(section['items']));
    }
    return artist;
  }

  @override
  Future<List<Album>> discography(String artistId) async {
    final JsonView page = await _ask('artist', {'id': artistId});
    final Artist by = _artist(page);
    final Map<String?, Album> albums = {};
    for (final (int i, JsonView section) in _releases(page).indexed) {
      final BrowseTarget? more = _more(section);
      final List<JsonView> sections = more == null
          ? [section]
          : [
              section,
              ...(await _ask('sections', {
                'id': more.id,
                'params': more.params,
                'whole': true,
              }))
                  .items,
            ];
      for (final JsonView part in sections) {
        for (final Album album in _albums(part, _typeAt(i), by)) {
          albums.putIfAbsent(album.id, () => album);
        }
      }
    }
    return albums.values.toList()
      ..sort((a, b) => (b.releaseDate ?? '').compareTo(a.releaseDate ?? ''));
  }

  @override
  Future<List<Track>> songsOf(String artistId, {int limit = 100}) async {
    final JsonView songs = _songs(await _ask('artist', {'id': artistId}));
    final String? list = _more(songs)?.id;
    return list != null && list.startsWith('VL')
        ? (await playlist(list.substring(2), limit: limit)).tracks!
        : _tracks(songs['items']);
  }

  @override
  Future<List<PageSection>> sections(BrowseTarget target,
      {int pages = 1, String? language}) async {
    final JsonView page = await _ask(
      'sections',
      {'id': target.id, 'params': target.params, 'pages': pages},
      language: language,
    );
    return [
      for (final JsonView section in page.items)
        if (_all<Object>(section['items']) case final List<Object> items
            when items.isNotEmpty)
          PageSection(section['title'].string ?? '', items,
              more: _more(section)),
    ];
  }

  // ---- Radio ----

  @override
  Future<List<Track>> radio(String trackId, {int limit = 50}) async =>
      _tracks(await _ask('queue', {'track': trackId, 'limit': limit}));

  @override
  Future<List<Track>> mix(String playlistId, {int limit = 50}) async =>
      _tracks(await _ask('queue', {'playlist': playlistId, 'limit': limit}));
}
