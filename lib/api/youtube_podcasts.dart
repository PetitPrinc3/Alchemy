import 'package:intl/intl.dart';

import '../utils/json_view.dart';
import '../utils/text_search.dart';
import 'definitions.dart';
import 'music_pages.dart';

/// Asks YouTube Music for a page, see [InnerTubePages.ask].
typedef PodcastRequest = Future<JsonView> Function(
  String page,
  Map<String, Object?> about, {
  String? language,
});

/// The podcasts of YouTube Music. Their publishers put them there themselves,
/// also those who hide their feed from the other apps, as Radio France does.
class YouTubePodcasts {
  YouTubePodcasts(
    this._ask, {
    required this.language,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PodcastRequest _ask;
  final String Function() language;
  final DateTime Function() _now;

  static const String _prefix = 'MPSP';
  static bool owns(String? id) => id?.startsWith(_prefix) ?? false;

  /// The list of its episodes on YouTube itself.
  static String listOf(String showId) => Uri.https(
    'www.youtube.com',
    '/playlist',
    {'list': showId.substring(_prefix.length)},
  ).toString();

  // ---- Episodes ----

  static String _addressOf(String video) =>
      'https://music.youtube.com/watch?v=$video';

  /// The video of an episode, from its address. Null for the file of a feed.
  static String? videoOf(String? address) =>
      address != null && address.startsWith(_addressOf(''))
      ? address.substring(_addressOf('').length)
      : null;

  /// Also given by `EpisodeCheck.java`.
  static String episodeId(String video) => 'ep_yt_$video';

  // ---- Items ----

  static Show? _show(JsonView item) {
    final String? id = item['id'].string;
    return id == null || !owns(id)
        ? null
        : Show(
            id: id,
            name: item['title'].string,
            authors: item['author'].string,
            description: item['description'].string,
            image: coverOf(item['image'].string, type: 'show'),
          );
  }

  ShowEpisode? _episode(JsonView item, {Show? of}) {
    final String? id = item['id'].string;
    if (id == null) return null;
    final int? seconds = item['seconds'].number;
    // "4.3K views • 3d ago"
    final String about = (item['subtitle'].string ?? '').split('•').last.trim();
    final DateTime? date = readDate(about, _now(), language());
    return ShowEpisode(
      id: episodeId(id),
      title: item['title'].string,
      description: item['description'].string,
      url: _addressOf(id),
      duration: seconds == null
          ? readLength(item['length'].string)
          : Duration(seconds: seconds),
      date: date,
      publishedDate: date == null
          ? (about.isEmpty ? null : about)
          : episodeDateText(date, language()),
      // A frame of the video is a poor cover
      image: of?.image ?? coverOf(item['image'].string, type: 'show'),
      show: Show(
        id: of?.id ?? item['podcast'].string,
        name: of?.name ?? item['author'].string,
      ),
    );
  }

  /// All that is said about an episode. Null if nobody wrote anything.
  Future<String?> notes(String video) async =>
      (await _ask('episode', {'id': video}))['description'].string?.trim();

  // ---- Search ----

  Future<List<Show>> search(String query) async => [
    for (final JsonView item in (await _ask('search', {
      'query': query,
      'filter': 'podcasts',
    })).items)
      ?_show(item),
  ];

  Future<List<ShowEpisode>> searchEpisodes(String query) async => [
    for (final JsonView item in (await _ask('search', {
      'query': query,
      'filter': 'episodes',
    })).items)
      if (item['type'].value == 'episode') ?_episode(item),
  ];

  /// The same podcast as one of another directory.
  Future<Show?> like(Show show) async {
    final String name = normalizeText(show.name ?? '');
    if (name.isEmpty) return null;
    final Set<String> authors = _wordsOf(show.authors);
    final List<Show> same = [
      for (final Show s in await search('${show.name} ${show.authors ?? ''}'))
        if (normalizeText(s.name ?? '') == name) s,
    ];
    // Others give the same name to theirs
    return authors.isEmpty
        ? same.firstOrNull
        : same
              .where((s) => _wordsOf(s.authors).any(authors.contains))
              .firstOrNull;
  }

  static Set<String> _wordsOf(String? text) => {
    for (final String word in normalizeText(text ?? '').split(' '))
      if (word.length > 2) word,
  };

  // ---- Pages ----

  Future<(Show, bool isWhole)> _page(String id, int limit) async {
    final JsonView page = await _ask('podcast', {'id': id, 'limit': limit});
    final Show show =
        _show(page) ?? (throw YouTubeException('no podcast $id'));
    show.episodes = [
      for (final JsonView item in page['episodes'].items)
        ?_episode(item, of: show),
    ];
    return (show, page['isWhole'].value == true);
  }

  /// The last episodes at once, then all of them. The old ones are not asked for
  /// again when they are [known].
  Stream<Show> show(String id, {Show? known}) async* {
    final (Show first, bool isWhole) = await _page(id, 1);
    final List<ShowEpisode> episodes = first.episodes!;
    final List<ShowEpisode> before = known?.episodes ?? const [];
    final bool isJoined = !isWhole &&
        before.length > episodes.length &&
        before.any((e) => e.id == episodes.lastOrNull?.id);
    if (isJoined) {
      final Set<String?> ids = {for (final ShowEpisode e in episodes) e.id};
      episodes.addAll(before.where((e) => !ids.contains(e.id)));
    }
    yield first;
    if (!isWhole && !isJoined) yield (await _page(id, 1000)).$1;
  }

  /// The last episodes only.
  Future<Show> latest(String id, {int count = 5}) async {
    final Show show = (await _page(id, 1)).$1;
    return show..episodes = show.episodes!.take(count).toList();
  }

  /// Those that YouTube Music puts forward in this country.
  Future<List<Show>> popular() async {
    // In English whatever the language of the app, to recognize it
    final String? params = (await _ask('chips', {
      'id': BrowseTarget.home.id,
    }, language: 'en')).items
        .where((chip) => chip['title'].string?.toLowerCase() == 'podcasts')
        .firstOrNull?['params']
        .string;
    final JsonView page = await _ask('sections', {
      'id': BrowseTarget.home.id,
      'params': params,
      'pages': 2,
    });
    final Map<String?, Show> shows = {};
    for (final JsonView section in page.items) {
      for (final JsonView item in section['items'].items) {
        final Show? show = _show(item);
        if (show != null) shows[show.id] ??= show;
      }
    }
    return shows.values.toList();
  }
}

/// "23 déc.", or with its year when it is another one.
String episodeDateText(DateTime date, [String? language]) {
  final DateTime day = date.toLocal();
  String write(String? language) =>
      (day.year == DateTime.now().year
              ? DateFormat.MMMd(language)
              : DateFormat.yMMMd(language))
          .format(day);
  try {
    return write(language);
  } catch (_) {
    // Without a screen, only English is there
    return write(null);
  }
}

// ---- What YouTube writes ----

const int _day = 24 * 60 * 60;

/// In seconds, in the languages of the app. A unit that is not there only costs
/// a date.
const Map<int, Set<String>> _units = {
  1: {
    's', 'sec', 'secs', 'second', 'seconds', 'seconde', 'secondes', 'sek', //
    'sekunde', 'sekunden', 'segundo', 'segundos', 'secondo', 'secondi',
  },
  60: {
    'm', 'min', 'mins', 'minute', 'minutes', 'minuten', 'minuto', 'minutos', //
    'minuti',
  },
  60 * 60: {
    'h', 'hr', 'hrs', 'hour', 'hours', 'heure', 'heures', 'std', 'stunde', //
    'stunden', 'hora', 'horas', 'ora', 'ore', 'uur', 'godz',
  },
  _day: {
    'd', 'day', 'days', 'j', 'jour', 'jours', 'tg', 'tag', 'tage', 'tagen', //
    'dia', 'dias', 'g', 'gg', 'giorno', 'giorni', 'dag', 'dagen', 'dni',
  },
  7 * _day: {
    'w', 'wk', 'wks', 'week', 'weeks', 'sem', 'semaine', 'semaines', 'wo', //
    'woche', 'wochen', 'semana', 'semanas', 'sett', 'settimana', 'settimane',
    'weken', 'tyg',
  },
  30 * _day: {
    'mo', 'mos', 'month', 'months', 'mois', 'monat', 'monate', 'monaten', //
    'mes', 'meses', 'mese', 'mesi', 'maand', 'maanden',
  },
  365 * _day: {
    'y', 'yr', 'yrs', 'year', 'years', 'an', 'ans', 'jahr', 'jahre', 'jahren', //
    'ano', 'anos', 'anno', 'anni', 'jaar',
  },
};

final RegExp _amount = RegExp(r'(\d+) ?([a-z]+)');

int? _unitOf(String word) => _units.entries
    .where((unit) => unit.value.contains(word))
    .firstOrNull
    ?.key;

/// "52 min", "1 h 2 min", "10 min 11 sec". Null if it is not a length.
Duration? readLength(String? text) {
  int total = 0;
  for (final RegExpMatch part in _amount.allMatches(normalizeText(text ?? ''))) {
    final int? unit = _unitOf(part[2]!);
    if (unit == null || unit >= _day) return null;
    total += unit * int.parse(part[1]!);
  }
  return total == 0 ? null : Duration(seconds: total);
}

/// "il y a 3 j", "Dec 1", "12 oct. 2025": the day of an episode, or null.
DateTime? readDate(String text, DateTime now, String language) {
  final RegExpMatch? ago = _amount.firstMatch(normalizeText(text));
  final int? unit = ago == null ? null : _unitOf(ago[2]!);
  if (unit != null) {
    return now.subtract(Duration(seconds: unit * int.parse(ago![1]!)));
  }
  DateTime? parse(DateFormat Function(String) format) {
    try {
      return format(language).parseLoose(text);
    } catch (_) {
      // Neither this shape, nor a language that is known here
      return null;
    }
  }

  final DateTime? whole = parse(DateFormat.yMMMd);
  if (whole != null) return whole;
  final DateTime? day = parse(DateFormat.MMMd);
  if (day == null) return null;
  final DateTime date = DateTime(now.year, day.month, day.day);
  // Seen in January, "Dec 20" is of last year
  return date.isAfter(now.add(const Duration(days: 1)))
      ? DateTime(now.year - 1, day.month, day.day)
      : date;
}
