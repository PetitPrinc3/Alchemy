import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:logging/logging.dart';

import '../exports/foreign_library.dart';
import '../utils/cover_url.dart';
import '../utils/json_file.dart';
import '../utils/track_match.dart';
import '../utils/video_title.dart';
import 'definitions.dart';
import 'user_library.dart';

/// What to do with a track that YouTube refuses: an age limit, a country...
enum RefusedTracks {
  /// The same recording, from another video
  replace,

  /// The Google account of the user, for those with an age limit. YouTube checks
  /// the age itself.
  @JsonValue('youtube')
  account,

  /// Nothing: the next track
  skip,
}

/// What is known about a track that YouTube refuses.
@immutable
class Refused {
  const Refused({
    required this.original,
    this.reason,
    this.other,
    this.isChosen = false,
    this.isDeclined = false,
    this.searched,
  });

  /// As it was asked for
  final Track original;

  /// `age`, `country`, `paid` or `gone`, or one of [GoogleAccount.failures]
  final String? reason;

  /// Where its sound comes from instead, or null
  final Track? other;

  /// By the user rather than by the app
  final bool isChosen;

  /// The user wants this one or nothing
  final bool isDeclined;

  /// When another version was last looked for
  final DateTime? searched;

  /// The clip, rather than the same song on another record
  bool get isVideo => CoverUrl.isVideo(other?.image?.full);

  Map<String, dynamic> toJson() => {
        'original': UserLibrary.plainTrack(original),
        'reason': ?reason,
        if (other case final Track other)
          'other': UserLibrary.plainTrack(other),
        if (isChosen) 'isChosen': true,
        if (isDeclined) 'isDeclined': true,
        if (searched != null) 'searched': '$searched',
      };

  static Refused? fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['original'] is! Map<String, dynamic>) {
      return null;
    }
    final Object? other = json['other'];
    return Refused(
      original: Track.fromJson(json['original'] as Map<String, dynamic>),
      reason: json['reason'] as String?,
      other: other is Map<String, dynamic> ? Track.fromJson(other) : null,
      isChosen: json['isChosen'] == true,
      isDeclined: json['isDeclined'] == true,
      searched: DateTime.tryParse('${json['searched']}'),
    );
  }
}

/// YouTube refuses some videos to those who have no account, or to a whole
/// country: the picture of an album is enough for an age limit. The same
/// recording is often there a second time, on its own or with its clip.
///
/// The library does not change: only the sound comes from elsewhere. The user
/// sees it, and has the last word.
class OtherVersions extends ChangeNotifier {
  OtherVersions({
    required this.search,
    required this.refusal,
    required this.isAllowed,
  });

  /// Other videos of the same recording, the most alike first
  final Future<List<Track>> Function(Track wanted) search;

  /// Why YouTube does not give the sound of a video, or null if it does
  final Future<String?> Function(String video) refusal;

  /// Whether the user lets the app choose. What they chose stays in any case.
  final bool Function() isAllowed;

  /// Whether it is about one video, rather than about the network.
  static bool canHelp(String? reason) =>
      const {'gone', 'country', 'age', 'paid'}.contains(reason);

  static const int _most = 1000;
  static const int _checked = 4;

  /// Before looking again for what was not there
  static const Duration _patience = Duration(days: 7);

  JsonFile? _file;

  /// By the id of the track
  final Map<String, Refused> _known = {};

  /// Other versions that turned out to be refused as well
  final Map<String, Set<String>> _refused = {};
  final Map<String, Future<String?>> _running = {};

  final StreamController<Refused> _found = StreamController.broadcast();

  /// Those that the app has just replaced, to tell the user.
  Stream<Refused> get found => _found.stream;

  Future<void> open(JsonFile file) async {
    _file = file;
    final Object? saved = await file.read();
    if (saved is! Map) return;
    for (final MapEntry(key: id, value: json) in saved.entries) {
      final Refused? about = Refused.fromJson(json);
      if (about != null) _known['$id'] = about;
    }
  }

  Refused? about(String? id) => _known[id];

  /// Latest first.
  List<Refused> get all => _known.values.toList().reversed.toList();

  /// Where to read a track that is refused, if it is not under its own address.
  String? operator [](String? id) {
    final Refused? about = _known[id];
    return about != null && (about.isChosen || isAllowed())
        ? about.other?.id
        : null;
  }

  void _put(Refused about) {
    final String id = about.original.id!;
    _known.remove(id);
    _known[id] = about;
    if (_known.length > _most) {
      // What the user decided is not forgotten
      final String? oldest = _known.entries
          .where((e) => !e.value.isChosen && !e.value.isDeclined)
          .firstOrNull
          ?.key;
      _known.remove(oldest ?? _known.keys.first);
    }
    _changed();
  }

  /// Found another day, by a former version of the app.
  void remember(Track original, Track other) => _put(Refused(
        original: original,
        reason: _known[original.id]?.reason,
        other: other,
        searched: DateTime.now(),
      ));

  /// YouTube refuses it, or its account did not help. What was decided stays.
  void note(Track original, String? reason) {
    final Refused? known = _known[original.id];
    if (known != null && (reason == null || known.reason == reason)) return;
    _put(Refused(
      original: original,
      reason: reason,
      other: known?.other,
      isChosen: known?.isChosen ?? false,
      isDeclined: known?.isDeclined ?? false,
      searched: known?.searched,
    ));
  }

  /// [isAllowed] is not the same any more.
  void settingsChanged() => notifyListeners();

  void _changed() {
    unawaited(_file?.write(_known));
    notifyListeners();
  }

  /// Null if there is none, or if the user does not want one. Throws when it
  /// cannot be known for now.
  ///
  /// [refused] is the last one it gave, if it does not work either.
  Future<String?> find(Track original, {String? reason, String? refused}) {
    final String id = original.id!;
    if (refused != null) (_refused[id] ??= {}).add(refused);
    final Refused? known = _known[id];
    if (this[id] case final String video when video != refused) {
      return Future.value(video);
    }
    if (!isAllowed() || (known?.isDeclined ?? false)) {
      // Shown with the others, in the settings
      note(original, reason);
      return Future.value();
    }
    if (known != null &&
        known.other == null &&
        known.searched != null &&
        DateTime.now().difference(known.searched!) < _patience) {
      return Future.value();
    }
    return _running[id] ??= _find(original, reason).whenComplete(() {
      _running.remove(id);
    });
  }

  Future<String?> _find(Track original, String? reason) async {
    final String id = original.id!;
    final Set<String?> refused = {id, ...?_refused[id]};
    Track? other;
    for (final Track track in (await search(original))
        .where((t) => !refused.contains(t.id))
        .take(_checked)) {
      final String? answer = await refusal(track.id!);
      if (answer == null) {
        other = track;
        break;
      }
      if (answer == 'network' || answer == 'blocked') {
        throw StateError('Other versions of $id not checked: $answer');
      }
    }
    // The user may have decided in the meantime
    final Refused? now = _known[id];
    if (now != null && (now.isDeclined || now.isChosen && this[id] != null)) {
      if (!refused.contains(now.other?.id)) return this[id];
    }
    final Refused about = Refused(
      original: original,
      reason: reason ?? now?.reason,
      other: other,
      searched: DateTime.now(),
    );
    _put(about);
    if (other != null) {
      Logger.root.info('$id is refused ($reason): ${other.id} instead');
      _found.add(about);
    }
    return other?.id;
  }

  /// The user says where to read it.
  void choose(Track original, Track other) => _put(Refused(
        original: original,
        reason: _known[original.id]?.reason,
        other: other,
        isChosen: true,
      ));

  /// The user prefers nothing to another version.
  void decline(Track original) => _put(Refused(
        original: original,
        reason: _known[original.id]?.reason,
        isDeclined: true,
      ));

  /// The app looks again, as if it was the first time.
  void reset(String id) {
    _refused.remove(id);
    if (_known.remove(id) != null) _changed();
  }

  /// The user asks again: what was not there may be there now.
  void retry() {
    bool isIt(Refused about) => about.other == null && !about.isDeclined;
    if (!_known.values.any(isIt)) return;
    _known.removeWhere((_, about) => isIt(about));
    _changed();
  }
}

/// What has to be the same.
MusicMatch matchOf(Track track) => MusicMatch(
  id: track.id,
  title: track.title ?? '',
  artists: [for (final Artist a in track.artists ?? const []) ?a.name],
  duration: track.duration == Duration.zero ? null : track.duration,
  item: track,
);

/// Another recording is worse than none. Two services round a length their own
/// way, and a remaster is a second shorter: more than that is something else.
const Duration _gap = Duration(seconds: 3);

final RegExp _censored =
    RegExp(r'\b(clean|censored|radio edit)\b', caseSensitive: false);

/// Those of [songs] and [videos] that are the same recording as [original], the
/// most alike first. Songs come before videos, where it can start later.
///
/// All has to be the same: the whole title, an artist, and the length, which has
/// to be known. A video has to come from the artist.
List<Track> sameRecordings(
  Track original, {
  required Iterable<Track> songs,
  required Iterable<Track> videos,
}) {
  final MusicMatch wanted = matchOf(original);
  if (wanted.duration == null || wanted.artists.isEmpty) return const [];

  bool isAsLong(Track track) =>
      track.duration != Duration.zero &&
      (wanted.duration! - track.duration).abs() <= _gap;

  String nameOf(String title) => ParsedTitle(title).words.join(' ');
  final String name = nameOf(wanted.title);
  int? score(MusicMatch found) =>
      nameOf(found.title) == name ? scoreMatch(wanted, found) : null;

  /// The version for the radios has the same title, the same length, and holes
  bool isCensored(Track track) =>
      (original.explicit ?? false) && _censored.hasMatch(track.title ?? '');

  List<Track> best(Iterable<(Track, int?)> scored) {
    final List<(Track, int)> kept = [
      for (final (Track track, int? score) in scored)
        if (score != null) (track, score),
    ];
    // Among equals, the first of the search
    final Map<Track, int> places = {
      for (final (int i, (Track track, _)) in kept.indexed) track: i,
    };
    kept.sort((a, b) =>
        a.$2 != b.$2 ? b.$2 - a.$2 : places[a.$1]! - places[b.$1]!);
    return [for (final (Track track, _) in kept) track];
  }

  int? scoreSong(Track song) {
    if (!isAsLong(song) || isCensored(song)) return null;
    if ((original.explicit ?? false) && !(song.explicit ?? false)) return null;
    return score(matchOf(song));
  }

  final Set<String> artists = wanted.artists.map(artistKey).toSet();
  int? scoreVideo(Track video) {
    if (!isAsLong(video) || isCensored(video)) return null;
    final List<String> by = matchOf(video).artists;
    if (!by.map(artistKey).any(artists.contains)) return null;
    return songsOfVideo(video.title ?? '', artists: by, duration: video.duration)
        .map(score)
        .nonNulls
        .fold<int?>(null, (a, b) => a == null || b > a ? b : a);
  }

  final Set<String?> seen = {wanted.id};
  return [
    ...best([for (final Track t in songs) (t, scoreSong(t))]),
    ...best([for (final Track t in videos) (t, scoreVideo(t))]),
  ].where((t) => seen.add(t.id)).toList();
}
