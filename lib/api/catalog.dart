import 'dart:math';
import 'dart:ui' show Color, PlatformDispatcher;

import 'package:logging/logging.dart';

import '../exports/foreign_library.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/track_match.dart';
import '../utils/video_title.dart';
import 'cache.dart';
import 'clips.dart';
import 'definitions.dart';
import 'http_client.dart';
import 'innertube_pages.dart';
import 'library_finder.dart';
import 'listening.dart';
import 'made_lists.dart';
import 'music_links.dart';
import 'music_pages.dart';
import 'offline_mix.dart';
import 'other_versions.dart';
import 'page_cache.dart';
import 'phone_library.dart';
import 'podcasts.dart';
import 'ready_mixes.dart';
import 'spotify.dart';
import 'tastes.dart';
import 'track_finder.dart';
import 'user_library.dart';
import 'waiting.dart';
import 'youtube_music.dart';
import 'youtube_podcasts.dart';

String _language() =>
    (settings.locale ?? PlatformDispatcher.instance.locale).languageCode;

String _country() {
  final String? country =
      settings.country ?? PlatformDispatcher.instance.locale.countryCode;
  return country?.length == 2 ? country! : 'US';
}

final InnerTubePages _pages =
    InnerTubePages(language: _language, country: _country);

final Catalog catalog = Catalog(
  music: SteadyMusic(
    _pages,
    YouTubeMusic(httpClient, language: _language, country: _country),
  ),
  podcasts: Podcasts(
    httpClient,
    country: _country,
    language: _language,
    youtube: YouTubePodcasts(_pages.ask, language: _language),
  ),
);

/// Everything there is to listen to: music and podcasts from YouTube Music, and
/// podcasts from their own feeds. Nobody has to sign in, and nothing is sent about the user:
/// what is made for them is made here, from their own library.
class Catalog {
  Catalog({required this.music, required this.podcasts});

  final MusicPages music;
  final Podcasts podcasts;
  final Random _random = Random();

  // ---- Search ----

  /// A few results of each kind of music, the most relevant first.
  Future<SearchResults> search(String query) async {
    Object? failure;
    Future<List<T>> read<T>(Future<List<T>> request) =>
        request.then((items) => items, onError: (Object e) {
          failure ??= e;
          return <T>[];
        });
    final (List<Object> all, List<Object> songs) = await (
      read(music.search(query)),
      read(music.search(query, filter: MusicFilter.songs)),
    ).wait;
    if (all.isEmpty && songs.isEmpty && failure != null) throw failure!;
    // Songs before videos: same music, without the scenes in between
    final Map<String?, Track> tracks = {
      for (final Track t in preferSongs(enough: 1000, [
        ...songs.whereType<Track>().take(10),
        ...all.whereType<Track>(),
      ]))
        t.id: t,
    };
    final Object? best = all.firstOrNull ?? songs.firstOrNull;
    return SearchResults(
      bestResult: best is Track && isClip(best)
          ? songAmong(songs.whereType<Track>(), best) ?? Waiting.clip(best)
          : best,
      tracks: tracks.values.toList(),
      // The best result often comes twice
      albums: {for (final a in all.whereType<Album>()) a.id: a}.values.toList(),
      artists:
          {for (final a in all.whereType<Artist>()) a.id: a}.values.toList(),
      playlists:
          {for (final p in all.whereType<Playlist>()) p.id: p}.values.toList(),
    );
  }

  /// What was already answered is not asked again.
  final Map<String, SearchResults> _podcasts = {};

  /// Podcasts, and episodes of any of them.
  Future<SearchResults> searchPodcasts(String query) async {
    final SearchResults? known = _podcasts.remove(query);
    if (known != null) return _podcasts[query] = known;
    Object? failure;
    Future<List<T>> read<T>(Future<List<T>> request) =>
        request.then((items) => items, onError: (Object e) {
          failure ??= e;
          return <T>[];
        });
    final (List<Show> shows, List<ShowEpisode> episodes) = await (
      read(podcasts.search(query, limit: 10)),
      read(podcasts.searchEpisodes(query)),
    ).wait;
    final Map<String?, ImageDetails?> covers = {
      for (final Show show in shows) show.id: show.image,
    };
    // Rather than a frame of their video
    for (final ShowEpisode episode in episodes) {
      episode.image = covers[episode.show?.id] ?? episode.image;
    }
    final SearchResults results = SearchResults(shows: shows, episodes: episodes);
    if (failure == null) {
      _podcasts[query] = results;
      if (_podcasts.length > 12) _podcasts.remove(_podcasts.keys.first);
    } else if (results.empty) {
      throw failure!;
    }
    return results;
  }

  /// Every result of one kind.
  Future<List<T>> searchOnly<T extends Object>(
          String query, MusicFilter filter) async =>
      (await music.search(query, filter: filter)).whereType<T>().toList();

  /// Finds here what comes from another service.
  late final TrackFinder finder = TrackFinder(
    tracks: (query) async => [
      for (final Track t
          in await searchOnly<Track>(query, MusicFilter.songs))
        MusicMatch(
          id: t.id,
          title: t.title ?? '',
          artists: [for (final Artist a in t.artists ?? []) a.name ?? ''],
          duration: t.duration == Duration.zero ? null : t.duration,
          item: t,
        ),
    ],
    albums: (query) async => [
      for (final Album a
          in await searchOnly<Album>(query, MusicFilter.albums))
        MusicMatch(
          id: a.id,
          title: a.title ?? '',
          artists: [for (final Artist b in a.artists ?? []) b.name ?? ''],
          item: a,
        ),
    ],
  );

  /// The song that a music video was made for, or null.
  Future<Track?> songOf(Track video) async {
    for (final MusicMatch wanted in songsOfVideo(
      video.title ?? '',
      artists: [for (final Artist a in video.artists ?? []) ?a.name],
      duration: video.duration == Duration.zero ? null : video.duration,
    )) {
      final Set<String> queries = TrackFinder.queriesFor(wanted);
      if (queries.isEmpty) continue;
      final MusicMatch? song =
          bestMatch(wanted, await finder.tracks(queries.first));
      if (song?.item case final Track found) return found;
    }
    return null;
  }

  /// Other videos of the same recording, the most alike first.
  Future<List<Track>> othersOf(Track wanted) async {
    final String? query = TrackFinder.queriesFor(matchOf(wanted)).firstOrNull;
    if (query == null) return const [];
    final List<List<Track>> found = await Future.wait([
      searchOnly<Track>(query, MusicFilter.songs),
      searchOnly<Track>(query, MusicFilter.videos),
    ]);
    return sameRecordings(wanted, songs: found.first, videos: found.last);
  }

  // ---- Pages ----

  /// A track with all that is known about it.
  Future<Track> track(String id) async {
    final List<Track> list = await music.radio(id, limit: 1);
    return list.where((t) => t.id == id).firstOrNull ??
        (throw NoSuchTrack(id));
  }

  Future<Album> album(String id) => music.album(id);

  Future<Artist> artist(String id) async {
    final Artist artist = await music.artist(id);
    return artist..topTracks = asSongs(artist.topTracks);
  }

  static const int firstTracks = 100;

  Future<Playlist> playlist(String id, {int limit = firstTracks}) async {
    if (!isMix(id)) {
      final Playlist playlist = await music.playlist(id, limit: limit);
      return playlist..tracks = asSongs(playlist.tracks ?? const []);
    }
    final List<Track> tracks = preferSongs(await music.mix(id));
    return Playlist(id: id, tracks: tracks, trackCount: tracks.length);
  }

  /// With all its tracks: YouTube stops at 5000.
  Future<Playlist> wholePlaylist(String id) => playlist(id, limit: 5000);

  /// Lists that never end have no page of their own.
  static bool isMix(String? id) =>
      (id?.startsWith('RD') ?? false) &&
      !id!.startsWith('RDCLAK') &&
      !id.startsWith('RDTMAK');

  Future<List<Album>> discography(String artistId) =>
      music.discography(artistId);

  Future<List<Track>> songsOf(String artistId, {int limit = 100}) async =>
      asSongs(await music.songsOf(artistId, limit: limit));

  Stream<Show> show(String id, {Show? known}) =>
      podcasts.show(id, known: known);

  // ---- Home ----

  /// Never fails for one part of it. Empty when there is nothing at all.
  Future<HomePage> homePage() async {
    Future<List<PageSection>> read(Future<List<PageSection>> request) =>
        request.catchError((Object e) {
          Logger.root.info('A part of the home page is missing: $e');
          return <PageSection>[];
        });
    final (
      List<FlowMood> moods,
      List<PageSection> home,
      List<PageSection> explore,
    ) = await (
      _moods(),
      read(music.sections(BrowseTarget.home, pages: 2)),
      read(music.sections(BrowseTarget.explore)),
    ).wait;
    await listening.ready;
    final List<Mix> mixes = personalMixes();
    final List<Playlist> made = madeLists.available;
    return HomePage(
      flowSection: HomePageSection(
        title: 'Flow',
        type: HomePageSectionType.FLOW,
        layout: HomePageSectionLayout.ROW,
        items: [
          HomePageItem(
              type: HomePageItemType.FLOW,
              value: FlowMood(id: 'flow', title: 'Flow')),
          for (final FlowMood mood in moods)
            HomePageItem(type: HomePageItemType.FLOW, value: mood),
        ],
      ),
      mainSection: mixes.isEmpty
          ? null
          : HomePageSection(
              title: 'Mixes for you'.i18n,
              type: HomePageSectionType.MAIN,
              layout: HomePageSectionLayout.ROW,
              items: [
                for (final Mix mix in mixes)
                  HomePageItem(type: HomePageItemType.MIX, value: mix),
              ],
            ),
      sections: [
        // Empty when the network gave nothing: the home page tries again
        if (made.isNotEmpty && (home.isNotEmpty || explore.isNotEmpty))
          HomePageSection(
            title: 'Made for you'.i18n,
            layout: HomePageSectionLayout.ROW,
            items: [
              for (final Playlist list in made)
                HomePageItem(type: HomePageItemType.PLAYLIST, value: list),
            ],
          ),
        ..._sections([...home, ...explore]),
      ],
    );
  }

  Future<HomePage> page(String target) async => HomePage(
      sections: _sections(
          await music.sections(BrowseTarget.parse(target), pages: 3)));

  /// Moods and genres, then what is popular: to look around before a search.
  Future<List<HomePageSection>> explorePage() async => [
        ..._sections(await music.sections(BrowseTarget.moods)),
        ...await _popularShows(),
      ];

  Future<List<HomePageSection>> _popularShows() async {
    try {
      return [
        HomePageSection(
          title: 'Popular podcasts'.i18n,
          layout: HomePageSectionLayout.ROW,
          items: [
            for (final Show show in await podcasts.popular())
              HomePageItem(type: HomePageItemType.SHOW, value: show),
          ],
        ),
      ];
    } catch (e) {
      Logger.root.info('Popular podcasts not loaded: $e');
      return const [];
    }
  }

  static List<HomePageSection> _sections(List<PageSection> sections) {
    final Set<String> titles = {};
    return [
      for (final PageSection section in sections)
        // Without a title: shortcuts to the other sections
        if (section.title.isNotEmpty && titles.add(section.title))
          HomePageSection(
            title: section.title,
            type: HomePageSectionType.OTHER,
            // All of them on their own page, a row of them elsewhere
            layout: section.more == null && section.items.every((i) => i is Mood)
                ? HomePageSectionLayout.GRID
                : HomePageSectionLayout.ROW,
            pagePath: section.more?.toString(),
            hasMore: section.more != null,
            items: [
              for (final Object item in section.items) ?_homeItem(item),
            ],
          ),
    ];
  }

  static HomePageItem? _homeItem(Object item) => switch (item) {
        Track() => HomePageItem(
            type: HomePageItemType.TRACK, value: asSongs([item]).single),
        Album() => HomePageItem(type: HomePageItemType.ALBUM, value: item),
        Artist() => HomePageItem(type: HomePageItemType.ARTIST, value: item),
        Playlist() when isMix(item.id) => HomePageItem(
            type: HomePageItemType.MIX,
            value: Mix(
              id: item.id,
              title: item.title,
              subtitle: item.description,
              image: item.image,
            ),
          ),
        Playlist() =>
          HomePageItem(type: HomePageItemType.PLAYLIST, value: item),
        Mood() => HomePageItem(
            type: HomePageItemType.CHANNEL,
            value: Channel(
              id: '${item.target}',
              target: '${item.target}',
              title: item.title,
              backgroundColor: item.color == null ? null : Color(item.color!),
            ),
          ),
        _ => null,
      };

  // ---- Flow ----

  /// Moods that have a bubble next to Flow, by their English name on YouTube
  static const List<String> _bubbles = [
    'chill', 'energize', 'feel good', 'party', 'focus', 'romance', 'sad', //
    'workout', 'sleep', 'commute', 'gaming',
  ];

  Future<List<FlowMood>> _moods() async {
    try {
      // In English whatever the language of the app, to recognize them
      final List<PageSection> page =
          await music.sections(BrowseTarget.moods, language: 'en');
      final Map<String, Mood> known = {
        for (final PageSection section in page)
          for (final Mood mood in section.items.whereType<Mood>())
            mood.title.toLowerCase(): mood,
      };
      return [
        for (final String name in _bubbles)
          if (known[name] case final Mood mood)
            FlowMood(
              id: name,
              title: mood.title.i18n,
              target: '${mood.target}',
            ),
      ];
    } catch (e) {
      Logger.root.info('Moods not loaded: $e');
      return const [];
    }
  }

  /// Tracks that say what the user likes: loved ones, those played lately, and
  /// those played the most. Files of the phone are unknown to YouTube.
  List<Track> _tastes() {
    final int year = DateTime.now().year;
    final Map<String?, Track> tracks = {
      for (final Track t in [
        ...cache.history.reversed.take(150),
        for (final PlayedTrack t in listening.top(year: year, count: 150))
          t.toTrack(),
        ...userLibrary.lovedTracks.take(300),
        for (final PlayedTrack t in listening.top(count: 150)) t.toTrack(),
      ].map(waiting.now))
        if (t.id != null && !PhoneLibrary.owns(t.id) && !waiting.isMissing(t.id))
          t.id: t,
    };
    return tracks.values.toList();
  }

  /// Tracks to start from, chosen by taste. Those of another service are found
  /// first: a few of them, not the whole library.
  Future<List<Track>> seeds(int count) async {
    final List<Track> liked = _mixer().build(_tastes(), length: count * 2);
    final List<Track> found = [];
    Object? failure;
    for (final Track track in liked) {
      if (found.length == count) break;
      try {
        if (await waiting.findTrack(track) case final Track seed) {
          found.add(seed);
        }
      } catch (e) {
        failure = e;
        break;
      }
    }
    if (found.isEmpty && failure != null) throw failure;
    return found;
  }

  /// One mix for each of the favorite artists. Not the same ones every day, when
  /// there are enough of them.
  List<Mix> personalMixes({int count = 8}) {
    final Map<String, Track> byArtist = {};
    for (final Track track in _tastes()) {
      final String? name = track.artists?.firstOrNull?.name;
      if (name == null || name.isEmpty) continue;
      final Track? known = byArtist[artistKey(name)];
      // Better already found, and with a cover rather than a frame of a video
      if (known == null ||
          (Waiting.owns(known.id) && !Waiting.owns(track.id)) ||
          (isClip(known) && !isClip(track) && !Waiting.owns(track.id))) {
        byArtist[artistKey(name)] = track;
      }
    }
    final List<String> artists = [
      for (final String name
          in Tastes.now().favoriteArtists(count: count * 3))
        if (byArtist.containsKey(artistKey(name))) name,
    ];
    final DateTime today = DateTime.now();
    final Random random =
        Random(today.year * 10000 + today.month * 100 + today.day);
    // The first ones stay, the others take turns
    final List<String> chosen = [
      ...artists.take(count ~/ 2),
      ...artists.skip(count ~/ 2).toList()..shuffle(random),
    ];
    return [
      for (final String name in chosen.take(count))
        if (byArtist[artistKey(name)] case final Track seed)
          Mix(
            id: '$_radio${seed.id}',
            title: name,
            subtitle: 'Mix'.i18n,
            image: seed.image,
          ),
    ];
  }

  static const String _radio = 'RDAMVM';

  /// The track a mix starts from, when it still has to be found.
  static String? waitingSeedOf(String? mixId) {
    if (mixId == null || !mixId.startsWith(_radio)) return null;
    final String seed = mixId.substring(_radio.length);
    return Waiting.owns(seed) ? seed : null;
  }

  OfflineMix _mixer() => OfflineMix(
        isLoved: (t) => userLibrary.isLoved(LibraryKind.tracks, t.id),
        taste: Tastes.now().of,
        history: [for (final Track t in cache.history) t.id ?? ''],
        random: _random,
      );

  final ReadyMixes _ready =
      ReadyMixes(read: pageCache.read, write: pageCache.write);

  /// The next Flow. Made before it is asked for, its first track can get ready.
  List<Track>? _nextFlow;

  /// Gets Flow ready, and gives its first track. Not [isRefreshed]: with what is
  /// known, which asks for nothing most of the time.
  Future<Track?> prepareFlow({bool isRefreshed = true}) async {
    final String key = _poolOf(null);
    Future<List<Track>> ask() => _around(null);
    await _ready.prepare(key, ask, isRefreshed: isRefreshed);
    final List<Track> pool =
        await _ready.of(key, ask, isRefreshed: isRefreshed);
    return (_nextFlow = _flowOf(pool)).firstOrNull;
  }

  List<Track> _flowOf(List<Track> pool) => _mixer().build(pool, length: 60);

  Future<void> prepareMix(String id) => _ready.prepare(id, () => _mix(id));

  /// What the user likes can come later: from another service for instance.
  String _poolOf(FlowMood? mood) =>
      mood?.target ?? (_tastes().isEmpty ? 'trending' : 'tastes');

  /// An endless mix: around what the user likes, or in the [mood] they chose.
  /// [isMore] when it goes on, with other tracks.
  Future<List<Track>> flow({FlowMood? mood, bool isMore = false}) async {
    final List<Track>? next = _nextFlow;
    if (mood?.target != null || isMore || next == null) {
      return _flow(mood, isMore: isMore);
    }
    _nextFlow = null;
    return next;
  }

  Future<List<Track>> _flow(FlowMood? mood, {bool isMore = false}) async {
    final String key = _poolOf(mood);
    Future<List<Track>> ask() => _around(mood);
    return _flowOf(
        await (isMore ? _ready.more(key, ask) : _ready.of(key, ask)));
  }

  Future<List<Track>> _around(FlowMood? mood) async {
    final List<List<Track>> lists = mood?.target == null
        ? await _aroundTastes()
        : await _ofMood(BrowseTarget.parse(mood!.target!));
    final Map<String?, Track> pool = {
      for (final List<Track> list in lists)
        for (final Track t in list) t.id: t,
    };
    return preferSongs(pool.values, enough: 40);
  }

  Future<List<List<Track>>> _aroundTastes() async {
    final List<Track> seeds = await this.seeds(4);
    if (seeds.isEmpty) return _trending();
    final List<List<Track>> lists = await _all([
      for (final Track seed in seeds) () => music.radio(seed.id!, limit: 25),
    ]);
    // The ones that are liked, too, not only what is close to them
    return [...lists, seeds];
  }

  Future<List<List<Track>>> _trending() async =>
      _tracksOf(await music.sections(BrowseTarget.explore));

  Future<List<List<Track>>> _ofMood(BrowseTarget mood) async =>
      _tracksOf(await music.sections(mood));

  /// The tracks of a page, and of some of its playlists. The moods of YouTube
  /// Music are the same for everybody: the tastes of the user sort them later.
  Future<List<List<Track>>> _tracksOf(List<PageSection> page) async {
    final List<Track> tracks = [
      for (final PageSection section in page)
        ...section.items.whereType<Track>(),
    ];
    final List<Playlist> playlists = [
      for (final PageSection section in page)
        ...section.items.whereType<Playlist>(),
    ]..shuffle(_random);
    return [
      tracks,
      ...await _all([
        for (final Playlist list in playlists.take(4))
          () async => (await playlist(list.id!, limit: 50)).tracks ?? [],
      ]),
    ];
  }

  /// What works of several requests. Fails if none does.
  static Future<List<T>> _all<T extends Object>(
      List<Future<T> Function()> requests) async {
    Object? failure;
    final List<T?> answers = await Future.wait([
      for (final Future<T> Function() request in requests)
        request().then<T?>((value) => value, onError: (Object e) {
          failure ??= e;
          return null;
        }),
    ]);
    final List<T> found = answers.nonNulls.toList();
    if (found.isEmpty && failure != null) throw failure!;
    return found;
  }

  /// Tracks that go with one, itself first.
  Future<List<Track>> radio(String trackId) async {
    final List<Track> tracks = await music.radio(trackId);
    // The one that was asked for stays what it is
    final bool isFirst = tracks.firstOrNull?.id == trackId;
    return [
      if (isFirst) tracks.first,
      ...preferSongs(tracks.skip(isFirst ? 1 : 0)),
    ];
  }

  Future<List<Track>> mix(String id) => _ready.of(id, () => _mix(id));

  Future<List<Track>> _mix(String id) async {
    final String? seed = waitingSeedOf(id);
    if (seed == null) return preferSongs(await music.mix(id));
    final Object? found = await waiting.find(seed);
    return found is Track ? _mix('$_radio${found.id}') : const [];
  }

  /// Tracks of an artist and of those close to them.
  Future<List<Track>> artistMix(String artistId) async {
    final List<Track> songs =
        (await songsOf(artistId, limit: 30)).take(30).toList();
    if (songs.isEmpty) return const [];
    final List<List<Track>> around = await _all([
      for (final Track seed in (List.of(songs)..shuffle(_random)).take(2))
        () => music.radio(Waiting.videoOf(seed).id!, limit: 25),
    ]);
    final Map<String?, Track> pool = {
      for (final Track t in [...songs, ...around.expand((l) => l)]) t.id: t,
    };
    return _mixer().build(preferSongs(pool.values, enough: 40), length: 60);
  }

  // ---- Links ----

  /// What a link of YouTube leads to, or one of Spotify: finds the same track, or
  /// the same album, here.
  Future<MusicLink?> parseLink(String url) async {
    final MusicLink? own = readYouTubeLink(url) ?? readPodcastLink(url);
    if (own != null) return own;
    final List<String>? spotify =
        (await SpotifyScrapper.resolveUrl(url))?.split(':');
    if (spotify == null) return null;
    final (LinkType? type, String? id) = switch (spotify[1]) {
      'track' => (
          LinkType.TRACK,
          await SpotifyScrapper.convertTrack(spotify[2])
        ),
      'album' => (
          LinkType.ALBUM,
          await SpotifyScrapper.convertAlbum(spotify[2])
        ),
      _ => (null, null),
    };
    return id == null ? null : MusicLink(type: type, id: id);
  }
}
