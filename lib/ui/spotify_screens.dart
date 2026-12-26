import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:spotify/spotify.dart' as spotify;
import 'package:url_launcher/url_launcher_string.dart';

import '../api/catalog.dart';
import '../api/deezer_import.dart';
import '../api/definitions.dart';
import '../api/music_links.dart';
import '../api/spotify.dart';
import '../api/waiting.dart';
import '../exports/foreign_library.dart';
import '../fonts/line_icons.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/track_match.dart';
import 'components.dart';
import 'elements.dart';
import 'menu.dart';
import 'migration_screen.dart';
import 'tiles.dart';

/// Asks for the keys of a Spotify app, then lets the user sign in.
class SpotifyLogin extends StatefulWidget {
  const SpotifyLogin({super.key});

  @override
  State<SpotifyLogin> createState() => _SpotifyLoginState();
}

class _SpotifyLoginState extends State<SpotifyLogin> {
  static const String _redirect = SpotifyAPIWrapper.redirect;

  final SpotifyAPIWrapper _spotify = SpotifyAPIWrapper();
  late final TextEditingController _id =
      TextEditingController(text: settings.spotifyClientId);
  late final TextEditingController _secret =
      TextEditingController(text: settings.spotifyClientSecret);
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _trySaved();
  }

  @override
  void dispose() {
    _spotify.cancelAuthorize();
    _id.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _trySaved() async {
    try {
      if (await _spotify.trySaved()) _open();
    } catch (e) {
      Logger.root.info('Saved Spotify session not used: $e');
    }
  }

  void _open() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (context) => SpotifyImporter(_spotify)));
  }

  Future<void> _authorize() async {
    setState(() => _isBusy = true);
    try {
      await _spotify.authorize(_id.text.trim(), _secret.text.trim());
      settings.spotifyClientId = _id.text.trim();
      settings.spotifyClientSecret = _secret.text.trim();
      await settings.save();
      _open();
    } catch (e) {
      Logger.root.warning('Spotify refused: $e');
      toast('$e');
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Spotify',
        children: [
          Group(
            title: '1. Create an app at Spotify'.i18n,
            note:
                'For all your playlists, private ones included. Spotify only gives keys to Premium accounts.'
                    .i18n,
            children: [
              GroupRow(
                icon: LineIcons.open_new,
                title: 'Open the developer page'.i18n,
                onTap: () => launchUrlString(
                    'https://developer.spotify.com/dashboard'),
              ),
              GroupRow(
                icon: LineIcons.copy,
                title: 'Copy the Redirect URL'.i18n,
                subtitle: _redirect,
                onTap: () => copyToClipboard(_redirect),
              ),
            ],
          ),
          SectionTitle('2. Enter its keys'.i18n),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _id,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: 'Client ID'.i18n),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _secret,
                  obscureText: true,
                  decoration: InputDecoration(labelText: 'Client Secret'.i18n),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  height: 50,
                  child: _isBusy
                      ? const Center(child: CircularProgressIndicator())
                      : PillButton('Authorize'.i18n, onPressed: _authorize),
                ),
              ],
            ),
          ),
        ],
      );
}

/// The public playlist that a link of Deezer, Spotify or YouTube leads to, or
/// null if it is something else.
Future<(Service, ForeignPlaylist)?> readPlaylistLink(
  String link, {
  SpotifyAPIWrapper? session,
}) async {
  final MusicLink? youtube = readYouTubeLink(link);
  if (youtube != null) {
    if (youtube.type != LinkType.PLAYLIST) return null;
    final Playlist list = await catalog.wholePlaylist(youtube.id!);
    return (
      Service.youtube,
      ForeignPlaylist(list.title ?? 'YouTube', [
        for (final Track track in list.tracks!)
          MusicMatch(
            id: Waiting.videoOf(track).id,
            title: track.title ?? '',
            artists: [for (final Artist a in track.artists ?? []) ?a.name],
            duration: track.duration,
          ),
      ]),
    );
  }
  final ForeignPlaylist? deezer = await readDeezerLink(link);
  if (deezer != null) return (Service.deezer, deezer);
  final List<String>? uri =
      (await SpotifyScrapper.resolveUrl(link))?.split(':');
  if (uri == null || uri[1] != 'playlist') return null;
  return (
    Service.spotify,
    await session?.playlist(uri[2]) ?? await SpotifyScrapper.playlist(uri[2]),
  );
}

/// The link of a public playlist. Works without [session].
class LinkImport extends StatefulWidget {
  final SpotifyAPIWrapper? session;
  const LinkImport({this.session, super.key});

  @override
  State<LinkImport> createState() => _LinkImportState();
}

class _LinkImportState extends State<LinkImport> {
  final TextEditingController _url = TextEditingController();
  bool _isBusy = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    setState(() => _isBusy = true);
    try {
      final (Service service, ForeignPlaylist playlist) =
          await readPlaylistLink(_url.text.trim(), session: widget.session) ??
              (throw const FormatException('Not a playlist'));
      if (mounted) await importPlaylist(context, service, playlist);
    } catch (e) {
      Logger.root.info('Link refused: $e');
      toast('Invalid/Unsupported URL'.i18n);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isBusy) const LinearProgressIndicator(minHeight: 2),
          SectionTitle('The link of a public playlist'.i18n),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _url,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                        hintText: 'https://www.deezer.com/…'),
                    onSubmitted: (_) => _isBusy ? null : _import(),
                  ),
                ),
                const SizedBox(width: 10),
                PillButton('Import'.i18n, onPressed: _isBusy ? null : _import),
              ],
            ),
          ),
        ],
      );
}

/// The playlists of the user, and any link.
class SpotifyImporter extends StatefulWidget {
  final SpotifyAPIWrapper session;
  const SpotifyImporter(this.session, {super.key});

  @override
  State<SpotifyImporter> createState() => _SpotifyImporterState();
}

class _SpotifyImporterState extends State<SpotifyImporter> {
  List<spotify.PlaylistSimple>? _playlists;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<spotify.PlaylistSimple> playlists = const [];
    try {
      playlists = await widget.session.playlists();
    } catch (e) {
      Logger.root.warning('Spotify playlists not loaded: $e');
    }
    if (mounted) setState(() => _playlists = playlists);
  }

  Future<void> _import(String id) async {
    setState(() => _isBusy = true);
    try {
      final ForeignPlaylist playlist = await widget.session.playlist(id);
      if (mounted) await importPlaylist(context, Service.spotify, playlist);
    } catch (e) {
      Logger.root.warning('Import failed: $e');
      toast('$e');
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final List<spotify.PlaylistSimple>? playlists = _playlists;
    return AlchemyPage(
      title: widget.session.me.displayName ?? 'Spotify',
      children: [
        if (_isBusy) const LinearProgressIndicator(minHeight: 2),
        LinkImport(session: widget.session),
        SectionTitle('Your Playlists'.i18n),
        if (playlists == null) const LoadingRows(),
        for (final spotify.PlaylistSimple playlist
            in playlists ?? const <spotify.PlaylistSimple>[])
          MediaRow(
            image: ImageDetails(fullUrl: playlist.images?.firstOrNull?.url),
            title: playlist.name ?? '',
            subtitle: playlist.owner?.displayName,
            onTap: _isBusy || playlist.id == null
                ? null
                : () => _import(playlist.id!),
          ),
      ],
    );
  }
}
