import 'package:path/path.dart' as p;

import '../api/definitions.dart';

/// A name that every file system accepts.
String sanitize(String input) {
  final String name = input
      .replaceAll(RegExp(r'[\/\\\?\*\:\|\"\<\>\u0000-\u001f]'), '')
      .trim()
      // Hidden files, and names that Windows refuses
      .replaceAll(RegExp(r'^\.+|[. ]+$'), '');
  return name.length > 120 ? name.substring(0, 120).trim() : name;
}

/// Where the files of the user go, and how they are called.
class ExportNames {
  const ExportNames({
    required this.folder,
    this.pattern = '%artist% - %title%',
    this.hasArtistFolder = true,
    this.hasAlbumFolder = true,
    this.hasPlaylistFolder = false,
    this.separator = ', ',
  });

  final String folder;

  /// Can also make folders, with "/"
  final String pattern;
  final bool hasArtistFolder;
  final bool hasAlbumFolder;
  final bool hasPlaylistFolder;

  /// Between the artists
  final String separator;

  static final RegExp _variable = RegExp(r'%(0?)(\w+?)%');

  /// Path of a track, without its extension. What is unknown is left out.
  String pathOf(Track track, {Album? album, String? playlist, int? position}) {
    final List<String> artists = [
      for (final Artist a in track.artists ?? const [])
        if (a.name?.isNotEmpty ?? false) a.name!,
    ];
    final String owner = album?.artists?.firstOrNull?.name ??
        track.album?.artists?.firstOrNull?.name ??
        artists.firstOrNull ??
        '';
    final String albumTitle = album?.title ?? track.album?.title ?? '';
    final String date = album?.releaseDate ?? track.album?.releaseDate ?? '';
    String fill(String text) => text.replaceAllMapped(_variable, (match) {
          final int? number = switch (match[2]) {
            'trackNumber' => track.trackNumber,
            'playlistTrackNumber' => position,
            _ => null,
          };
          if (number != null) {
            return '$number'.padLeft(match[1]!.isEmpty ? 1 : 2, '0');
          }
          return sanitize(switch (match[2]) {
            'title' => track.title ?? '',
            'artist' => artists.firstOrNull ?? '',
            'artists' => artists.join(separator),
            'feats' => artists.skip(1).join(separator),
            'album' => albumTitle,
            'albumArtist' => owner,
            'year' => date.length >= 4 ? date.substring(0, 4) : date,
            'date' => date,
            _ => '',
          });
        });

    final List<String> parts = [
      if (hasPlaylistFolder && playlist != null) sanitize(playlist),
      if (hasArtistFolder) sanitize(owner),
      if (hasAlbumFolder) sanitize(albumTitle),
      for (final String part in pattern.split('/')) sanitize(fill(part)),
    ]..removeWhere((part) => part.isEmpty);
    // Never without a name
    if (fill(pattern).trim().isEmpty) parts.add(track.id ?? 'track');
    return p.joinAll([folder, ...parts]);
  }
}
