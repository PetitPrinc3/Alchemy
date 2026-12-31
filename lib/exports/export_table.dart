import 'package:collection/collection.dart' show mergeSort;

import '../utils/same_item.dart';
import '../utils/text_search.dart';
import '../utils/track_match.dart';
import 'foreign_library.dart';

/// A sheet or a CSV file, whose headings are in the language of the user or in
/// the words of its author: what each column holds is guessed from them.
class ExportTable {
  ExportTable(Iterable<List<String>> table)
    : _heads = [
        for (final String head in table.firstOrNull ?? const [])
          normalizeText(head).split(' ').toSet(),
      ],
      rows = table.skip(1);

  final List<Set<String>> _heads;
  final Iterable<List<String>> rows;

  static const Set<String> artist = {
    'artist', 'artists', 'artiste', 'artistes', 'artista', 'artistas', //
    'interpret', 'kunstler', 'artiest',
  };
  static const Set<String> playlist = {'playlist', 'playlists'};
  static const Set<String> album = {
    'album', 'albums', 'albumtitel', 'lalbum', //
  };
  static const Set<String> _title = {
    'title', 'song', 'track', 'titre', 'morceau', 'titel', 'titulo', //
    'cancion', 'titolo', 'brano', 'name', 'nom', 'nombre', 'nome',
  };
  static const Set<String> _podcast = {
    'podcast',
    'podcasts',
    'show',
    'emission',
  };

  /// Columns that are about a track without being its name
  static const Set<String> _about = {
    'id', 'ids', 'uri', 'uris', 'url', 'urls', 'link', 'lien', 'image', //
    'number', 'duration', 'popularity', 'preview', 'genres', 'date', 'isrc',
    'status', 'count', 'type', 'time',
  };
  static const Set<String> _length = {'duration', 'duree', 'length', 'dauer'};
  static const Set<String> _listened = {
    'listening', 'ecoute', 'decoute', 'horzeit', 'wiedergabezeit', //
    'escucha', 'reproducao', 'ascolto',
  };
  static const Set<String> _date = {'date', 'datum', 'fecha', 'data'};
  static const Set<String> _type = {'type'};
  static final RegExp _isrc = RegExp(r'^[A-Z]{2}[A-Z0-9]{3}\d{7}$');

  final Map<Set<String>, int> _places = {};

  int _find(Set<String> words, {Set<String> without = const {}}) =>
      _places[words] ??= _heads.indexWhere(
        (head) => head.any(words.contains) && !head.any(without.contains),
      );

  late final int _artistAt = _find(artist, without: _about);
  late final int _playlistAt = _find(playlist, without: _about);
  late final int _albumAt = _find(album, without: {...artist, ..._about});
  late final int _titleAt = _find(
    _title,
    without: {...artist, ...album, ...playlist, ..._about},
  );
  late final int _isrcAt = _heads.indexWhere((head) => head.contains('isrc'));
  late final int _lengthAt = _find(_length, without: _listened);

  /// Whether these are tracks at all.
  bool get hasTracks => _titleAt >= 0 && _artistAt >= 0;

  static String _cell(List<String> row, int at) =>
      at < 0 ? '' : row.elementAtOrNull(at)?.trim() ?? '';

  MusicMatch? match(List<String> row) {
    final int titleAt = _titleAt >= 0 ? _titleAt : _albumAt;
    final String title = _cell(row, titleAt < 0 ? 0 : titleAt);
    if (title.isEmpty) return null;
    final String artists = _cell(row, _artistAt < 0 ? 1 : _artistAt);
    final String album = titleAt == _albumAt ? '' : _cell(row, _albumAt);
    final String isrc = _isrcAt >= 0
        ? _cell(row, _isrcAt)
        : row.firstWhere((c) => _isrc.hasMatch(c.trim()), orElse: () => '');
    return MusicMatch(
      title: title,
      artists: artists.isEmpty ? const [] : splitArtists(artists),
      album: album.isEmpty ? null : album,
      isrc: isrc.isEmpty ? null : isrc,
      duration: _lengthOf(row),
    );
  }

  /// "Ida, Olga" are two artists. "Tyler, The Creator" is one, like "Earth, Wind
  /// & Fire".
  static List<String> splitArtists(String names) {
    // Exportify says which commas are part of a name: "Tyler\, The Creator"
    if (names.contains(r'\,')) {
      return [
        for (final String name in names.split(RegExp(r'(?<!\\),\s*')))
          if (name.isNotEmpty) name.replaceAll(r'\,', ','),
      ];
    }
    final List<String> parts = names
        .split(names.contains(';') ? RegExp(r'\s*;\s*') : RegExp(r',\s+'))
        .where((a) => a.isNotEmpty)
        .toList();
    final bool isOne =
        !names.contains(';') &&
        (parts.last.contains(RegExp(r'\s(&|and|et)\s')) ||
            parts.skip(1).any((a) => a.toLowerCase().startsWith('the ')));
    return isOne ? [names] : parts;
  }

  /// In milliseconds, in seconds, or "3:42".
  Duration? _lengthOf(List<String> row) {
    final String cell = _cell(row, _lengthAt);
    if (cell.isEmpty) return null;
    if (cell.contains(':')) return _clock(cell);
    final double? number = double.tryParse(cell);
    if (number == null || number <= 0) return null;
    final bool isMilliseconds =
        _heads[_lengthAt].contains('ms') || number > 20000;
    return Duration(
      milliseconds: isMilliseconds ? number.round() : (number * 1000).round(),
    );
  }

  static Duration? _clock(String text) {
    int seconds = 0;
    for (final String part in text.split(':')) {
      final int? number = int.tryParse(part.trim());
      if (number == null) return null;
      seconds = seconds * 60 + number;
    }
    return Duration(seconds: seconds);
  }

  List<MusicMatch> matches() => [
    for (final List<String> row in rows)
      if (match(row) case final MusicMatch found) found,
  ];

  static const Set<String> _added = {
    'added', 'ajoute', 'ajoutee', 'ajout', 'hinzugefugt', 'anadido', //
    'anadida', 'aggiunto', 'aggiunta', 'adicionado', 'adicionada',
  };

  /// The favorites among these rows, latest first. Their dates say it. Without
  /// them, these files go from the oldest to the latest, like Deezer.
  List<MusicMatch> loved(Iterable<List<String>> rows) {
    final List<(MusicMatch, DateTime?)> tracks = [
      for (final List<String> row in rows)
        if (match(row) case final MusicMatch found) (found, _addedAt(row)),
    ].reversed.toList();
    if (tracks.every((t) => t.$2 != null)) {
      // Those of the same second stay in their order
      mergeSort(tracks, compare: (a, b) => b.$2!.compareTo(a.$2!));
    }
    return [for (final (MusicMatch track, _) in tracks) track];
  }

  /// "Added by" is not a date
  DateTime? _addedAt(List<String> row) {
    for (final (int i, Set<String> head) in _heads.indexed) {
      if (!head.any(_added.contains)) continue;
      if (_dateIn(_cell(row, i)) case final DateTime date) return date;
    }
    return null;
  }

  List<String> names() {
    final int podcast = _find(_podcast, without: _about);
    final int at = [_artistAt, podcast, _titleAt, 0].firstWhere((i) => i >= 0);
    return [
      for (final List<String> row in rows)
        if (_cell(row, at) case final String name when name.isNotEmpty) name,
    ];
  }

  // ---- Playlists ----

  late final int _playlistLinkAt = _heads.indexWhere(
    (head) =>
        head.any(playlist.contains) &&
        head.any(const {'link', 'lien', 'id', 'url', 'uri'}.contains),
  );

  /// The tracks by playlist, in their order. Two can have the same name.
  List<ForeignPlaylist> playlists({required String or}) {
    if (_playlistAt < 0 || _artistAt < 0) return const [];
    final Map<String, (String, List<MusicMatch>)> lists = {};
    for (final List<String> row in rows) {
      final String title = _cell(row, _playlistAt);
      if (title.isEmpty && _playlistLinkAt < 0 || isLoved(row)) continue;
      final MusicMatch? track = match(row);
      if (track == null) continue;
      (lists['$title ${_cell(row, _playlistLinkAt)}'] ??= (
        title.isEmpty ? or : title,
        [],
      )).$2.add(track);
    }
    return [
      for (final (String title, List<MusicMatch> tracks) in lists.values)
        ForeignPlaylist(title, tracks),
    ];
  }

  bool isInPlaylist(List<String> row) => _cell(row, _playlistAt).isNotEmpty;

  late final int _typeAt = _heads.indexWhere(
    (head) => head.length == 1 && head.any(_type.contains),
  );

  /// "Favorite", "Album"...: what a row is, where they are all together.
  String typeOf(List<String> row) => _cell(row, _typeAt).toLowerCase();

  static const Set<String> _favorite = {'favorite', 'favourite'};
  static const Set<String> _others = {'playlist', 'album', 'artist', 'podcast'};

  /// Whether the rows say what they are, or the list that they are in. Otherwise
  /// the whole file is one list.
  bool get hasLists => rows.any((row) {
    final String type = typeOf(row);
    return isInPlaylist(row) ||
        _favorite.contains(type) ||
        _others.contains(type);
  });

  /// Whether a track is in the favorites. Some give them as a playlist.
  bool isLoved(List<String> row) {
    final String type = typeOf(row);
    if (_favorite.contains(type)) return true;
    return isInPlaylist(row)
        ? isLovedList(_cell(row, _playlistAt))
        : _playlistLinkAt < 0 && !_others.contains(type);
  }

  // ---- History ----

  /// How long it was played.
  Duration? seconds(List<String> row) {
    final int at = _heads.indexWhere(
      (head) => head.any(_listened.contains) && !head.any(_date.contains),
    );
    final String cell = _cell(row, at);
    if (cell.contains(':')) return _clock(cell);
    final double? number = double.tryParse(
      cell.replaceFirst(RegExp(r'\s*s\w*$'), ''),
    );
    return number == null ? null : Duration(seconds: number.round());
  }

  DateTime? date(List<String> row) => _dateIn(_cell(row, _find(_date)));

  static DateTime? _dateIn(String cell) {
    final DateTime? written = DateTime.tryParse(cell);
    if (written != null) return written;
    // The way Excel counts days
    final double? days = double.tryParse(cell);
    return days == null || days < 30000 || days > 80000
        ? null
        : DateTime(1899, 12, 30).add(Duration(seconds: (days * 86400).round()));
  }
}
