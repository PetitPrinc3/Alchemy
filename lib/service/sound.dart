import 'dart:math';

// How things sound, in numbers. Nothing here plays anything.

// ---- The same volume for everything ----

/// Level that everything is brought down to, in LUFS. The one of YouTube, of
/// Spotify and of Deezer, give or take one.
const double targetLoudness = -14;

/// Of a track that nobody measured: what records are at today, more or less.
const double usualLoudness = -10;

/// Volume that a track of this loudness needs, from 0 to 1.
///
/// Only ever lower: louder than on the record, its peaks would be cut. What is
/// quieter than the target stays as it is.
double volumeFor(double? loudness, {double unknown = usualLoudness}) {
  final double gain = targetLoudness - (loudness ?? unknown);
  // Beyond that, it is more likely a mistake than a loud track
  return gain >= 0 ? 1 : pow(10, max(gain, -15) / 20).toDouble();
}

// ---- One track into the next ----

/// Volumes of the track that ends and of the one that begins, [progress] going
/// from 0 to 1. Together they stay as loud all along.
(double leaving, double coming) fadeAt(double progress) {
  final double angle = progress.clamp(0.0, 1.0) * pi / 2;
  return (cos(angle), sin(angle));
}

/// How long one track fades into the next, or null when it is better not to: a
/// third of the shorter one at most, nothing for a jingle.
Duration? fadeBetween(Duration? now, Duration? next, {required int seconds}) {
  if (seconds <= 0 || now == null) return null;
  final Duration shorter =
      next == null || next == Duration.zero || next > now ? now : next;
  if (shorter < const Duration(seconds: 20)) return null;
  final Duration most = shorter ~/ 3;
  final Duration asked = Duration(seconds: seconds);
  return asked < most ? asked : most;
}

// ---- Equalizer ----

/// Curves ready to use. The values are gains in decibels, at the frequencies of
/// [frequencies].
enum SoundCurve {
  flat([0, 0, 0, 0, 0]),
  bass([6, 4, 0, 0, 0]),
  treble([0, 0, 0, 3, 5]),
  voice([-3, -1, 3, 4, 1]),
  rock([4, 1, -1, 2, 4]),
  electro([5, 2, -1, 1, 4]),
  acoustic([3, 1, 0, 2, 3]),

  /// At low volume, the ear loses the lowest and the highest sounds first
  quiet([6, 3, 0, 1, 4]);

  const SoundCurve(this.gains);

  static const List<double> frequencies = [60, 230, 910, 3600, 14000];

  final List<double> gains;
}

/// What the user chose for the equalizer.
class EqualizerChoice {
  const EqualizerChoice({
    this.isOn = false,
    this.curve = SoundCurve.flat,
    this.own = const {},
  });

  final bool isOn;

  /// Null for the one drawn by hand
  final SoundCurve? curve;

  /// Drawn by hand: gains in decibels, by frequency. Kept with the frequencies
  /// because another phone may have other bands.
  final Map<double, double> own;

  EqualizerChoice copyWith({
    bool? isOn,
    SoundCurve? Function()? curve,
    Map<double, double>? own,
  }) =>
      EqualizerChoice(
        isOn: isOn ?? this.isOn,
        curve: curve == null ? this.curve : curve(),
        own: own ?? this.own,
      );

  /// Gains for the bands of this phone.
  List<double> gainsAt(List<double> centers) {
    final SoundCurve? curve = this.curve;
    final Map<double, double> points = curve == null
        ? own
        : Map.fromIterables(SoundCurve.frequencies, curve.gains);
    final List<MapEntry<double, double>> sorted = points.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return [for (final double center in centers) _gainAt(sorted, center)];
  }

  /// On the line between two points, octaves being as wide as each other.
  static double _gainAt(List<MapEntry<double, double>> points, double hertz) {
    if (points.isEmpty) return 0;
    if (hertz <= points.first.key) return points.first.value;
    for (int i = 1; i < points.length; i++) {
      final MapEntry<double, double> low = points[i - 1];
      final MapEntry<double, double> high = points[i];
      if (hertz > high.key) continue;
      final double way = log(hertz / low.key) / log(high.key / low.key);
      return low.value + (high.value - low.value) * way;
    }
    return points.last.value;
  }

  factory EqualizerChoice.fromJson(Map<String, dynamic> json) {
    final String? name = json['curve'] as String?;
    return EqualizerChoice(
      isOn: json['isOn'] as bool? ?? false,
      curve: name == 'own'
          ? null
          : SoundCurve.values.asNameMap()[name] ?? SoundCurve.flat,
      own: {
        for (final MapEntry(:key, :value)
            in (json['own'] as Map<String, dynamic>? ?? const {}).entries)
          double.parse(key): (value as num).toDouble(),
      },
    );
  }

  Map<String, dynamic> toJson() => {
        'isOn': isOn,
        'curve': curve?.name ?? 'own',
        'own': {
          for (final MapEntry(:key, :value) in own.entries) '$key': value,
        },
      };
}

// ---- Speed of the podcasts ----

const double slowestSpeed = 0.5;
const double fastestSpeed = 3;

/// Steps of a tenth, without what the additions leave behind them.
double speedOf(double value) =>
    (value.clamp(slowestSpeed, fastestSpeed) * 10).round() / 10;
