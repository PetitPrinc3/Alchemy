import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api/definitions.dart';
import '../api/phone_library.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/text_search.dart';
import 'components.dart';
import 'detail_page.dart';
import 'elements.dart';
import 'item_lists.dart';
import 'menu.dart';
import 'theme.dart';
import 'tiles.dart';

enum _Kind { tracks, albums, artists, folders, playlists }

enum _Order { title, artist, added }

/// Shuffles all the music of the phone.
Future<void> shufflePhone() async {
  final List<Track> tracks = phoneLibrary.tracks..shuffle();
  if (tracks.isEmpty) return;
  // Enough for days: a whole collection would take a while to queue
  await playPhoneTracks(tracks.take(1000).toList(), tracks.first);
}

Future<void> playPhoneTracks(List<Track> tracks, Track first,
        {String? title}) =>
    GetIt.I<AudioPlayerHandler>().playFromTrackList(
      tracks,
      first.id ?? '',
      QueueSource(text: title ?? 'On this phone'.i18n, source: 'phone'),
    );

/// The music files of the phone, without Deezer.
class PhoneScreen extends StatefulWidget {
  const PhoneScreen({super.key});

  @override
  State<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends State<PhoneScreen> {
  final TextEditingController _filter = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  _Kind _kind = _Kind.tracks;
  _Order _order = _Order.title;
  bool _canAsk = true;
  bool _isAsking = false;

  /// Sorted once, not at each frame
  List<Track>? _sorted;

  @override
  void initState() {
    super.initState();
    phoneLibrary.addListener(_onChange);
    // The permission may have been given in the settings of the system
    _lifecycle = AppLifecycleListener(onResume: () {
      if (phoneLibrary.isAllowed != true) refreshPhoneMusic();
    });
  }

  @override
  void dispose() {
    phoneLibrary.removeListener(_onChange);
    _lifecycle.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() => _sorted = null);
  }

  Future<void> _ask() async {
    if (_isAsking) return;
    setState(() => _isAsking = true);
    final bool canAsk = await askForPhoneMusic();
    if (!mounted) return;
    setState(() {
      _isAsking = false;
      _canAsk = canAsk;
    });
  }

  List<Track> _tracks() => _sorted ??= switch (_order) {
        _Order.title => phoneLibrary.tracks,
        _Order.artist => _by((t) => normalizeText(t.artistString ?? '')),
        _Order.added => phoneLibrary.tracks
          ..sort((a, b) => (b.addedDate ?? 0).compareTo(a.addedDate ?? 0)),
      };

  static List<Track> _by(String Function(Track track) key) {
    final List<(String, int, Track)> list = [
      for (final (int i, Track t) in phoneLibrary.tracks.indexed) (key(t), i, t),
    ]..sort((a, b) =>
        a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return [for (final (_, _, Track t) in list) t];
  }

  static String _textOf(Object item) => switch (item) {
        Track() => '${item.title} ${item.artistString} ${item.album?.title}',
        Album() => '${item.title} ${item.artistString}',
        Artist() => item.name ?? '',
        PhoneFolder() => item.name,
        Playlist() => item.title ?? '',
        _ => '',
      };

  List<Object> _shown() {
    final List<Object> items = switch (_kind) {
      _Kind.tracks => _tracks(),
      _Kind.albums => phoneLibrary.albums,
      _Kind.artists => phoneLibrary.artists,
      _Kind.folders => phoneLibrary.folders,
      _Kind.playlists => phoneLibrary.playlists,
    };
    final String filter = normalizeText(_filter.text);
    return filter.isEmpty
        ? items
        : [
            for (final Object item in items)
              if (matchScore(filter, normalizeText(_textOf(item))) > 0) item,
          ];
  }

  Future<void> _chooseOrder() async {
    final _Order? order = await chooseOne<_Order>(
      context,
      title: 'Sort'.i18n,
      selected: _order,
      choices: [
        Choice(_Order.title, 'Alphabetic'.i18n),
        Choice(_Order.artist, 'Artist'.i18n),
        Choice(_Order.added, 'Recently added'.i18n),
      ],
    );
    if (order == null || !mounted) return;
    setState(() {
      _order = order;
      _sorted = null;
    });
  }

  Future<void> _showOptions() => showAlchemySheet<void>(
        context,
        title: 'On this phone'.i18n,
        children: (context) => [
          ListenableBuilder(
            listenable: phoneLibrary,
            builder: (context, _) => Column(
              children: [
                SwitchRow(
                  icon: LineIcons.clock,
                  title: 'Show short files'.i18n,
                  subtitle: 'Under 30 seconds: sounds, voice messages...'.i18n,
                  value: phoneLibrary.hasShort,
                  onChanged: phoneLibrary.setHasShort,
                ),
                for (final String folder in phoneLibrary.hiddenFolders)
                  GroupRow(
                    icon: LineIcons.folder,
                    title: PhoneFolder(folder, const []).name,
                    subtitle: 'Hidden folder'.i18n,
                    value: 'Show'.i18n,
                    onTap: () => phoneLibrary.setHidden(folder, false),
                  ),
                GroupRow(
                  icon: LineIcons.refresh,
                  title: 'Look for new files'.i18n,
                  trailing: const SizedBox.shrink(),
                  onTap: () {
                    Navigator.of(context).pop();
                    refreshPhoneMusic();
                  },
                ),
              ],
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: FreezerAppBar(
          'On this phone'.i18n,
          actions: [
            if (phoneLibrary.isAllowed ?? false)
              IconButton(
                icon: Icon(
                  LineIcons.settings,
                  semanticLabel: 'Settings'.i18n,
                ),
                onPressed: _showOptions,
              ),
          ],
        ),
        body: switch (phoneLibrary.isAllowed) {
          null => ListView(children: const [LoadingRows()]),
          false => _permission(),
          true => _list(),
        },
      );

  Widget _permission() => StatusView(
        icon: LineIcons.phone,
        title: 'Your own music'.i18n,
        message: _canAsk
            ? 'Alchemy can also play the music files of this phone, next to Deezer. The files never leave it.'
                .i18n
            : 'Android no longer asks for this permission. Allow access to music in the settings of the app.'
                .i18n,
        action: _isAsking
            ? null
            : _canAsk
                ? 'Allow access'.i18n
                : 'Open the settings'.i18n,
        onAction: _canAsk ? _ask : openAppSettings,
      );

  Widget _list() {
    if (phoneLibrary.isEmpty && phoneLibrary.playlists.isEmpty) {
      return Refreshable(
        refreshPhoneMusic,
        child: ListView(
          children: [
            StatusView(
              icon: LineIcons.phone,
              title: 'No music on this phone'.i18n,
              message:
                  'Copy files to the Music folder: they will show up here on their own.'
                      .i18n,
              action: 'Look for new files'.i18n,
              onAction: refreshPhoneMusic,
            ),
          ],
        ),
      );
    }
    final List<Object> shown = _shown();
    return Refreshable(
      refreshPhoneMusic,
      child: Scrollbar(
        interactive: true,
        child: ListView.builder(
          itemCount: shown.length + 2,
          itemBuilder: (context, i) {
            if (i == 0) return _header();
            if (i <= shown.length) return _row(shown[i - 1], shown);
            return Column(children: [
              if (shown.isEmpty)
                _kind == _Kind.playlists && _filter.text.isEmpty
                    ? StatusView(
                        icon: LineIcons.note_list,
                        title: 'No playlists yet'.i18n,
                        message:
                            'Those made here stay on this phone. They can mix your files and tracks from Deezer.'
                                .i18n,
                      )
                    : StatusView(
                        icon: LineIcons.search,
                        title: 'Nothing found'.i18n,
                      ),
              const MiniBarSpace(),
            ]);
          },
        ),
      ),
    );
  }

  Widget _header() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 18),
            child: HeroCard(
              height: 118,
              color: PhoneColors.mint,
              onColor: PhoneColors.onMint,
              signColor: PhoneColors.light,
              sign: LineIcons.note_wave,
              signSize: 170,
              signEnd: 14,
              title: describeTracks(phoneLibrary.trackCount, null),
              subtitle: '%a albums, %b artists'
                  .i18n
                  .replaceFirst('%a', '${phoneLibrary.albums.length}')
                  .replaceFirst('%b', '${phoneLibrary.artists.length}'),
              onShuffle: shufflePhone,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: SearchField(
              controller: _filter,
              hint: 'Search in my files'.i18n,
              onChanged: (_) => setState(() {}),
              action: _kind == _Kind.tracks
                  ? CircleButton(
                      icon: LineIcons.sort,
                      label: 'Sort'.i18n,
                      onPressed: _chooseOrder,
                    )
                  : null,
            ),
          ),
          ChipRow<_Kind>(
            selected: _kind,
            onSelected: (kind) => setState(() {
              _kind = kind;
              _filter.clear();
            }),
            labels: {
              _Kind.tracks: 'Tracks'.i18n,
              _Kind.albums: 'Albums'.i18n,
              _Kind.artists: 'Artists'.i18n,
              _Kind.folders: 'Folders'.i18n,
              _Kind.playlists: 'Playlists'.i18n,
            },
          ),
          const SizedBox(height: 10),
          if (_kind == _Kind.playlists && _filter.text.isEmpty) ...[
            GroupRow(
              icon: LineIcons.plus,
              title: 'Create new playlist'.i18n,
              trailing: const SizedBox.shrink(),
              onTap: () =>
                  MenuSheet().createPlaylist(context, isOnPhone: true),
            ),
            MediaRow(
              image: null,
              cover: const LovedCover(size: 48),
              title: 'Favorites'.i18n,
              subtitle:
                  describeTracks(phoneLibrary.favorites.trackCount, null),
              onTap: () => openItem(context, phoneLibrary.favorites),
            ),
          ],
        ],
      );

  Widget _row(Object item, List<Object> items) => switch (item) {
        Track() => TrackTile(
            item,
            key: ValueKey(item.id),
            showOrigin: false,
            onTap: () => playPhoneTracks(items.cast<Track>(), item),
          ),
        Album() => AlbumTile(item, key: ValueKey(item.id)),
        Artist() => ArtistHorizontalTile(item, key: ValueKey(item.id)),
        Playlist() => PlaylistTile(item, key: ValueKey(item.id)),
        PhoneFolder() => MediaRow(
            key: ValueKey(item.path),
            image: null,
            cover: SignCover(
              icon: LineIcons.folder,
              size: 48,
              color: AlchemyPalette.of(context).raised,
              iconColor: AlchemyPalette.of(context).secondaryText,
            ),
            title: item.name,
            subtitle: describeTracks(item.tracks.length, null),
            onTap: () => push(
              context,
              TrackListScreen(
                item.tracks,
                title: item.name,
                queueSource: QueueSource(text: item.name, source: 'phone'),
              ),
            ),
            onHold: () => _folderMenu(item),
          ),
        _ => const SizedBox.shrink(),
      };

  Future<void> _folderMenu(PhoneFolder folder) => showAlchemySheet<void>(
        context,
        header: SheetHeader(image: null, title: folder.name, subtitle: folder.path),
        children: (context) => [
          GroupRow(
            icon: LineIcons.eye_hidden,
            title: 'Hide this folder'.i18n,
            subtitle: 'It can be shown again from the settings of this page.'.i18n,
            trailing: const SizedBox.shrink(),
            onTap: () {
              Navigator.of(context).pop();
              phoneLibrary.setHidden(folder.path, true);
            },
          ),
        ],
      );
}

/// Of what comes from the phone, as gold is for what is loved.
abstract final class PhoneColors {
  static const Color mint = Color(0xFF7ADBB9);
  static const Color light = Color(0xFFA4EAD1);
  static const Color onMint = Color(0xFF04362A);
}

/// Small sign that a track is a file of the phone.
class PhoneIcon extends StatelessWidget {
  const PhoneIcon({super.key});

  @override
  Widget build(BuildContext context) => Icon(
        LineIcons.phone,
        size: 14,
        color: AlchemyPalette.of(context).brightness == Brightness.dark
            ? PhoneColors.mint
            : const Color(0xFF0E7D5F),
        semanticLabel: 'On this phone'.i18n,
      );
}
