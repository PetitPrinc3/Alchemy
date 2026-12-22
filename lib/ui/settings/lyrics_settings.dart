import 'package:flutter/material.dart';

import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../elements.dart';
import '../theme.dart';

class LyricsSettings extends StatefulWidget {
  const LyricsSettings({super.key});

  @override
  State<LyricsSettings> createState() => _LyricsSettingsState();
}

class _LyricsSettingsState extends State<LyricsSettings> {
  static final Map<String, (String, String, String)> _providers = {
    'DEEZER': ('Deezer', 'Requires Deezer Premium'.i18n, 'assets/deezer.png'),
    'LRCLIB': (
      'LRCLIB',
      'Open and free, often synchronized'.i18n,
      'assets/lrclib.png'
    ),
    'LYRICFIND': (
      'LyricFind',
      'Needs a private key, not available yet'.i18n,
      'assets/lyricfind.png'
    ),
  };

  void _move(int from, int to) {
    if (to > from) to -= 1;
    if (from == to) return;
    setState(() {
      final List<String> order = List.of(settings.lyricsProviders);
      order.insert(to, order.removeAt(from));
      settings.lyricsProviders = order;
    });
    settings.save();
  }

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return AlchemyPage(
      title: 'Lyrics'.i18n,
      children: [
        SectionTitle('Order of the sources'.i18n),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: pageMargin),
          child: Material(
            color: palette.surface,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorder: _move,
              children: [
                for (final (int i, String id)
                    in settings.lyricsProviders.indexed)
                  if (_providers[id] case (final name, final note, final image))
                    ReorderableDragStartListener(
                      key: ValueKey(id),
                      index: i,
                      child: GroupRow(
                        leading: Image.asset(image, width: 30, height: 30),
                        title: '${i + 1}. $name',
                        subtitle: note,
                        isEnabled: id != 'LYRICFIND',
                        trailing: Icon(
                          LineIcons.reorder,
                          size: 20,
                          color: palette.secondaryText,
                          semanticLabel: 'Drag to change the order'.i18n,
                        ),
                      ),
                    )
                  else
                    SizedBox.shrink(key: ValueKey(id)),
              ],
            ),
          ),
        ),
        Group(
          note:
              'Lyrics are saved with your downloads, and once read, to be there offline.'
                  .i18n,
          children: [
            SwitchRow(
              icon: LineIcons.search,
              title: 'Search LRCLIB further'.i18n,
              subtitle: 'Several requests per track, for better matches'.i18n,
              value: settings.advancedLRCLib,
              onChanged: (v) {
                setState(() => settings.advancedLRCLib = v);
                settings.save();
              },
            ),
          ],
        ),
      ],
    );
  }
}
