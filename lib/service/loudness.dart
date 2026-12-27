import 'package:alchemy_surfaces/sound.dart';
import 'package:audio_service/audio_service.dart';
import 'package:logging/logging.dart';

import '../api/phone_library.dart';
import '../api/version_finder.dart';
import '../api/waiting.dart';
import '../api/youtube_podcasts.dart';

final LoudnessFinder loudnessFinder = LoudnessFinder();

/// Finds how loud things are, to play them all at the same volume. YouTube says
/// it along with the address of the audio, and some programs write it in the
/// files they make.
class LoudnessFinder {
  static const Duration _patience = Duration(minutes: 2);

  final SoundBridge _native = SoundBridge();
  final Map<String, Future<double?>> _asked = {};

  /// In LUFS, or null if nobody knows.
  Future<double?> of(MediaItem item) {
    // Not found yet, or an extract without its name
    if (Waiting.owns(item.id) || item.id == '0') return Future.value();
    return _asked[item.id] ??= _find(item).then((loudness) {
      // Without a network for instance: asked again later, not at once
      if (loudness == null) {
        Future<void>.delayed(_patience, () => _asked.remove(item.id)).ignore();
      }
      return loudness;
    });
  }

  Future<double?> _find(MediaItem item) async {
    try {
      if (PhoneLibrary.owns(item.id)) {
        final String? address = phoneLibrary.uriOf(item.id) ??
            item.extras?['uri'] as String?;
        final int? file = int.tryParse('$address'.split('/').last);
        return file == null ? null : await _native.fileLoudness(file);
      }
      final String? episode = item.extras?['showUrl'] as String?;
      final String? video = episode == null
          ? otherVersions[item.id] ?? item.id
          : YouTubePodcasts.videoOf(episode);
      // The feeds of podcasts say nothing about it
      if (video == null) return null;
      return await _native.loudness(id: item.id, video: video);
    } catch (e) {
      Logger.root.info('Level of ${item.id} unknown: $e');
      return null;
    }
  }
}
