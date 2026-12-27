import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../api/catalog.dart';
import '../api/definitions.dart';
import '../api/library_finder.dart';
import '../api/music_pages.dart';
import '../api/user_library.dart';
import '../api/waiting.dart';
import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'menu.dart';
import 'tiles.dart';

/// Lets the user say which track of YouTube Music is the one of the library:
/// nothing was found for it, or it is the wrong version.
Future<void> chooseVersion(BuildContext context, Track track) =>
    push(context, VersionsScreen(track));

class VersionsScreen extends StatefulWidget {
  final Track track;

  /// What to do with the choice. By default, it takes the place of the track in
  /// the library.
  final Future<void> Function(Track found)? onChosen;
  const VersionsScreen(this.track, {this.onChosen, super.key});

  @override
  State<VersionsScreen> createState() => _VersionsScreenState();
}

class _VersionsScreenState extends State<VersionsScreen> {
  late final TextEditingController _query = TextEditingController(
    text: [
      widget.track.artists?.firstOrNull?.name,
      widget.track.title,
    ].where((s) => s?.isNotEmpty ?? false).join(' '),
  );
  List<Track>? _found;
  bool _hasFailed = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final String query = _query.text.trim();
    if (query.isEmpty) return setState(() => _found = const []);
    setState(() {
      _found = null;
      _hasFailed = false;
    });
    try {
      // Videos too: live recordings and covers are often nowhere else
      final (List<Track> songs, List<Object> all) = await (
        catalog.searchOnly<Track>(query, MusicFilter.songs),
        catalog.music.search(query),
      ).wait;
      if (!mounted || query != _query.text.trim()) return;
      final Map<String?, Track> found = {
        for (final Track t in [...songs, ...all.whereType<Track>()]) t.id: t,
      };
      // The one that YouTube refuses is no choice
      if (widget.onChosen != null) found.remove(widget.track.id);
      setState(() => _found = found.values.toList());
    } catch (e) {
      Logger.root.info('Versions not loaded: $e');
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  void _choose(Track found) {
    final String id = widget.track.id!;
    if (widget.onChosen case final Future<void> Function(Track) choose) {
      unawaited(choose(found));
      toast('This version plays from now on'.i18n);
      Navigator.of(context).pop();
      return;
    }
    Waiting.owns(id) ? waiting.choose(id, found) : userLibrary.swap(id, found);
    toast('%s is in your library'.i18n.replaceFirst('%s', found.title ?? ''));
    Navigator.of(context).pop();
  }

  Future<void> _forget() async {
    await userLibrary.forget(widget.track.id!);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final List<Track>? found = _found;
    return AlchemyPage(
      title: 'Choose the version'.i18n,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 10),
          child: SearchField(
            controller: _query,
            hint: 'Artist and title'.i18n,
            onChanged: (_) {},
            onSubmitted: (_) => _search(),
          ),
        ),
        if (_hasFailed)
          StatusView.unavailable(onRetry: _search)
        else if (found == null)
          const LoadingRows()
        else if (found.isEmpty)
          StatusView(
            icon: LineIcons.search,
            title: 'Nothing found'.i18n,
            message: 'Try with fewer words, or another spelling.'.i18n,
          )
        else
          for (final Track track in found)
            MediaRow(
              key: ValueKey(track.id),
              image: track.image,
              title: track.title ?? '',
              subtitle: [
                track.artistString,
                track.album?.title,
              ].where((s) => s?.isNotEmpty ?? false).join(', '),
              trailing: Padding(
                padding: const EdgeInsets.only(left: 10, right: 9),
                child: Text(
                  track.duration == Duration.zero
                      ? ''
                      : track.durationString ?? '',
                ),
              ),
              onTap: () => _choose(track),
            ),
        if (Waiting.owns(widget.track.id))
          Group(
            children: [
              GroupRow(
                icon: LineIcons.trash,
                title: 'Remove it from the library'.i18n,
                isDestructive: true,
                onTap: _forget,
              ),
            ],
          ),
      ],
    );
  }
}

/// Tracks of other services that are not on YouTube Music, or not under the same
/// name.
class MissingTracksScreen extends StatelessWidget {
  const MissingTracksScreen({super.key});

  Future<void> _retry(List<Track> tracks) async {
    waiting.retry([for (final Track t in tracks) t.id!]);
    try {
      await waiting.findAll(tracks);
    } catch (e) {
      Logger.root.info('Not looked for again: $e');
      toast('Please check your connection and try again later...'.i18n);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([waiting, userLibrary]),
    builder: (context, _) {
      final List<Track> tracks = userLibrary.missingTracks;
      return AlchemyPage(
        title: 'Tracks not found'.i18n,
        children: [
          if (tracks.isEmpty)
            StatusView(
              icon: LineIcons.check,
              title: 'Everything was found'.i18n,
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 8),
              child: Text(
                'They keep their place in your playlists. Tap one to choose what plays instead.'
                    .i18n,
                style: const TextStyle(fontSize: 14.5, height: 1.4),
              ),
            ),
            for (final Track track in tracks)
              TrackTile(track, key: ValueKey(track.id)),
            Padding(
              padding: const EdgeInsets.all(pageMargin),
              child: PillButton(
                'Look for them again'.i18n,
                icon: LineIcons.refresh,
                isQuiet: true,
                onPressed: () => _retry(tracks),
              ),
            ),
          ],
        ],
      );
    },
  );
}
