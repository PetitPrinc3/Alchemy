import 'definitions.dart';
import 'youtube_podcasts.dart';

/// Which podcasts the user wants to hear about, and how often to look.
class EpisodeAlerts {
  const EpisodeAlerts({
    this.all = false,
    this.exceptions = const {},
    this.hours = 3,
    this.onWifi = false,
  });

  factory EpisodeAlerts.fromJson(Map<String, dynamic> json) => EpisodeAlerts(
    all: json['all'] == true,
    exceptions: {
      for (final Object? id in json['exceptions'] as List? ?? const []) '$id',
    },
    hours: (json['hours'] as num?)?.toInt() ?? 3,
    onWifi: json['onWifi'] == true,
  );

  /// Those followed later, too
  final bool all;

  /// Podcasts for which it is the other way around
  final Set<String> exceptions;

  /// Between two checks. Android may wait longer.
  final int hours;
  final bool onWifi;

  static const List<int> everyHours = [1, 3, 6, 24];

  Map<String, dynamic> toJson() => {
    'all': all,
    'exceptions': exceptions.toList(),
    'hours': hours,
    'onWifi': onWifi,
  };

  bool isOn(String? showId) =>
      showId != null && all != exceptions.contains(showId);

  EpisodeAlerts copyWith({
    bool? all,
    Set<String>? exceptions,
    int? hours,
    bool? onWifi,
  }) => EpisodeAlerts(
    all: all ?? this.all,
    exceptions: exceptions ?? this.exceptions,
    hours: hours ?? this.hours,
    onWifi: onWifi ?? this.onWifi,
  );

  EpisodeAlerts set(String showId, bool isOn) => copyWith(
    exceptions: isOn == all
        ? exceptions.difference({showId})
        : {...exceptions, showId},
  );

  /// Every podcast at once, whatever was chosen for each.
  EpisodeAlerts setAll(bool value) =>
      copyWith(all: value, exceptions: const {});

  static String? _addressOf(Show show) => YouTubePodcasts.owns(show.id)
      ? YouTubePodcasts.listOf(show.id!)
      : show.feed;

  /// What the Android side needs to look by itself, see `EpisodeCheck.java`.
  /// [latestOf] gives the last episodes that the app knows of a podcast: those
  /// are not new for the user.
  Map<String, Object?> request(
    List<Show> followed, {
    required List<ShowEpisode> Function(String showId) latestOf,
    required String agent,
  }) => {
    'hours': hours,
    'wifi': onWifi,
    'agent': agent,
    'shows': [
      for (final Show show in followed)
        // Without an address, it was not found yet: it comes from another service
        if (_addressOf(show) case final String address when isOn(show.id))
          {
            'id': show.id,
            'name': show.name ?? '',
            'feed': address,
            'image': show.image?.thumb ?? '',
            // YouTube does not tell the exact date of an episode
            if (YouTubePodcasts.owns(show.id))
              'seen': [
                for (final ShowEpisode e in latestOf(show.id!)) ?e.id,
              ],
            'last': latestOf(show.id!).fold<int>(0, (last, episode) {
              final int date = episode.date?.millisecondsSinceEpoch ?? 0;
              return date > last ? date : last;
            }),
          },
    ],
  };
}
