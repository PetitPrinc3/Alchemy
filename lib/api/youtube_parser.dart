import '../utils/json_view.dart';
import 'definitions.dart';
import 'music_pages.dart';

/// Reads the answers of YouTube Music, those its own site is made of.
///
/// Nothing here depends on the language of the page: what an item is comes from
/// where it leads, never from its label.
///
/// The shape of these pages was learnt from two free projects that follow them
/// day after day: ytmusicapi (MIT) and NewPipe Extractor (GPL-3.0-or-later).
abstract final class YouTubeParser {
  static const String _row = 'musicResponsiveListItemRenderer';
  static const String _card = 'musicTwoRowItemRenderer';

  // ---- Text ----

  static String? _text(JsonView text) {
    final String joined =
        text['runs'].items.map((r) => r['text'].string ?? '').join();
    return joined.isNotEmpty ? joined : text['simpleText'].string;
  }

  static final RegExp _length = RegExp(r'^(?:\d+:)?\d{1,2}:\d{2}$');
  static final RegExp _year = RegExp(r'^(?:19|20)\d{2}$');
  static final RegExp _digit = RegExp(r'\d');
  static final RegExp _separator = RegExp(r'^\s*[•·,&]\s*$|^\s+\S{1,3}\s+$');

  static Duration? _duration(String? text) {
    final String plain = text?.trim() ?? '';
    if (!_length.hasMatch(plain)) return null;
    return Duration(
      seconds: plain.split(':').fold(0, (sum, p) => sum * 60 + int.parse(p)),
    );
  }

  // ---- Images ----

  /// The largest one: the others are the same, smaller.
  static ImageDetails? _image(JsonView thumbnails, {String type = 'cover'}) =>
      coverOf(thumbnails[-1]['url'].string, type: type);

  static JsonView _thumbnails(JsonView item) {
    for (final String path in const [
      'thumbnail.musicThumbnailRenderer.thumbnail.thumbnails',
      'thumbnailRenderer.musicThumbnailRenderer.thumbnail.thumbnails',
      'thumbnail.croppedSquareThumbnailRenderer.thumbnail.thumbnails',
      'foregroundThumbnail.musicThumbnailRenderer.thumbnail.thumbnails',
      'thumbnail.thumbnails',
    ]) {
      final JsonView found = item.at(path);
      if (found.exists) return found;
    }
    return const JsonView(null);
  }

  // ---- What an item is ----

  static JsonView _browse(JsonView item) =>
      item.at('navigationEndpoint.browseEndpoint');

  static bool _isAlbum(String? id) => id?.startsWith('MPRE') ?? false;

  static bool _isArtist(JsonView browse) {
    final String? id = browse['browseId'].string;
    if (id == null) return false;
    return id.startsWith('UC') ||
        id.startsWith('MPLA') ||
        browse
            .at('browseEndpointContextSupportedConfigs'
                '.browseEndpointContextMusicConfig.pageType')
            .value ==
            'MUSIC_PAGE_TYPE_ARTIST';
  }

  static String _artistId(String id) =>
      id.startsWith('MPLA') ? id.substring(4) : id;

  static String _playlistId(String id) =>
      id.startsWith('VL') ? id.substring(2) : id;

  static bool _isExplicit(JsonView badges) => badges
      .all('iconType')
      .any((icon) => icon.value == 'MUSIC_EXPLICIT_BADGE');

  /// Sorts out "Song • Artist & Artist • Album • 3:45", in any order.
  static _Details _details(Iterable<JsonView> runs) {
    final _Details out = _Details();
    final List<List<JsonView>> groups = [[]];
    for (final JsonView run in runs) {
      (run['text'].string ?? '').trim() == '•'
          ? groups.add([])
          : groups.last.add(run);
    }
    final List<String> unknown = [];
    for (final List<JsonView> group in groups) {
      if (group.isEmpty) continue;
      if (group.any((r) => _isArtist(_browse(r)))) {
        for (final (int i, JsonView run) in group.indexed) {
          final JsonView browse = _browse(run);
          final String name = run['text'].string?.trim() ?? '';
          // Not every artist has a page: those are only told by their place
          if (name.isEmpty || (!browse.exists && i.isOdd)) continue;
          if (!browse.exists && _separator.hasMatch(run['text'].string!)) {
            continue;
          }
          out.artists.add(Artist(
            id: _isArtist(browse) ? _artistId(browse['browseId'].string!) : null,
            name: name,
          ));
        }
        continue;
      }
      final JsonView only = group.first;
      final String? target = _browse(only)['browseId'].string;
      final String text = group.map((r) => r['text'].string ?? '').join().trim();
      if (_isAlbum(target)) {
        out.album = Album(id: target, title: text);
      } else if (_duration(text) case final Duration length) {
        out.duration = length;
      } else if (_year.hasMatch(text)) {
        out.year = text;
      } else if (text.isNotEmpty) {
        unknown.add(text);
      }
    }
    if (out.artists.isEmpty) {
      // "Song • Someone" or "Someone • 12M views": neither is a link
      final List<String> names = [
        for (final (int i, String text) in unknown.indexed)
          if (i == 0 || !text.startsWith(_digit)) text,
      ];
      if (names.isNotEmpty) {
        final String name = names.length > 1 ? names[1] : names.first;
        out.loose = name;
      }
    }
    out.others = unknown;
    return out;
  }

  // ---- Rows and cards ----

  /// A track in a list: search, playlist, album, charts.
  static Track? track(JsonView row, {Album? album, List<Artist>? artists}) {
    if (row['musicItemRendererDisplayPolicy'].value ==
        'MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT') {
      return null;
    }
    List<JsonView> column(int i) => row['flexColumns'][i]
            ['musicResponsiveListItemFlexColumnRenderer']['text']['runs']
        .items
        .toList();
    final List<JsonView> title = column(0);
    final JsonView play = row.at('overlay.musicItemThumbnailOverlayRenderer'
        '.content.musicPlayButtonRenderer.playNavigationEndpoint');
    final String? id = row.at('playlistItemData.videoId').string ??
        play.at('watchEndpoint.videoId').string ??
        title.firstOrNull?.at('navigationEndpoint.watchEndpoint.videoId').string;
    if (id == null || title.isEmpty) return null;

    final int columns = row['flexColumns'].items.length;
    final _Details about = _details([
      for (int i = 1; i < columns; i++) ...[
        if (i > 1) const JsonView({'text': '•'}),
        ...column(i),
      ],
    ]);
    final JsonView fixed = row['fixedColumns'][0]
        ['musicResponsiveListItemFixedColumnRenderer']['text'];
    return _track(
      id: id,
      title: title.map((r) => r['text'].string ?? '').join(),
      about: about,
      duration: _duration(_text(fixed)),
      image: _image(_thumbnails(row)),
      isExplicit: _isExplicit(row['badges']),
      number: row.at('index.runs.0.text').number,
      album: album,
      artists: artists,
    );
  }

  static Track _track({
    required String id,
    required String title,
    required _Details about,
    Duration? duration,
    ImageDetails? image,
    bool isExplicit = false,
    int? number,
    Album? album,
    List<Artist>? artists,
  }) {
    final Album? from = album ?? about.album;
    final ImageDetails? cover = album?.image ?? image;
    return Track(
      id: id,
      title: title,
      duration: duration ?? about.duration ?? Duration.zero,
      artists: about.artists.isNotEmpty
          ? about.artists
          : artists ??
              [if (about.loose != null) Artist(name: about.loose)],
      album: Album(id: from?.id, title: from?.title ?? '', image: cover),
      image: cover,
      explicit: isExplicit,
      trackNumber: number,
      diskNumber: 1,
    );
  }

  /// An album, artist or playlist in a list of results.
  static Object? _rowItem(JsonView row) {
    final JsonView browse = _browse(row);
    final String? id = browse['browseId'].string;
    if (id == null) return track(row);
    String? text(int i) => _text(row['flexColumns'][i]
        ['musicResponsiveListItemFlexColumnRenderer']['text']);
    return _item(
      id: id,
      browse: browse,
      title: text(0),
      about: _details(row['flexColumns'][1]
              ['musicResponsiveListItemFlexColumnRenderer']['text']['runs']
          .items),
      thumbnails: _thumbnails(row),
    );
  }

  /// One of the large pictures side by side: album, artist, playlist or track.
  static Object? _cardItem(JsonView card) {
    final JsonView title = card['title']['runs'][0];
    final JsonView browse =
        _browse(title).exists ? _browse(title) : _browse(card);
    final String? id = browse['browseId'].string;
    final _Details about = _details(card['subtitle']['runs'].items);
    if (id != null) {
      return _item(
        id: id,
        browse: browse,
        title: _text(card['title']),
        about: about,
        thumbnails: _thumbnails(card),
      );
    }
    final JsonView go = card['navigationEndpoint'];
    if (go.at('watchEndpoint.videoId').string case final String video) {
      return _track(
        id: video,
        title: _text(card['title']) ?? '',
        about: about,
        image: _image(_thumbnails(card)),
        isExplicit: _isExplicit(card['subtitleBadges']),
      );
    }
    if (go.at('watchPlaylistEndpoint.playlistId').string case final String mix) {
      return Playlist(
        id: mix,
        title: _text(card['title']),
        image: _image(_thumbnails(card)),
        description: _text(card['subtitle']),
      );
    }
    return null;
  }

  static Object? _item({
    required String id,
    required JsonView browse,
    required String? title,
    required _Details about,
    required JsonView thumbnails,
  }) {
    if (title == null) return null;
    if (_isAlbum(id)) {
      return Album(
        id: id,
        title: title,
        artists: about.artists.isNotEmpty
            ? about.artists
            : [
                if (about.others.length > 1) Artist(name: about.others[1]),
              ],
        image: _image(thumbnails),
        releaseDate: about.year,
      );
    }
    if (_isArtist(browse)) {
      return Artist(
        id: _artistId(id),
        name: title,
        image: _image(thumbnails, type: 'artist'),
        fans: readCount(about.others.where((t) => t.contains(_digit)).firstOrNull),
        radio: true,
      );
    }
    if (id.startsWith('VL')) {
      final String? count =
          about.others.where((t) => t.startsWith(_digit)).lastOrNull;
      return Playlist(
        id: _playlistId(id),
        title: title,
        image: _image(thumbnails, type: 'playlist'),
        // "12M views" is not a number of tracks
        trackCount: count != null && !RegExp(r'\d\s?[kKmMbB]\b').hasMatch(count)
            ? readCount(count)
            : null,
        user: about.artists.isNotEmpty
            ? User(id: about.artists.first.id, name: about.artists.first.name)
            : about.loose == null
                ? null
                : User(name: about.loose),
      );
    }
    return null;
  }

  static Object? _any(JsonView item) => item[_row].exists
      ? _rowItem(item[_row])
      : item[_card].exists
          ? _cardItem(item[_card])
          : null;

  static List<T> _list<T>(JsonView items) =>
      items.items.map(_any).whereType<T>().toList();

  // ---- Pages ----

  static JsonView _sections(JsonView page) {
    for (final String path in const [
      'contents.singleColumnBrowseResultsRenderer.tabs.0.tabRenderer.content.sectionListRenderer',
      'contents.twoColumnBrowseResultsRenderer.tabs.0.tabRenderer.content.sectionListRenderer',
      'contents.tabbedSearchResultsRenderer.tabs.0.tabRenderer.content.sectionListRenderer',
      'contents.sectionListRenderer',
      'continuationContents.sectionListContinuation',
    ]) {
      final JsonView found = page.at(path);
      if (found.exists) return found;
    }
    return const JsonView(null);
  }

  /// Every result of a search, most relevant first.
  static List<Object> results(JsonView page) {
    final List<Object> found = [];
    for (final JsonView section in _sections(page)['contents'].items) {
      final JsonView best = section['musicCardShelfRenderer'];
      if (best.exists) {
        if (_topResult(best) case final Object item) found.add(item);
      }
      for (final String shelf in const [
        'musicCardShelfRenderer',
        'musicShelfRenderer',
        'itemSectionRenderer',
      ]) {
        found.addAll(_list<Object>(section[shelf]['contents']));
      }
    }
    return found;
  }

  static Object? _topResult(JsonView card) {
    final JsonView title = card['title']['runs'][0];
    final _Details about = _details(card['subtitle']['runs'].items);
    final JsonView browse = _browse(title);
    if (browse['browseId'].string case final String id) {
      return _item(
        id: id,
        browse: browse,
        title: _text(card['title']),
        about: about,
        thumbnails: _thumbnails(card),
      );
    }
    final String? video =
        title.at('navigationEndpoint.watchEndpoint.videoId').string ??
            card.at('onTap.watchEndpoint.videoId').string;
    return video == null
        ? null
        : _track(
            id: video,
            title: _text(card['title']) ?? '',
            about: about,
            image: _image(_thumbnails(card)),
          );
  }

  static List<String> suggestions(JsonView page) => [
        for (final JsonView s in page.all('searchSuggestionRenderer'))
          if (s.at('navigationEndpoint.searchEndpoint.query').string
              case final String query)
            query,
      ];

  static Album? album(JsonView page, String id) {
    final JsonView header = _header(page);
    if (!header.exists) return null;
    final _Details about = _details([
      ...header['straplineTextOne']['runs'].items,
      const JsonView({'text': '•'}),
      ...header['subtitle']['runs'].items,
    ]);
    final Album album = Album(
      id: id,
      title: _text(header['title']),
      artists: about.artists.isNotEmpty
          ? about.artists
          : [
              if (_text(header['straplineTextOne']) case final String name)
                Artist(name: name),
            ],
      image: _image(_thumbnails(header)),
      releaseDate: about.year,
    );
    album.tracks = _tracks(_shelf(page)['contents'],
        album: Album(id: id, title: album.title, image: album.image),
        artists: album.artists);
    for (final (int i, Track t) in album.tracks!.indexed) {
      t.trackNumber ??= i + 1;
    }
    album.type = albumTypeFor(album.tracks!.length);
    return album;
  }

  static List<Track> _tracks(JsonView rows,
          {Album? album, List<Artist>? artists}) =>
      [
        for (final JsonView row in rows.items)
          if (row[_row].exists)
            if (track(row[_row], album: album, artists: artists)
                case final Track t)
              t,
      ];

  static JsonView _header(JsonView page) {
    for (final String name in const [
      'musicResponsiveHeaderRenderer',
      'musicDetailHeaderRenderer',
    ]) {
      final JsonView found = page.all(name).firstOrNull ?? const JsonView(null);
      if (found.exists) return found;
    }
    return const JsonView(null);
  }

  /// The list of tracks of an album or a playlist.
  static JsonView _shelf(JsonView page) {
    final JsonView two = page.at('contents.twoColumnBrowseResultsRenderer'
        '.secondaryContents.sectionListRenderer.contents');
    for (final JsonView sections in [two, _sections(page)['contents']]) {
      for (final String name in const [
        'musicPlaylistShelfRenderer',
        'musicShelfRenderer',
      ]) {
        final JsonView found = sections.first(name);
        if (found.exists) return found;
      }
    }
    return const JsonView(null);
  }

  static Playlist? playlist(JsonView page, String id) {
    final JsonView header = _header(page);
    final JsonView shelf = _shelf(page);
    if (!header.exists && !shelf.exists) return null;
    final List<Track> tracks = _tracks(shelf['contents']);
    // "Someone", in a stack of pictures or as plain text
    final String? author = header
            .at('facepile.avatarStackViewModel.text.content')
            .string ??
        _text(header['straplineTextOne']);
    // "1.2M views • 84 songs • 5 hours"
    final int? count = readTrackCount(
        header['secondSubtitle']['runs'].items.map((r) => r['text'].string ?? ''),
        tracks.length);
    return Playlist(
      id: id,
      title: _text(header['title']) ?? tracks.firstOrNull?.album?.title,
      description: _text(header
              .at('description.musicDescriptionShelfRenderer.description')) ??
          _text(header['description']),
      image: _image(_thumbnails(header), type: 'playlist') ??
          tracks.firstOrNull?.image,
      user: author == null ? null : User(name: author),
      tracks: tracks,
      trackCount: next(page) == null ? tracks.length : count ?? tracks.length,
      duration: tracks.fold<Duration>(
          Duration.zero, (sum, t) => sum + t.duration),
    );
  }

  /// What asks for the rest of a list, or null if it is complete.
  static Continuation? next(JsonView page) {
    final JsonView appended = page.at('onResponseReceivedActions.0'
        '.appendContinuationItemsAction.continuationItems');
    final JsonView contents =
        appended.exists ? appended : _shelf(page)['contents'];
    final JsonView last = contents[-1]['continuationItemRenderer'];
    for (final JsonView command in last.all('continuationCommand')) {
      if (command['token'].string case final String token) {
        return Continuation(token, isInBody: true);
      }
    }
    for (final JsonView holder in [
      _shelf(page),
      page.at('continuationContents.musicPlaylistShelfContinuation'),
      page.at('continuationContents.musicShelfContinuation'),
      page.at('continuationContents.playlistPanelContinuation'),
      page.at('continuationContents.gridContinuation'),
      _panel(page),
      _sections(page),
    ]) {
      final JsonView data = holder['continuations'][0];
      for (final String kind in const [
        'nextContinuationData',
        'nextRadioContinuationData',
      ]) {
        if (data[kind]['continuation'].string case final String token) {
          return Continuation(token);
        }
      }
    }
    return null;
  }

  /// The tracks of a page that continues another one.
  static List<Track> moreTracks(JsonView page) {
    for (final String path in const [
      'onResponseReceivedActions.0.appendContinuationItemsAction.continuationItems',
      'continuationContents.musicPlaylistShelfContinuation.contents',
      'continuationContents.musicShelfContinuation.contents',
    ]) {
      final JsonView rows = page.at(path);
      if (rows.exists) return _tracks(rows);
    }
    return _panelTracks(
        page.at('continuationContents.playlistPanelContinuation.contents'));
  }

  static Artist? artist(JsonView page, String id) {
    JsonView header = const JsonView(null);
    for (final String name in const [
      'musicImmersiveHeaderRenderer',
      'musicVisualHeaderRenderer',
      'musicResponsiveHeaderRenderer',
      'musicHeaderRenderer',
    ]) {
      header = page['header'][name].exists
          ? page['header'][name]
          : page.all(name).firstOrNull ?? const JsonView(null);
      if (header.exists) break;
    }
    if (!header.exists) return null;
    final String? about = _text(
        header.at('description')['runs'].exists
            ? header['description']
            : page
                    .all('musicDescriptionShelfRenderer')
                    .firstOrNull?['description'] ??
                const JsonView(null));
    final Artist artist = Artist(
      id: _artistId(id),
      name: _text(header['title']),
      image: _image(_thumbnails(header), type: 'artist'),
      fans: readCount(_text(header.at(
          'subscriptionButton.subscribeButtonRenderer.subscriberCountText'))),
      biography: about == null ? null : Bio(summary: about, full: about),
      radio: true,
      albums: [],
      topTracks: [],
      relatedArtists: [],
      playlists: [],
      featuredIn: [],
    );
    for (final JsonView section in _sections(page)['contents'].items) {
      final JsonView shelf = section['musicShelfRenderer'];
      if (shelf.exists && artist.topTracks.isEmpty) {
        artist.topTracks = _tracks(shelf['contents']);
        continue;
      }
      final JsonView carousel = section['musicCarouselShelfRenderer'];
      final int known = artist.albums.length;
      for (final Object item in _list<Object>(carousel['contents'])) {
        switch (item) {
          case Album():
            if (!artist.albums.any((a) => a.id == item.id)) {
              // Albums come first, then singles and EPs
              item.type = known == 0 ? AlbumType.ALBUM : AlbumType.SINGLE;
              if (item.artists?.isEmpty ?? true) {
                item.artists = [Artist(id: artist.id, name: artist.name)];
              }
              artist.albums.add(item);
            }
          case Artist():
            artist.relatedArtists!.add(item);
          case Playlist():
            artist.playlists!.add(item);
          default:
        }
      }
    }
    return artist;
  }

  /// Pages with the rest of the albums of an artist: albums, then singles.
  static List<BrowseTarget> albumPages(JsonView page) => [
        for (final JsonView section in _sections(page)['contents'].items)
          if (_list<Album>(section['musicCarouselShelfRenderer']['contents'])
              .isNotEmpty)
            if (_more(section['musicCarouselShelfRenderer'])
                case final BrowseTarget target)
              target,
      ];

  /// The playlist that holds all the songs of an artist.
  static String? songsPage(JsonView page) {
    for (final JsonView section in _sections(page)['contents'].items) {
      final JsonView shelf = section['musicShelfRenderer'];
      if (!shelf.exists) continue;
      final String? id = _browse(shelf['title']['runs'][0])['browseId'].string ??
          _browse(shelf['bottomEndpoint'].exists
                  ? JsonView({'navigationEndpoint': shelf['bottomEndpoint'].value})
                  : const JsonView(null))['browseId']
              .string;
      if (id != null && id.startsWith('VL')) return _playlistId(id);
    }
    return null;
  }

  static BrowseTarget? _more(JsonView carousel) {
    final JsonView header =
        carousel.at('header.musicCarouselShelfBasicHeaderRenderer');
    for (final JsonView browse in [
      _browse(header['title']['runs'][0]),
      _browse(header.at('moreContentButton.buttonRenderer')),
    ]) {
      if (browse['browseId'].string case final String id) {
        return BrowseTarget(id, browse['params'].string);
      }
    }
    return null;
  }

  /// Albums of a grid, or of any other list.
  static List<Album> albums(JsonView page) => [
        for (final JsonView items in [
          ...page.all('gridRenderer').map((g) => g['items']),
          ...page.all('gridContinuation').map((g) => g['items']),
          ...page.all('musicCarouselShelfRenderer').map((c) => c['contents']),
        ])
          ..._list<Album>(items),
      ];

  /// The rows of a page made to look around: home, new releases, a mood.
  static List<PageSection> sections(JsonView page) {
    final List<PageSection> out = [];
    for (final JsonView section in _sections(page)['contents'].items) {
      final JsonView carousel = section['musicCarouselShelfRenderer'];
      final JsonView grid = section['gridRenderer'];
      final JsonView shelf = section['musicShelfRenderer'];
      final JsonView header = carousel.exists
          ? carousel.at('header.musicCarouselShelfBasicHeaderRenderer')
          : grid.at('header.gridHeaderRenderer');
      final JsonView items = carousel.exists
          ? carousel['contents']
          : grid.exists
              ? grid['items']
              : shelf['contents'];
      final List<Object> found = [
        ..._list<Object>(items),
        for (final JsonView item in items.items)
          if (_mood(item['musicNavigationButtonRenderer'])
              case final Mood mood)
            mood,
      ];
      if (found.isEmpty) continue;
      out.add(PageSection(
        _text(header['title']) ?? _text(shelf['title']) ?? '',
        found,
        more: carousel.exists ? _more(carousel) : null,
      ));
    }
    return out;
  }

  static Mood? _mood(JsonView button) {
    final String? title = _text(button['buttonText']);
    final JsonView browse = button.at('clickCommand.browseEndpoint');
    final String? id = browse['browseId'].string;
    if (title == null || id == null) return null;
    return Mood(
      title,
      BrowseTarget(id, browse['params'].string),
      color: button.at('solid.leftStripeColor').number,
    );
  }

  // ---- Radio ----

  static JsonView _panel(JsonView page) => page.at('contents'
      '.singleColumnMusicWatchNextResultsRenderer.tabbedRenderer'
      '.watchNextTabbedResultsRenderer.tabs.0.tabRenderer.content'
      '.musicQueueRenderer.content.playlistPanelRenderer');

  /// The tracks that follow another one, itself included.
  static List<Track> radio(JsonView page) =>
      _panelTracks(_panel(page)['contents']);

  static List<Track> _panelTracks(JsonView rows) {
    final List<Track> out = [];
    for (JsonView row in rows.items) {
      if (row['playlistPanelVideoWrapperRenderer'].exists) {
        row = row.at('playlistPanelVideoWrapperRenderer.primaryRenderer');
      }
      final JsonView data = row['playlistPanelVideoRenderer'];
      final String? id = data['videoId'].string;
      if (id == null || data['unplayableText'].exists) continue;
      out.add(_track(
        id: id,
        title: _text(data['title']) ?? '',
        about: _details(data['longBylineText']['runs'].items),
        duration: _duration(_text(data['lengthText'])),
        image: _image(data.at('thumbnail.thumbnails')),
        isExplicit: _isExplicit(data['badges']),
      ));
    }
    return out;
  }
}

class _Details {
  final List<Artist> artists = [];
  Album? album;
  Duration? duration;
  String? year;

  /// An artist without a page
  String? loose;
  List<String> others = const [];
}

/// Asks for the rest of a list.
class Continuation {
  const Continuation(this.token, {this.isInBody = false});

  final String token;

  /// Newer pages take it with the question, older ones in the address
  final bool isInBody;
}
