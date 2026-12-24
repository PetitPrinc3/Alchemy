import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../utils/cover_url.dart';
import '../utils/project.dart';
import '../utils/rss_feed.dart';
import 'definitions.dart';
import 'podcast_news.dart';

/// Podcasts, as any podcast app has them: Apple's public directory to find them,
/// then the feed of each one, straight from who makes it. Neither needs a key.
class Podcasts {
  const Podcasts(this._client, {required this.country});

  final http.Client _client;
  final String Function() country;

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

  static List<Show> _shows(Object? json) => [
        for (final Object? item
            in (json as Map?)?['results'] as List? ?? const [])
          if (item is Map && item['feedUrl'] is String)
            Show(
              id: '$_prefix${item['collectionId']}',
              name: item['collectionName'] as String?,
              authors: item['artistName'] as String?,
              feed: item['feedUrl'] as String,
              isExplicit: item['collectionExplicitness'] == 'explicit',
              image: _image((item['artworkUrl600'] ?? item['artworkUrl100'])
                  as String?),
            ),
      ];

  Future<List<Show>> search(String query, {int limit = 25}) async =>
      _shows(await _get(Uri.https('itunes.apple.com', '/search', {
        'media': 'podcast',
        'term': query,
        'country': country(),
        'limit': '$limit',
      })));

  /// Episodes of any podcast, by what they are called or what they talk about.
  Future<List<ShowEpisode>> searchEpisodes(String query,
          {int limit = 25}) async =>
      _episodes(await _get(Uri.https('itunes.apple.com', '/search', {
        'media': 'podcast',
        'entity': 'podcastEpisode',
        'term': query,
        'country': country(),
        'limit': '$limit',
      })));

  static List<ShowEpisode> _episodes(Object? json) => [
        for (final Object? item
            in (json as Map?)?['results'] as List? ?? const [])
          if (item
              case {
                'collectionId': final Object show,
                'episodeUrl': final String url,
              } when (item['episodeContentType'] ?? 'audio') == 'audio')
            _episode(item, '$_prefix$show', url),
      ];

  static ShowEpisode _episode(Map item, String showId, String url) {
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

  static String? _dateText(DateTime? date) => date == null
      ? null
      : (date.year == DateTime.now().year
              ? DateFormat.MMMd()
              : DateFormat.yMMMd())
          .format(date.toLocal());

  /// The most followed ones of the country.
  Future<List<Show>> popular({int limit = 25}) async {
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

  /// A podcast with its episodes. [known] spares a request, if its feed is there.
  Future<Show> show(String id, {Show? known}) async {
    final Show show = await _withFeed(id, known);
    final http.Response response =
        await _client.get(Uri.parse(show.feed!), headers: const {'User-Agent': userAgent});
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode} for a feed');
    }
    // Thousands of episodes: too long for the thread that draws the screen
    final RssFeed feed = await compute(_read, response.bodyBytes);
    return fromFeed(show, feed);
  }

  Future<Show> _withFeed(String id, Show? known) async =>
      known?.feed != null
          ? known!
          : _shows(await _get(Uri.https('itunes.apple.com', '/lookup', {
                'id': id.substring(_prefix.length),
                'country': country(),
              })))
                  .firstOrNull ??
              (throw http.ClientException('No podcast $id'));

  /// The last episodes of a podcast. Null if its feed is the one that [etag] or
  /// [modified] came with: the server then answers in a few bytes.
  Future<FeedNews?> news(Show known, {String? etag, String? modified}) async {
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

  static RssFeed _read(Uint8List bytes) =>
      RssFeed.parse(utf8.decode(bytes, allowMalformed: true));

  static const int _latest = 5;

  /// Some feeds begin with their first episode.
  static RssFeed _readLatest(Uint8List bytes) {
    final RssFeed feed = _read(bytes);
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

  static Show fromFeed(Show show, RssFeed feed) {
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
