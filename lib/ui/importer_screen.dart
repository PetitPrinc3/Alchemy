import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluttericon/font_awesome5_icons.dart';
import 'package:logging/logging.dart';
import 'package:spotify/spotify.dart' as spotify;
import 'package:url_launcher/url_launcher_string.dart';

import '../api/definitions.dart';
import '../api/importer.dart';
import '../api/spotify.dart';
import '../fonts/line_icons.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'elements.dart';
import 'menu.dart';
import 'theme.dart';
import 'tiles.dart';

/// Chooses a service, or shows the import that is running.
Future<void> openImporter(BuildContext context) async {
  if (importer.done || importer.busy) {
    return push(context, const ImporterStatusScreen());
  }
  final String? source = await chooseOne<String>(
    context,
    title: 'Import playlists'.i18n,
    selected: null,
    choices: [
      Choice(
        'spotify',
        'Spotify',
        icon: FontAwesome5.spotify,
        subtitle:
            'Your playlists, or any link. Requires a free developer key.'.i18n,
      ),
      Choice(
        'other',
        'TuneMyMusic',
        icon: LineIcons.link,
        subtitle: 'Apple Music, YouTube and many more, in the browser.'.i18n,
      ),
    ],
  );
  if (source == 'other') {
    await launchUrlString('https://tunemymusic.com/transfer');
  } else if (source == 'spotify' && context.mounted) {
    await push(context, const SpotifyLogin());
  }
}

class ImporterStatusScreen extends StatefulWidget {
  const ImporterStatusScreen({super.key});

  @override
  State<ImporterStatusScreen> createState() => _ImporterStatusScreenState();
}

class _ImporterStatusScreenState extends State<ImporterStatusScreen> {
  late bool _isDone = importer.done;
  StreamSubscription<dynamic>? _updates;

  @override
  void initState() {
    super.initState();
    // Seen: the next visit starts a new import
    importer.done = false;
    if (_isDone) return;
    _updates = importer.updateStream.listen((_) {
      if (!mounted) return;
      setState(() {
        if (!importer.done) return;
        _isDone = true;
        importer.done = false;
      });
    });
  }

  @override
  void dispose() {
    _updates?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final int total = importer.tracks.length;
    final int checked = importer.ok + importer.error;
    final Playlist? playlist = importer.playlist;
    return Scaffold(
      appBar: FreezerAppBar(_isDone ? 'Import done'.i18n : 'Importing...'.i18n),
      body: ListView.builder(
        itemCount: total + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(importer.title, style: displayStyle(19)),
                  const SizedBox(height: 6),
                  Text(
                    '%s of %s tracks found'
                        .i18n
                        .replaceFirst('%s', '${importer.ok}')
                        .replaceFirst('%s', '$total'),
                    style: TextStyle(
                      color: AlchemyPalette.of(context).secondaryText,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (!_isDone)
                    LinearProgressIndicator(
                      value: total == 0 ? null : checked / total,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                    )
                  else if (playlist != null)
                    PillButton(
                      'Open the playlist'.i18n,
                      onPressed: () => openItem(context, playlist),
                    ),
                ],
              ),
            );
          }
          if (i == total + 1) return const MiniBarSpace();
          final ImporterTrack track = importer.tracks[i - 1];
          return GroupRow(
            title: track.title,
            subtitle: track.artists.join(', '),
            trailing: switch (track.state) {
              TrackImportState.OK => Icon(
                  LineIcons.check,
                  size: 20,
                  color: Theme.of(context).primaryColor,
                ),
              TrackImportState.ERROR => Icon(
                  LineIcons.cross,
                  size: 16,
                  color: Theme.of(context).colorScheme.error,
                  semanticLabel: 'Nothing found'.i18n,
                ),
              TrackImportState.NONE => const SizedBox(width: 20),
            },
          );
        },
      ),
    );
  }
}

/// Asks for the keys of a Spotify app, then lets the user sign in.
class SpotifyLogin extends StatefulWidget {
  const SpotifyLogin({super.key});

  @override
  State<SpotifyLogin> createState() => _SpotifyLoginState();
}

class _SpotifyLoginState extends State<SpotifyLogin> {
  static const String _redirect = 'http://localhost:42069';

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
                'It is free, and gives the two keys asked for below.'.i18n,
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

class SpotifyImporter extends StatefulWidget {
  final SpotifyAPIWrapper session;
  const SpotifyImporter(this.session, {super.key});

  @override
  State<SpotifyImporter> createState() => _SpotifyImporterState();
}

class _SpotifyImporterState extends State<SpotifyImporter> {
  final TextEditingController _url = TextEditingController();
  List<spotify.PlaylistSimple>? _playlists;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    List<spotify.PlaylistSimple> playlists = const [];
    try {
      playlists = List.of(await widget.session.spotify.users
          .playlists(widget.session.me.id ?? '')
          .all());
    } catch (e) {
      Logger.root.warning('Spotify playlists not loaded: $e');
    }
    if (mounted) setState(() => _playlists = playlists);
  }

  Future<void> _importUrl() async {
    setState(() => _isBusy = true);
    try {
      final List<String> uri =
          (await SpotifyScrapper.resolveUrl(_url.text.trim())).split(':');
      if (uri[1] != 'playlist') throw const FormatException();
      final spotify.Playlist playlist =
          await widget.session.spotify.playlists.get(uri[2]);
      await _import(
          playlist.name ?? '', playlist.description ?? '', playlist.id!);
    } catch (e) {
      Logger.root.info('Spotify link refused: $e');
      toast('Invalid/Unsupported URL'.i18n);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _import(String title, String description, String id) async {
    if (!mounted) return;
    setState(() => _isBusy = true);
    try {
      final Iterable<spotify.Track> all = await widget.session.spotify.playlists
          .getTracksByPlaylistId(id)
          .all();
      await importer.start(title, description, [
        for (final spotify.Track track in all)
          if (track.name != null)
            ImporterTrack(
              track.name!,
              [for (final artist in track.artists ?? []) artist.name ?? ''],
              isrc: track.externalIds?.isrc,
            ),
      ]);
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (context) => const ImporterStatusScreen()));
    } catch (e) {
      Logger.root.warning('Import failed: $e');
      toast('$e');
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<spotify.PlaylistSimple>? playlists = _playlists;
    return AlchemyPage(
      title: widget.session.me.displayName ?? 'Spotify',
      children: [
        if (_isBusy) const LinearProgressIndicator(minHeight: 2),
        Group(
          children: [
            SwitchRow(
              icon: LineIcons.download,
              title: 'Download imported tracks'.i18n,
              value: importer.download,
              onChanged: (v) => setState(() => importer.download = v),
            ),
          ],
        ),
        SectionTitle('Import playlists by URL'.i18n),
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
                      hintText: 'https://open.spotify.com/…'),
                  onSubmitted: (_) => _importUrl(),
                ),
              ),
              const SizedBox(width: 10),
              PillButton('Import'.i18n, onPressed: _isBusy ? null : _importUrl),
            ],
          ),
        ),
        SectionTitle('Your Playlists'.i18n),
        if (playlists == null) const LoadingRows(),
        for (final spotify.PlaylistSimple playlist
            in playlists ?? const <spotify.PlaylistSimple>[])
          MediaRow(
            image: ImageDetails(fullUrl: playlist.images?.firstOrNull?.url),
            title: playlist.name ?? '',
            subtitle: playlist.owner?.displayName,
            onTap: _isBusy
                ? null
                : () => _import(playlist.name ?? '',
                    playlist.description ?? '', playlist.id!),
          ),
      ],
    );
  }
}
