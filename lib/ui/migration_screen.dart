import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../api/backup.dart';
import '../api/importer.dart';
import '../api/library_finder.dart';
import '../api/user_library.dart';
import '../exports/export_reader.dart';
import '../exports/foreign_library.dart';
import '../fonts/line_icons.dart';
import '../main.dart';
import '../service/sync.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'copies.dart';
import 'menu.dart';
import 'phone_screen.dart';
import 'settings/sync_screen.dart';
import 'spotify_screens.dart';
import 'theme.dart';
import 'tiles.dart';
import 'versions_screen.dart';

/// Where to bring music from.
Future<void> openImporter(BuildContext context) =>
    push(context, const MigrationScreen());

String formatCount(int count, String one, String many) =>
    '$count ${(count == 1 ? one : many).i18n}';

// ---- Reading the files ----

/// What was chosen: a library of another service, or a copy of this one.
typedef _Chosen = ({ForeignLibrary? library, Backup? copy});

typedef _File = ({String name, String? path, Uint8List? bytes});

/// Apart from the interface: years of listening take a few seconds to read.
Future<_Chosen> _readFiles(List<_File> files) async {
  final List<(String, Uint8List)> contents = [
    for (final _File file in files)
      (file.name, file.bytes ?? await File(file.path!).readAsBytes()),
  ];
  if (contents case [(_, final Uint8List bytes)]) {
    final String start = utf8.decode(
      Uint8List.sublistView(bytes, 0, bytes.length.clamp(0, 200)),
      allowMalformed: true,
    );
    if (Backup.isOne(start)) {
      return (library: null, copy: Backup.read(utf8.decode(bytes)));
    }
  }
  return (library: readExports(contents), copy: null);
}

/// What these files hold, ready to be shown. Null if there is no music in them,
/// and the user knows it. They are deleted from the app in any case.
Future<Widget?> readLibraryFiles(List<XFile> files) async {
  try {
    final _Chosen chosen = await compute(_readFiles, <_File>[
      for (final XFile file in files)
        if (file.path.isNotEmpty && File(file.path).existsSync())
          (name: file.name, path: file.path, bytes: null)
        else
          (name: file.name, path: null, bytes: await file.readAsBytes()),
    ]);
    return chosen.copy == null
        ? ReviewScreen(chosen.library!)
        : CopyScreen(chosen.copy!);
  } on FormatException catch (e) {
    Logger.root.info('Files refused: $e');
    toast('There is no music in this file.'.i18n);
  } catch (e, st) {
    Logger.root.warning('Files not read', e, st);
    toast("This file can't be read.".i18n);
  } finally {
    await _forget(files);
  }
  return null;
}

/// Android gives a copy of what is chosen. These files also hold addresses and
/// payments: it does not stay in the app.
Future<void> _forget(List<XFile> files) async {
  try {
    final String copies = (await getTemporaryDirectory()).path;
    for (final XFile file in files) {
      if (p.isWithin(copies, file.path)) await File(file.path).delete();
    }
  } catch (e) {
    Logger.root.info('Copy not deleted: $e');
  }
}

/// A button that lets the user choose files, then shows what is in them.
class _OpenFilesButton extends StatefulWidget {
  const _OpenFilesButton();

  @override
  State<_OpenFilesButton> createState() => _OpenFilesButtonState();
}

class _OpenFilesButtonState extends State<_OpenFilesButton> {
  bool _isReading = false;

  Future<void> _open() async {
    // Every kind of file: phones do not agree on what these ones are
    final List<XFile> files = await openFiles();
    if (files.isEmpty || !mounted) return;
    setState(() => _isReading = true);
    final Widget? page = await readLibraryFiles(files);
    if (!mounted) return;
    setState(() => _isReading = false);
    if (page != null) await push(context, page);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 22, pageMargin, 6),
    child: SizedBox(
      height: 52,
      child: PillButton(
        _isReading ? 'Reading…'.i18n : 'Open the file'.i18n,
        icon: LineIcons.folder,
        onPressed: _isReading ? null : _open,
      ),
    ),
  );
}

// ---- Where from ----

/// One way to get the library out of a service.
class _Way {
  const _Way(this.steps, {this.title, this.address, this.note});

  final String? title;

  /// In their order
  final List<String> steps;

  /// Where the first one happens
  final String? address;
  final String? note;
}

/// What a service allows: the fastest way first.
class _Guide {
  const _Guide({
    required this.name,
    required this.icon,
    required this.color,
    required this.onColor,
    required this.brings,
    required this.ways,
  });

  final String name;
  final IconData icon;
  final Color color;
  final Color onColor;

  /// What comes with it
  final String brings;
  final List<_Way> ways;
}

const String _withHistory = 'With the history, in a few days';

const _Guide _phone = _Guide(
  name: 'Another phone with Alchemy',
  icon: LineIcons.phone,
  color: PhoneColors.mint,
  onColor: PhoneColors.onMint,
  brings: 'Everything: library, history, settings',
  ways: [
    _Way([
      'On the other phone, open Settings, then "Copy and transfer", and send the copy to this one.',
      'Open the file here.',
    ]),
  ],
);

const Map<Service, _Guide> _guides = {
  Service.deezer: _Guide(
    name: 'Deezer',
    icon: LineIcons.equalizer,
    color: Color(0xFFB9A5F5),
    onColor: Color(0xFF241552),
    brings: 'Favorites, playlists, history',
    ways: [
      _Way(
        [
          'In Alchemy 2, signed in to Deezer, open Settings, then "Export my library".',
          'Share the file with this app, or open it here.',
        ],
        title: 'At once, from Alchemy 2',
        note:
            'A public playlist can also come from its link: share it with Alchemy from the Deezer app. Deezer only shows its first tracks.',
      ),
      _Way(
        [
          'On deezer.com, in a browser, open the settings of your account, then "My information", and ask for your personal data.',
          'Deezer prepares an Excel file. It can take several days.',
          'Open the file here, as it is.',
        ],
        title: _withHistory,
        note:
            'This file does not say in which order you loved your favorites. The one of Alchemy 2 does: choose both.',
        address: 'https://www.deezer.com/account',
      ),
    ],
  ),
  Service.spotify: _Guide(
    name: 'Spotify',
    icon: LineIcons.waves,
    color: Color(0xFF7BD389),
    onColor: Color(0xFF0F3A1D),
    brings: 'Library, playlists, history',
    ways: [
      _Way(
        [
          'On exportify.app, sign in to Spotify, then tap "Export All".',
          'Open the ZIP file here: your favorites, albums and playlists are in it.',
        ],
        title: 'In a few minutes, with Exportify',
        address: 'https://exportify.app',
        note:
            'Exportify is a free project whose code is public. It works in your browser, without keeping anything.',
      ),
      _Way(
        [
          'On the privacy page of your account, ask for "Account data". Ask for "Extended streaming history" too: it goes back to your first day, and takes longer.',
          'Spotify sends you a link by email a few days later. Download the ZIP files.',
          'Open them here, together or one after the other.',
        ],
        title: _withHistory,
        address: 'https://www.spotify.com/account/privacy/',
      ),
    ],
  ),
  Service.apple: _Guide(
    name: 'Apple Music',
    icon: LineIcons.double_note,
    color: Color(0xFFFF8AA8),
    onColor: Color(0xFF4B0E22),
    brings: 'Library, playlists, history',
    ways: [
      _Way(
        [
          'In the Music app of a Mac or in iTunes, choose File, Library, Export Library.',
          'Open the file here.',
        ],
        title: 'At once, with a computer',
      ),
      _Way(
        [
          'On privacy.apple.com, ask for a copy of your data, and only choose "Apple Media Services information".',
          'Apple writes to you a few days later. Download the ZIP file.',
          'Open the file here, as it is.',
        ],
        title: _withHistory,
        address: 'https://privacy.apple.com',
      ),
    ],
  ),
  Service.youtube: _Guide(
    name: 'YouTube Music',
    icon: LineIcons.square_play,
    color: Color(0xFFFF9F7C),
    onColor: Color(0xFF4E1A0B),
    brings: 'Library, playlists, history',
    ways: [
      _Way(
        [
          'In YouTube Music, share a playlist with Alchemy. A private one has to be made public or unlisted first.',
        ],
        title: 'At once, one playlist after the other',
      ),
      _Way(
        [
          'On Google Takeout, deselect everything, then choose YouTube and YouTube Music. In its options, only keep the history, the playlists and the songs of your library, and ask for the history in JSON.',
          'Google sends you a link by email. Download the ZIP file.',
          'Open the file here, as it is.',
        ],
        title: 'Everything, in a few hours',
        address: 'https://takeout.google.com',
      ),
    ],
  ),
  Service.other: _Guide(
    name: 'Another app',
    icon: LineIcons.note_list,
    color: Color(0xFF8FB3FF),
    onColor: Color(0xFF10265C),
    brings: 'Any CSV file',
    ways: [
      _Way([
        'Look for an export in your app, or use a site that moves playlists: most of them can make a CSV file.',
        'Open the file here.',
      ]),
    ],
  ),
};

class MigrationScreen extends StatelessWidget {
  const MigrationScreen({super.key});

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: 'Bring your music'.i18n,
    children: [
      const _FindingCard(),
      Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 6),
        child: Text(
          'Each service has to give you a copy of your data. It is read on this phone, and goes nowhere else. No password, no account to link.'
              .i18n,
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: AlchemyPalette.of(context).secondaryText,
          ),
        ),
      ),
      Group(children: [_row(context, _phone)]),
      Group(
        children: [
          for (final MapEntry(key: service, value: guide) in _guides.entries)
            _row(context, guide, service: service),
        ],
      ),
      const LinkImport(),
    ],
  );

  static Widget _row(BuildContext context, _Guide guide, {Service? service}) =>
      GroupRow(
        leading: SignCover(
          icon: guide.icon,
          color: guide.color,
          iconColor: guide.onColor,
          size: 44,
        ),
        title: guide.name.i18n,
        subtitle: guide.brings.i18n,
        onTap: () => push(context, _GuideScreen(guide, service: service)),
      );
}

/// Step by step, for one service.
class _GuideScreen extends StatelessWidget {
  final _Guide guide;
  final Service? service;
  const _GuideScreen(this.guide, {this.service});

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: guide.name.i18n,
    children: [
      for (final (int i, _Way way) in guide.ways.indexed) ...[
        Group(
          title: way.title?.i18n,
          note: way.note?.i18n,
          children: [
            for (final (int i, String step) in way.steps.indexed)
              _StepRow(
                i + 1,
                step.i18n,
                color: guide.color,
                onColor: guide.onColor,
              ),
            if (way.address case final String address)
              GroupRow(
                icon: LineIcons.open_new,
                title: 'Open the page'.i18n,
                subtitle: Uri.parse(address).host,
                onTap: () => launchUrlString(
                  address,
                  mode: LaunchMode.externalApplication,
                ),
              ),
          ],
        ),
        // Right after the first way that gives a file
        if (i == (guide.ways.first.steps.length > 1 ? 0 : 1))
          const _OpenFilesButton(),
      ],
      if (service == Service.spotify)
        Group(
          title: 'With your own key'.i18n,
          children: [
            GroupRow(
              icon: LineIcons.lock,
              title: 'With a key from Spotify'.i18n,
              subtitle: 'For Premium accounts, without the history'.i18n,
              onTap: () => push(context, const SpotifyLogin()),
            ),
          ],
        ),
    ],
  );
}

class _StepRow extends StatelessWidget {
  final int number;
  final String text;
  final Color color;
  final Color onColor;
  const _StepRow(
    this.number,
    this.text, {
    required this.color,
    required this.onColor,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 14,
          backgroundColor: color,
          child: Text(
            '$number',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: onColor,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              text,
              style: const TextStyle(fontSize: 15.5, height: 1.4),
            ),
          ),
        ),
      ],
    ),
  );
}

// ---- What is in the file ----

/// What was found, and what to take of it.
class ReviewScreen extends StatefulWidget {
  final ForeignLibrary library;
  const ReviewScreen(this.library, {super.key});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  bool _tracks = true;
  bool _albums = true;
  bool _artists = true;
  bool _shows = true;
  bool _listens = true;
  late final Set<int> _playlists = {
    for (int i = 0; i < widget.library.playlists.length; i++) i,
  };
  bool _isBusy = false;

  Future<void> _import() async {
    setState(() => _isBusy = true);
    await importer.start(
      widget.library.only(
        tracks: _tracks,
        albums: _albums,
        artists: _artists,
        shows: _shows,
        listens: _listens,
        playlists: _playlists,
      ),
    );
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (context) => const ImportedScreen()),
    );
  }

  String _describe(Listens listens) {
    final List<String> months = listens.months.keys.toList()..sort();
    final String first = months.first.substring(0, 4);
    final String last = months.last.substring(0, 4);
    final int hours = listens.seconds ~/ 3600;
    return [
      if (first == last) first else '$first – $last',
      if (hours > 0)
        formatCount(hours, 'hour', 'hours')
      else
        formatCount(listens.plays, 'play', 'plays'),
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final ForeignLibrary library = widget.library;
    final Listens? listens = library.listens;
    final bool hasListens = listens != null && !listens.isEmpty;
    return AlchemyPage(
      title: library.service == Service.other
          ? 'In this file'.i18n
          : library.service.label,
      children: [
        Group(
          note: hasListens
              ? 'With the history, the mixes know what you like from the first day.'
                    .i18n
              : null,
          children: [
            for (final (
                  int count,
                  IconData icon,
                  String title,
                  bool value,
                  ValueChanged<bool> onChanged,
                )
                in [
                  (
                    library.lovedCount,
                    LineIcons.heart,
                    'Favorites',
                    _tracks,
                    (v) => _tracks = v,
                  ),
                  (
                    library.albums.length,
                    LineIcons.album,
                    'Albums',
                    _albums,
                    (v) => _albums = v,
                  ),
                  (
                    library.artists.length,
                    LineIcons.human_circle,
                    'Artists',
                    _artists,
                    (v) => _artists = v,
                  ),
                  (
                    library.shows.length,
                    LineIcons.podcast,
                    'Podcasts',
                    _shows,
                    (v) => _shows = v,
                  ),
                ])
              if (count > 0)
                SwitchRow(
                  icon: icon,
                  title: title.i18n,
                  subtitle: '$count',
                  value: value,
                  onChanged: (v) => setState(() => onChanged(v)),
                ),
            if (hasListens)
              SwitchRow(
                icon: LineIcons.arrow_time,
                title: 'Listening history'.i18n,
                subtitle: _describe(listens),
                value: _listens,
                onChanged: (v) => setState(() => _listens = v),
              ),
          ],
        ),
        if (library.playlists.isNotEmpty)
          Group(
            children: [
              SwitchRow(
                icon: LineIcons.download,
                title: 'Download the playlists'.i18n,
                subtitle: 'Every track is looked for right away'.i18n,
                value: importer.download,
                onChanged: (v) => setState(() => importer.download = v),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 22, pageMargin, 0),
          child: SizedBox(
            height: 52,
            child: PillButton(
              'Add to my library'.i18n,
              onPressed: _isBusy ? null : _import,
            ),
          ),
        ),
        if (library.playlists.isNotEmpty) ...[
          Group(
            title: formatCount(
              library.playlists.length,
              'playlist',
              'playlists',
            ),
            children: [
              for (final (int i, ForeignPlaylist list)
                  in library.playlists.indexed)
                GroupRow(
                  title: list.title,
                  subtitle: formatCount(list.tracks.length, 'track', 'tracks'),
                  trailing: Icon(
                    _playlists.contains(i)
                        ? LineIcons.check_circle_fill
                        : LineIcons.plus,
                    size: 22,
                    color: _playlists.contains(i)
                        ? Theme.of(context).primaryColor
                        : AlchemyPalette.of(context).secondaryText,
                  ),
                  onTap: () => setState(
                    () => _playlists.contains(i)
                        ? _playlists.remove(i)
                        : _playlists.add(i),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// It is there already. What happens next, and nothing to wait for.
class ImportedScreen extends StatelessWidget {
  const ImportedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ForeignLibrary? library = importer.library;
    return AlchemyPage(
      title: 'It is all here'.i18n,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 10),
          child: Text(
            'Each track is found on YouTube Music when it shows up or plays, so your library is ready now. The covers come at the same time.'
                .i18n,
            style: TextStyle(
              fontSize: 15.5,
              height: 1.45,
              color: AlchemyPalette.of(context).secondaryText,
            ),
          ),
        ),
        if (importer.playlists case [final playlist])
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
            child: SizedBox(
              height: 52,
              child: PillButton(
                'Open the playlist'.i18n,
                onPressed: () => openItem(context, playlist),
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
            child: SizedBox(
              height: 52,
              child: PillButton(
                'See my library'.i18n,
                onPressed: () {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                  selectedTab.value = 2;
                },
              ),
            ),
          ),
        const SizedBox(height: 14),
        const _FindingCard(),
        if (library?.playlists.any((p) => p.isCut) ?? false)
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 10, pageMargin, 0),
            child: Text(
              'Only the first tracks of this playlist can be read from its link. The file of your personal data has them all.'
                  .i18n,
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: AlchemyPalette.of(context).secondaryText,
              ),
            ),
          ),
      ],
    );
  }
}

/// How many tracks still have to be found, and those that could not be. Nothing
/// when there is nothing to say.
class _FindingCard extends StatelessWidget {
  const _FindingCard();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([importer, waiting, userLibrary]),
    builder: (context, _) {
      final int left = userLibrary.waitingCount;
      final int missing = userLibrary.missingIds.length;
      final int? done = importer.done;
      if (left == 0 && missing == 0 && done == null) {
        return const SizedBox.shrink();
      }
      return Group(
        children: [
          if (done != null) ...[
            GroupRow(
              icon: LineIcons.search,
              title: '%a of %b tracks looked for'.i18n
                  .replaceFirst('%a', '$done')
                  .replaceFirst('%b', '${importer.total}'),
              subtitle:
                  'You can use the app meanwhile. What is left when you close it is found later.'
                      .i18n,
              trailing: IconButton(
                icon: Icon(
                  LineIcons.cross,
                  size: 16,
                  semanticLabel: 'Stop'.i18n,
                ),
                onPressed: importer.stop,
              ),
            ),
            LinearProgressIndicator(
              value: importer.total == 0 ? null : done / importer.total,
              minHeight: 3,
            ),
          ] else if (left > 0)
            GroupRow(
              icon: LineIcons.search,
              title: 'Find everything now'.i18n,
              subtitle:
                  '%s left to find. Not needed, unless you want your library ready for offline use.'
                      .i18n
                      .replaceFirst('%s', formatCount(left, 'track', 'tracks')),
              onTap: importer.findAll,
            ),
          if (missing > 0)
            GroupRow(
              icon: LineIcons.warning,
              title: 'Tracks not found'.i18n,
              value: '$missing',
              onTap: () => push(context, const MissingTracksScreen()),
            ),
        ],
      );
    },
  );
}

/// Adds a single playlist, from its link.
Future<void> importPlaylist(
  BuildContext context,
  Service service,
  ForeignPlaylist from,
) async {
  if (from.tracks.isEmpty) throw const FormatException('Empty playlist');
  importer.download = false;
  await importer.start(ForeignLibrary(service: service, playlists: [from]));
  if (context.mounted) await push(context, const ImportedScreen());
}

// ---- A copy of Alchemy ----

class CopyScreen extends StatefulWidget {
  final Backup copy;
  const CopyScreen(this.copy, {super.key});

  @override
  State<CopyScreen> createState() => _CopyScreenState();
}

class _CopyScreenState extends State<CopyScreen> {
  bool _history = true;
  bool _settings = true;
  bool _downloads = false;
  bool _isBusy = false;

  Future<void> _restore() async {
    setState(() => _isBusy = true);
    try {
      await widget.copy.restore(
        withHistory: _history,
        withSettings: _settings,
        withDownloads: _downloads,
      );
      waiting.addMissing(userLibrary.missingIds);
      updateTheme();
      if (mounted) I18n.of(context).locale = settings.locale;
      toast('Library restored'.i18n);
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      selectedTab.value = 2;
    } catch (e, st) {
      Logger.root.warning('Copy not restored', e, st);
      toast("This can't be done right now.".i18n);
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Backup copy = widget.copy;
    final DateTime? date = copy.date;
    return AlchemyPage(
      title: 'Your copy'.i18n,
      children: [
        Group(
          note:
              'It is added to what is already here. Nothing is removed, and nothing comes twice.'
                  .i18n,
          children: [
            GroupRow(
              icon: LineIcons.library,
              title: 'Library'.i18n,
              subtitle: [
                formatCount(copy.favorites, 'favorite', 'favorites'),
                formatCount(copy.playlists, 'playlist', 'playlists'),
                formatCount(copy.albums, 'album', 'albums'),
                formatCount(copy.artists, 'artist', 'artists'),
              ].join(', '),
              value: date == null
                  ? null
                  : MaterialLocalizations.of(context).formatShortDate(date),
            ),
            if (copy.played > 0)
              SwitchRow(
                icon: LineIcons.arrow_time,
                title: 'Listening history'.i18n,
                subtitle: formatCount(copy.played, 'track', 'tracks'),
                value: _history,
                onChanged: (v) => setState(() => _history = v),
              ),
            if (copy.hasSettings)
              SwitchRow(
                icon: LineIcons.settings,
                title: 'Settings'.i18n,
                subtitle: 'Without your keys and accounts'.i18n,
                value: _settings,
                onChanged: (v) => setState(() => _settings = v),
              ),
            if (copy.downloads > 0)
              SwitchRow(
                icon: LineIcons.download,
                title: 'Download again what was on the other phone'.i18n,
                value: _downloads,
                onChanged: (v) => setState(() => _downloads = v),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 22, pageMargin, 0),
          child: SizedBox(
            height: 52,
            child: PillButton(
              _isBusy ? 'Restoring…'.i18n : 'Add to my library'.i18n,
              onPressed: _isBusy ? null : _restore,
            ),
          ),
        ),
      ],
    );
  }
}

/// To change phone, to keep a copy, or to leave with everything.
class TransferScreen extends StatelessWidget {
  const TransferScreen({super.key});

  static Future<void> _try(Future<void> Function() task) async {
    try {
      await task();
    } catch (e, st) {
      Logger.root.warning('Copy not made', e, st);
      toast("This can't be done right now.".i18n);
    }
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: 'Copy and transfer'.i18n,
    children: [
      const AutoCopyGroup(),
      ListenableBuilder(
        listenable: librarySync,
        builder: (context, _) => Group(
          title: 'On several devices'.i18n,
          children: [
            GroupRow(
              icon: LineIcons.refresh,
              title: 'Sync through your server'.i18n,
              subtitle: syncState(context) ??
                  'Nextcloud, a NAS, or anything that speaks WebDAV'.i18n,
              onTap: () => push(context, const SyncScreen()),
            ),
          ],
        ),
      ),
      Group(
        title: 'To another phone'.i18n,
        note:
            'Your keys and your Last.fm account are left out: the file can go from hand to hand.'
                .i18n,
        children: [
          for (final (int i, String step) in const [
            'Make the copy, and send it to the other phone: Quick Share, a cable, your cloud…',
            'On the other phone, install Alchemy and choose "My music is somewhere else", then "Another phone with Alchemy".',
            'Open the file there. Downloads can start again on their own.',
          ].indexed)
            _StepRow(
              i + 1,
              step.i18n,
              color: _phone.color,
              onColor: _phone.onColor,
            ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 22, pageMargin, 6),
        child: SizedBox(
          height: 52,
          child: PillButton(
            'Make the copy'.i18n,
            icon: LineIcons.share,
            onPressed: () => _try(Backup.share),
          ),
        ),
      ),
      Group(
        title: 'For another app'.i18n,
        note:
            'A CSV file with your favorites and your playlists, that the sites which move music can read.'
                .i18n,
        children: [
          GroupRow(
            icon: LineIcons.note_list,
            title: 'Export the library'.i18n,
            subtitle: 'CSV',
            onTap: () => _try(Backup.shareCsv),
          ),
        ],
      ),
    ],
  );
}
