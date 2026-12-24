import 'package:html/parser.dart' show parseFragment;

/// A podcast, as its RSS feed describes it.
///
/// Feeds are often several megabytes, and rarely quite valid: only the few tags
/// that matter are read, whatever surrounds them.
class RssFeed {
  const RssFeed({
    this.title,
    this.author,
    this.description,
    this.image,
    this.episodes = const [],
  });

  factory RssFeed.parse(String xml) {
    final Iterable<RegExpMatch> items = _item.allMatches(xml);
    final String head =
        items.isEmpty ? xml : xml.substring(0, items.first.start);
    return RssFeed(
      title: _text(head, 'title'),
      author: _text(head, 'itunes:author'),
      description: plain(
          _text(head, 'description') ?? _text(head, 'itunes:summary')),
      image: _attribute(head, 'itunes:image', 'href') ??
          _text(_block(head, 'image') ?? '', 'url'),
      episodes: [
        for (final RegExpMatch item in items)
          if (RssEpisode._parse(item[1]!) case final RssEpisode episode)
            episode,
      ],
    );
  }

  final String? title;
  final String? author;
  final String? description;
  final String? image;

  /// In the order of the feed, latest first
  final List<RssEpisode> episodes;

  static final RegExp _item =
      RegExp(r'<item(?:\s[^>]*)?>([\s\S]*?)</item>', caseSensitive: false);

  static final Map<String, RegExp> _tags = {};

  static String? _block(String xml, String tag) => (_tags[tag] ??= RegExp(
        '<$tag(?:\\s[^>]*)?>([\\s\\S]*?)</$tag>',
        caseSensitive: false,
      ))
          .firstMatch(xml)?[1];

  static final RegExp _cdata = RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>');
  static final RegExp _entity = RegExp(r'&(?:#(x?)([0-9a-fA-F]+)|(\w+));');
  static const Map<String, String> _entities = {
    'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ', //
  };

  static String _unescape(String text) =>
      text.replaceAllMapped(_entity, (match) {
        if (match[3] != null) return _entities[match[3]!] ?? match[0]!;
        final int? code =
            int.tryParse(match[2]!, radix: match[1]!.isEmpty ? 10 : 16);
        return code == null || code > 0x10FFFF
            ? match[0]!
            : String.fromCharCode(code);
      });

  static String? _text(String xml, String tag) {
    final String? block = _block(xml, tag);
    if (block == null) return null;
    final String text = _cdata.hasMatch(block)
        ? _cdata.allMatches(block).map((m) => m[1]).join()
        : _unescape(block);
    return text.trim().isEmpty ? null : text.trim();
  }

  static String? _attribute(String xml, String tag, String name) {
    final String? open = RegExp('<$tag\\s[^>]*>', caseSensitive: false)
        .firstMatch(xml)?[0];
    if (open == null) return null;
    final RegExpMatch? value =
        RegExp('\\s$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')')
            .firstMatch(open);
    final String text = _unescape(value?[1] ?? value?[2] ?? '').trim();
    return text.isEmpty ? null : text;
  }

  static final RegExp _break =
      RegExp(r'<br\s*/?>|</(?:p|div|li|h\d)>', caseSensitive: false);

  /// Descriptions are web pages: only their words are kept.
  static String? plain(String? html) {
    if (html == null || !html.contains('<')) return html;
    final String text =
        parseFragment(html.replaceAll(_break, '\n')).text ?? '';
    return text.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(
        RegExp(r'\s*\n\s*\n\s*'), '\n\n').trim();
  }
}

class RssEpisode {
  const RssEpisode({
    required this.id,
    required this.url,
    required this.title,
    this.description,
    this.image,
    this.date,
    this.duration,
    this.isExplicit = false,
  });

  /// What the feed calls it, or its address
  final String id;
  final String url;
  final String title;
  final String? description;
  final String? image;
  final DateTime? date;
  final Duration? duration;
  final bool isExplicit;

  static RssEpisode? _parse(String xml) {
    final String? url = RssFeed._attribute(xml, 'enclosure', 'url');
    final String? type = RssFeed._attribute(xml, 'enclosure', 'type');
    // Some also have videos, or PDF files
    if (url == null || (type != null && !type.startsWith('audio'))) return null;
    return RssEpisode(
      id: RssFeed._text(xml, 'guid') ?? url,
      url: url,
      title: RssFeed._text(xml, 'title') ??
          RssFeed._text(xml, 'itunes:title') ??
          '',
      description: RssFeed.plain(RssFeed._text(xml, 'description') ??
          RssFeed._text(xml, 'itunes:summary') ??
          RssFeed._text(xml, 'content:encoded')),
      image: RssFeed._attribute(xml, 'itunes:image', 'href'),
      date: parseDate(RssFeed._text(xml, 'pubDate')),
      duration: parseDuration(RssFeed._text(xml, 'itunes:duration')),
      isExplicit: const {'yes', 'true', 'explicit'}
          .contains(RssFeed._text(xml, 'itunes:explicit')?.toLowerCase()),
    );
  }

  static final RegExp _date = RegExp(
      r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4})?');
  static const List<String> _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];

  /// "Wed, 18 Dec 2026 05:00:00 +0100"
  static DateTime? parseDate(String? text) {
    final RegExpMatch? m = _date.firstMatch(text ?? '');
    if (m == null) return DateTime.tryParse(text ?? '');
    final int month = _months.indexOf(m[2]!.toLowerCase()) + 1;
    if (month == 0) return null;
    final DateTime utc = DateTime.utc(int.parse(m[3]!), month, int.parse(m[1]!),
        int.parse(m[4]!), int.parse(m[5]!), int.parse(m[6] ?? '0'));
    final String? zone = m[7];
    if (zone == null) return utc;
    final Duration offset = Duration(
      hours: int.parse(zone.substring(1, 3)),
      minutes: int.parse(zone.substring(3)),
    );
    return zone.startsWith('-') ? utc.add(offset) : utc.subtract(offset);
  }

  /// "3723", "62:03" or "1:02:03"
  static Duration? parseDuration(String? text) {
    if (text == null) return null;
    int seconds = 0;
    for (final String part in text.split(':')) {
      final double? value = double.tryParse(part.trim());
      if (value == null) return null;
      seconds = seconds * 60 + value.round();
    }
    return seconds == 0 ? null : Duration(seconds: seconds);
  }
}
