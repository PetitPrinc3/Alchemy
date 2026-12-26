import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../utils/cover_url.dart';
import '../utils/project.dart';
import '../utils/rss_feed.dart';
import '../utils/text_search.dart';
import 'definitions.dart';
import 'podcast_news.dart';
import 'youtube_podcasts.dart';

/// The directory knows this podcast, not where its episodes are: some publishers
/// hide their feed from the other apps.
class HiddenFeed implements Exception {
  const HiddenFeed(this.show);

  final Show show;

  @override
  String toString() => 'The feed of ${show.name} is hidden';
}

/// Podcasts of YouTube Music, and those of any feed. Apple's public directory
/// makes up for YouTube when it does not answer, or does not have one. None of
/// them needs a key.
class Podcasts {
  const Podcasts(
    this._client, {
    required this.country,
    this.language = _english,
    this.youtube,
  });

  final http.Client _client;
  final String Function() country;
  final String Function() language;
  final YouTubePodcasts? youtube;

  static String _english() => 'en';

  static const String _prefix = 'pod_';
  static bool owns(String? id) => id?.startsWith(_prefix) ?? false;

  Future<Object?> _get(Uri address) async {
    final http.Response response = await _client.get(address);
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}', address);
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  static ImageDetails? _image(String? url) => url == null
      ? null
      : ImageDetails(
          fullUrl: CoverUrl.sized(url, 1000),
          thumbUrl: CoverUrl.sized(url, 180),
          type: 'show',
        );

  /// Those without a feed are not to be listened to from here.
  static List<Show> _shows(Object? json) =>
      [..._results(json).where((show) => show.feed != null)];

  static List<Show> _results(Object? json) => [
        for (final Object? item
            in (json as Map?)?['results'] as List? ?? const [])
          if (item is Map && item['collectionId'] != null)
            Show(
              id: '$_prefix${item['collectionId']}',
              name: item['collectionName'] as String?,
              authors: item['artistName'] as String?,
              feed: item['feedUrl'] as String?,
              isExplicit: item['collectionExplicitness'] == 'explicit',
              image: _image((item['artworkUrl600'] ?? item['artworkUrl100'])
                  as String?),
            ),
      ];

  /// What YouTube has, then what Apple has if it could be missing.
  static Future<List<T>> _both<T>(
    Future<List<T>> Function()? youtube,
    Future<List<T>> Function() apple, {
    required bool Function(List<T> found) isEnough,
  }) async {
    List<T> found = [];
    Object? failure;
    try {
      if (youtube != null) found = await youtube();
    } catch (e) {
      failure = e;
      Logger.root.info('No podcasts from YouTube: $e');
    }
    if (found.isNotEmpty && isEnough(found)) return found;
    try {
      return [...found, ...await apple()];
    } catch (e) {
      Logger.root.info('No podcasts from Apple: $e');
      if (found.isEmpty && (failure != null || youtube == null)) rethrow;
      return found;
    }
  }

  Future<List<Show>> search(String query, {int limit = 25}) async {
    final List<Show> found = await _both(
      youtube == null ? null : () => youtube!.search(query),
      () => _searchApple(query, limit),
      // YouTube always finds something. Is it what was asked for?
      isEnough: (found) => found.any((show) =>
          matchScore(normalizeText(query), normalizeText(show.name ?? ''),
              normalizeText(show.authors ?? '')) >
          0),
    );
    final Set<String> onYouTube = {
      for (final Show show in found)
        if (YouTubePodcasts.owns(show.id)) normalizeText(show.name ?? ''),
    };
    return [
      for (final Show show in found)
        if (YouTubePodcasts.owns(show.id) ||
            !onYouTube.contains(normalizeText(show.name ?? '')))
          show,
    ];
  }

  Future<List<Show>> _searchApple(String query, int limit) async =>
      _shows(await _get(Uri.https('itunes.apple.com', '/search', {
        'media': 'podcast',
        'term': query,
        'country': country(),
        'limit': '$limit',
      })));

  /// Episodes of any podcast, by what they are called or what they talk about.
  Future<List<ShowEpisode>> searchEpisodes(String query, {int limit = 25}) =>
      _both(
        youtube == null ? null : () => youtube!.searchEpisodes(query),
        () => _searchAppleEpisodes(query, limit),
        isEnough: (_) => true,
      );

  Future<List<ShowEpisode>> _searchAppleEpisodes(
          String query, int limit) async =>
      _episodes(await _get(Uri.https('itunes.apple.com', '/search', {
        'media': 'podcast',
        'entity': 'podcastEpisode',
        'term': query,
        'country': country(),
        'limit': '$limit',
      })));

  List<ShowEpisode> _episodes(Object? json) => [
        for (final Object? item
            in (json as Map?)?['results'] as List? ?? const [])
          if (item
              case {
                'collectionId': final Object show,
                'episodeUrl': final String url,
              } when (item['episodeContentType'] ?? 'audio') == 'audio')
            _episode(item, '$_prefix$show', url),
      ];

  ShowEpisode _episode(Map item, String showId, String url) {
    final DateTime? date = DateTime.tryParse('${item['releaseDate']}');
    final Object? length = item['trackTimeMillis'];
    // Of the podcast itself most of the time
    final ImageDetails? image = _image(
        (item['artworkUrl600'] ?? item['artworkUrl160']) as String?);
    return ShowEpisode(
      // As its feed calls it: its position and its download follow it
      id: episodeId(showId, (item['episodeGuid'] as String?)?.trim() ?? url),
      title: item['trackName'] as String?,
      description: RssFeed.plain(
          (item['description'] ?? item['shortDescription']) as String?),
      url: url,
      duration: length is num ? Duration(milliseconds: length.toInt()) : null,
      publishedDate: _dateText(date),
      date: date,
      image: image,
      isExplicit: item['contentAdvisoryRating'] == 'Explicit',
      show: Show(
        id: showId,
        name: item['collectionName'] as String?,
        feed: item['feedUrl'] as String?,
        image: image,
      ),
    );
  }

  String? _dateText(DateTime? date) =>
      date == null ? null : episodeDateText(date, language());

  /// Those that everybody listens to in this country.
  Future<List<Show>> popular({int limit = 25}) => _both(
        youtube == null
            ? null
            : () async => (await youtube!.popular()).take(limit).toList(),
        () => _popularAtApple(limit),
        isEnough: (_) => true,
      );

  Future<List<Show>> _popularAtApple(int limit) async {
    final Object? page = await _get(Uri.https(
        'rss.marketingtools.apple.com',
        '/api/v2/${country().toLowerCase()}/podcasts/top/$limit/podcasts.json'));
    return [
      for (final Object? item
          in ((page as Map?)?['feed'] as Map?)?['results'] as List? ?? const [])
        if (item is Map && item['id'] != null)
          Show(
            id: '$_prefix${item['id']}',
            name: item['name'] as String?,
            authors: item['artistName'] as String?,
            image: _image(item['artworkUrl100'] as String?),
          ),
    ];
  }

  /// A podcast with its episodes: the first ones can come before the others.
  /// [known] spares a request, if its feed is there.
  Stream<Show> show(String id, {Show? known}) async* {
    if (youtube != null && YouTubePodcasts.owns(id)) {
      yield* youtube!.show(id, known: known);
      return;
    }
    try {
      yield await _read(await _withFeed(id, known));
    } on HiddenFeed catch (e) {
      final Show? there = await youtube?.like(e.show);
      if (there == null) rethrow;
      yield* youtube!.show(there.id!);
    }
  }

  Future<Show> _read(Show show) async {
    final http.Response response =
        await _client.get(Uri.parse(show.feed!), headers: const {'User-Agent': userAgent});
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode} for a feed');
    }
    // Thousands of episodes: too long for the thread that draws the screen
    return fromFeed(show, await compute(_parse, response.bodyBytes));
  }

  Future<Show> _withFeed(String id, Show? known) async {
    if (known?.feed != null) return known!;
    final String? number = appleIdOf(id);
    if (number == null) throw http.ClientException('No feed for $id');
    final Show show =
        _results(await _get(Uri.https('itunes.apple.com', '/lookup', {
              'id': number,
              'country': country(),
            })))
                .firstOrNull ??
            (throw http.ClientException('No podcast $id'));
    return show.feed == null ? throw HiddenFeed(show) : show;
  }

  /// "<link rel="alternate" type="application/rss+xml" href="...">"
  static final RegExp _link = RegExp('<link\\s[^>]*>', caseSensitive: false);
  static final RegExp _href = RegExp('href\\s*=\\s*["\']([^"\']+)["\']');

  /// The podcast whose feed is at this [address], or on the page that is there.
  /// Null if there is none.
  Future<Show?> at(String address, {bool canFollow = true}) async {
    final Uri? uri = Uri.tryParse(address.trim());
    if (uri == null || !uri.isScheme('https') && !uri.isScheme('http')) {
      return null;
    }
    final http.Response response =
        await _client.get(uri, headers: const {'User-Agent': userAgent});
    if (response.statusCode != 200) return null;
    final String start = utf8.decode(
      response.bodyBytes.take(200000).toList(),
      allowMalformed: true,
    );
    if (!start.contains('<rss')) {
      final String? feed = [
        for (final RegExpMatch link in _link.allMatches(start))
          if (link[0]!.contains('application/rss+xml'))
            ?_href.firstMatch(link[0]!)?[1],
      ].firstOrNull;
      return feed == null || !canFollow
          ? null
          : at('${uri.resolve(feed.replaceAll('&amp;', '&'))}',
              canFollow: false);
    }
    final RssFeed feed = await compute(_parse, response.bodyBytes);
    if (feed.episodes.isEmpty) return null;
    final String id = md5.convert(utf8.encode('$uri')).toString();
    return fromFeed(
        Show(id: '$_prefix$_byAddress${id.substring(0, 16)}', feed: '$uri'),
        feed);
  }

  static const String _byAddress = 'at_';

  /// Its number at Apple, or null if it does not come from there.
  static String? appleIdOf(String? id) =>
      owns(id) && !id!.startsWith('$_prefix$_byAddress')
          ? id.substring(_prefix.length)
          : null;

  /// The last episodes of a podcast. Null if its feed is the one that [etag] or
  /// [modified] came with: the server then answers in a few bytes.
  Future<FeedNews?> news(Show known, {String? etag, String? modified}) async {
    if (youtube != null && YouTubePodcasts.owns(known.id)) {
      final Show page = await youtube!.latest(known.id!, count: _latest);
      return FeedNews(show: page, episodes: page.episodes!);
    }
    final Show show = await _withFeed(known.id!, known);
    final http.Response response = await _client.get(
      Uri.parse(show.feed!),
      headers: {
        'User-Agent': userAgent,
        if (etag != null) 'If-None-Match': etag,
        if (modified != null) 'If-Modified-Since': modified,
      },
    );
    if (response.statusCode == 304) return null;
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode} for a feed');
    }
    final Show page =
        fromFeed(show, await compute(_readLatest, response.bodyBytes));
    return FeedNews(
      show: page,
      episodes: page.episodes!,
      etag: response.headers['etag'],
      modified: response.headers['last-modified'],
    );
  }

  static RssFeed _parse(Uint8List bytes) =>
      RssFeed.parse(utf8.decode(bytes, allowMalformed: true));

  static const int _latest = 5;

  /// Some feeds begin with their first episode.
  static RssFeed _readLatest(Uint8List bytes) {
    final RssFeed feed = _parse(bytes);
    final DateTime never = DateTime(1970);
    final List<RssEpisode> episodes = feed.episodes.toList()
      ..sort((a, b) => (b.date ?? never).compareTo(a.date ?? never));
    return RssFeed(
      title: feed.title,
      author: feed.author,
      image: feed.image,
      episodes: episodes.take(_latest).toList(),
    );
  }

  /// The name of a file, too: only letters and digits.
  static String episodeId(String showId, String guid) =>
      'ep_${md5.convert(utf8.encode('$showId $guid')).toString().substring(0, 20)}';

  Show fromFeed(Show show, RssFeed feed) {
    final Show page = Show(
      id: show.id,
      name: show.name ?? feed.title,
      authors: show.authors ?? feed.author,
      description: feed.description,
      feed: show.feed,
      isExplicit: show.isExplicit,
      image: show.image ?? _image(feed.image),
    );
    page.episodes = [
      for (final RssEpisode e in feed.episodes)
        ShowEpisode(
          id: episodeId(show.id ?? '', e.id),
          title: e.title,
          description: e.description,
          url: e.url,
          duration: e.duration,
          publishedDate: _dateText(e.date),
          date: e.date,
          image: e.image == null
              ? page.image
              : ImageDetails(fullUrl: e.image, thumbUrl: e.image, type: 'show'),
          isExplicit: e.isExplicit,
          show: Show(id: show.id),
        ),
    ];
    return page;
  }
}
