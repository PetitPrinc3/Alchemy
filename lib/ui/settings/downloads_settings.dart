import 'package:flutter/material.dart';

import '../../api/cache.dart';
import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../../utils/file_utils.dart';
import '../components.dart';
import '../menu.dart';
import '../theme.dart';
import 'directory_picker.dart';
import 'export_screen.dart';

class DownloadsSettings extends StatefulWidget {
  const DownloadsSettings({super.key});

  @override
  State<DownloadsSettings> createState() => _DownloadsSettingsState();
}

class _DownloadsSettingsState extends State<DownloadsSettings> {
  late double _threads = settings.downloadThreads.toDouble();

  Future<void> _change(VoidCallback change) async {
    setState(change);
    await settings.save();
  }

  Future<void> _saveThreads(double value) async {
    await _change(() => settings.downloadThreads = value.round());
    if (value <= 8 || cache.threadsWarning == true) return;
    cache.threadsWarning = true;
    await cache.save();
    toast(
        'Using too many concurrent downloads on older/weaker devices might cause crashes!'
            .i18n);
  }

  Future<void> _chooseFolder() async {
    if (!await FileUtils.checkStoragePermission()) {
      toast('Storage permission denied!'.i18n);
      return;
    }
    if (!mounted) return;
    final String? path = await Navigator.of(context).push(
      MaterialPageRoute<String>(
        builder: (context) => DirectoryPicker(settings.downloadPath ?? ''),
      ),
    );
    if (path != null) await _change(() => settings.downloadPath = path);
  }

  Future<void> _editName() async {
    final String? name = await showAlchemySheet<String>(
      context,
      title: 'Downloaded tracks filename'.i18n,
      children: (context) => [_FilenameEditor(settings.downloadFilename)],
    );
    if (name != null && name.trim().isNotEmpty) {
      await _change(() => settings.downloadFilename = name.trim());
    }
  }

  Future<void> _editSeparator() async {
    final String? separator = await chooseOne<String>(
      context,
      title: 'Artist separator'.i18n,
      selected: settings.artistSeparator,
      choices: [
        for (final String s in {
          ', ',
          '; ',
          ' / ',
          ' & ',
          settings.artistSeparator,
        })
          Choice(s, 'Gorillaz${s}De La Soul'),
      ],
    );
    if (separator != null) {
      await _change(() => settings.artistSeparator = separator);
    }
  }

  Future<void> _chooseCoverSize() async {
    final int? size = await chooseOne<int>(
      context,
      title: 'Track cover resolution'.i18n,
      selected: settings.albumArtResolution,
      choices: [
        for (final int i in [400, 800, 1000, 1200, 1400, 1600, 1800])
          Choice(i, '$i × $i',
              subtitle: i > 1200 ? 'Not always available'.i18n : null),
      ],
    );
    if (size != null) await _change(() => settings.albumArtResolution = size);
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Download settings'.i18n,
        children: [
          Group(
            title: 'Downloading'.i18n,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Simultaneous downloads'.i18n,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            '${_threads.round()}',
                            style: TextStyle(
                              fontSize: 15,
                              color: AlchemyPalette.of(context).secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Slider(
                      min: 1,
                      max: 16,
                      divisions: 15,
                      value: _threads.clamp(1, 16),
                      label: '${_threads.round()}',
                      onChanged: (v) => setState(() => _threads = v),
                      onChangeEnd: _saveThreads,
                    ),
                  ],
                ),
              ),
              SwitchRow(
                icon: LineIcons.microphone_show,
                title: 'Save lyrics'.i18n,
                value: settings.downloadLyrics,
                onChanged: (v) => _change(() => settings.downloadLyrics = v),
              ),
              SwitchRow(
                icon: LineIcons.refresh,
                title: 'Overwrite already downloaded files'.i18n,
                value: settings.overwriteDownload,
                onChanged: (v) => _change(() => settings.overwriteDownload = v),
              ),
            ],
          ),
          Group(
            title: 'Files in a folder'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.download,
                title: 'Download path'.i18n,
                subtitle: settings.downloadPath ?? 'Not set'.i18n,
                onTap: _chooseFolder,
              ),
              GroupRow(
                icon: LineIcons.pen,
                title: 'Name of the files'.i18n,
                subtitle: settings.downloadFilename,
                onTap: _editName,
              ),
              SwitchRow(
                icon: LineIcons.human_circle,
                title: 'Create folders for artist'.i18n,
                value: settings.artistFolder,
                onChanged: (v) => _change(() => settings.artistFolder = v),
              ),
              SwitchRow(
                icon: LineIcons.album,
                title: 'Create folders for albums'.i18n,
                value: settings.albumFolder,
                onChanged: (v) => _change(() => settings.albumFolder = v),
              ),
              SwitchRow(
                icon: LineIcons.camera,
                title: 'Save cover file for every track'.i18n,
                value: settings.trackCover,
                onChanged: (v) => _change(() => settings.trackCover = v),
              ),
              SwitchRow(
                icon: LineIcons.humans,
                title: "Save artist's picture file for every track".i18n,
                subtitle: 'Uses more data and space'.i18n,
                value: settings.downloadArtistImages,
                onChanged: (v) =>
                    _change(() => settings.downloadArtistImages = v),
              ),
            ],
          ),
          Group(
            title: 'Tags'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.bookmark,
                title: 'Tags written in the files'.i18n,
                value: '${settings.tags.length}',
                onTap: () async {
                  await push(context, const TagSelectionScreen());
                  if (mounted) setState(() {});
                },
              ),
              GroupRow(
                icon: LineIcons.focus,
                title: 'Track cover resolution'.i18n,
                value: '${settings.albumArtResolution}',
                onTap: _chooseCoverSize,
              ),
              GroupRow(
                icon: LineIcons.humans,
                title: 'Artist separator'.i18n,
                value: '“${settings.artistSeparator}”',
                onTap: _editSeparator,
              ),
            ],
          ),
          Group(
            children: [
              GroupRow(
                icon: LineIcons.share,
                title: 'Export downloads'.i18n,
                subtitle: 'Export downloads to local storage.'.i18n,
                onTap: () => push(context, const ExportScreen()),
              ),
            ],
          ),
        ],
      );
}

/// Content of a sheet. Closes with the new name.
class _FilenameEditor extends StatefulWidget {
  final String initial;
  const _FilenameEditor(this.initial);

  @override
  State<_FilenameEditor> createState() => _FilenameEditorState();
}

class _FilenameEditorState extends State<_FilenameEditor> {
  static const String _default = '%artist% - %title%';
  static const List<String> _variables = [
    '%title%',
    '%artist%',
    '%artists%',
    '%feats%',
    '%album%',
    '%trackNumber%',
    '%0trackNumber%',
    '%playlistTrackNumber%',
    '%0playlistTrackNumber%',
    '%year%',
    '%date%',
  ];

  late final TextEditingController _name =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _insert(String variable) {
    final TextEditingValue value = _name.value;
    final TextSelection at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _name.value = TextEditingValue(
      text: value.text.replaceRange(at.start, at.end, variable),
      selection: TextSelection.collapsed(offset: at.start + variable.length),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(controller: _name),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final String variable in _variables)
                  ActionChip(
                    label: Text(variable.replaceAll('%', '')),
                    onPressed: () => _insert(variable),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              "If you want to use custom directory naming - use '/' as directory separator."
                  .i18n,
              style: TextStyle(
                fontSize: 13,
                color: AlchemyPalette.of(context).secondaryText,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => _name.text = _default,
                    child: Text('Reset'.i18n),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PillButton(
                    'Save'.i18n,
                    onPressed: () => Navigator.of(context).pop(_name.text),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
}

class TagSelectionScreen extends StatefulWidget {
  const TagSelectionScreen({super.key});

  @override
  State<TagSelectionScreen> createState() => _TagSelectionScreenState();
}

class _TagSelectionScreenState extends State<TagSelectionScreen> {
  static const Map<String, String> _tags = {
    'title': 'Title',
    'album': 'Album',
    'artist': 'Artist',
    'track': 'Track number',
    'disc': 'Disc number',
    'albumArtist': 'Album artist',
    'date': 'Date/Year',
    'label': 'Label',
    'isrc': 'ISRC',
    'upc': 'UPC',
    'trackTotal': 'Track total',
    'bpm': 'BPM',
    'lyrics': 'Unsynchronized lyrics',
    'genre': 'Genre',
    'contributors': 'Contributors',
    'art': 'Album art',
  };

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Tags'.i18n,
        children: [
          Group(
            children: [
              for (final MapEntry(key: tag, value: name) in _tags.entries)
                SwitchRow(
                  title: name.i18n,
                  value: settings.tags.contains(tag),
                  onChanged: (isOn) {
                    setState(() => settings.tags = [
                          ...settings.tags.where((t) => t != tag),
                          if (isOn) tag,
                        ]);
                    settings.save();
                  },
                ),
            ],
          ),
        ],
      );
}
