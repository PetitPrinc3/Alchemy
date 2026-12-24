import 'package:alchemy/utils/rss_feed.dart';
import 'package:flutter_test/flutter_test.dart';

const String _xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
<title>Ondes &amp; mar&#233;es</title>
<itunes:author>Anouk</itunes:author>
<description><![CDATA[<p>La mer, <b>racontée</b>.</p><p>Chaque lundi.</p>]]></description>
<itunes:image href="https://img.example/show.jpg?a=1&amp;b=2"/>
<item>
  <title><![CDATA[Le phare & la nuit]]></title>
  <guid isPermaLink="false">abc-1</guid>
  <pubDate>Mon, 14 Dec 2026 05:00:00 +0100</pubDate>
  <itunes:duration>1:02:03</itunes:duration>
  <itunes:explicit>yes</itunes:explicit>
  <description>Un gardien raconte &lt;br/&gt;ses hivers</description>
  <enclosure url="https://cdn.example/1.mp3?x=1&amp;y=2" length="1" type="audio/mpeg"/>
</item>
<item><title>Une vidéo</title><enclosure url="https://cdn.example/2.mp4" type="video/mp4"/></item>
<item><title>Sans fichier</title></item>
<item>
  <title>Le port</title>
  <enclosure type='audio/x-m4a' url='https://cdn.example/3.m4a'/>
  <itunes:duration>600</itunes:duration>
  <pubDate>Sun, 6 Dec 2026 22:30 GMT</pubDate>
</item>
</channel></rss>''';

void main() {
  test('reads the show and its episodes', () {
    final RssFeed feed = RssFeed.parse(_xml);
    expect(feed.title, 'Ondes & marées');
    expect(feed.author, 'Anouk');
    expect(feed.image, 'https://img.example/show.jpg?a=1&b=2');
    expect(feed.description, contains('La mer, racontée.'));
    expect(feed.description, isNot(contains('<')));
    expect(feed.episodes.map((e) => e.title).toList(),
        ['Le phare & la nuit', 'Le port']);

    final RssEpisode first = feed.episodes.first;
    expect(first.id, 'abc-1');
    expect(first.url, 'https://cdn.example/1.mp3?x=1&y=2');
    expect(first.duration, const Duration(hours: 1, minutes: 2, seconds: 3));
    expect(first.date, DateTime.utc(2026, 12, 14, 4));
    expect(first.isExplicit, true);

    final RssEpisode last = feed.episodes.last;
    expect(last.id, last.url);
    expect(last.duration, const Duration(minutes: 10));
    expect(last.date, DateTime.utc(2026, 12, 6, 22, 30));
  });

  test('something else gives no episode', () {
    expect(RssFeed.parse('<html><body>Not found</body></html>').episodes,
        isEmpty);
    expect(RssFeed.parse('').title, null);
  });
}
