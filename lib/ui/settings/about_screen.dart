import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../api/catalog.dart';
import '../../api/music_pages.dart';
import '../../fonts/line_icons.dart';
import '../../main.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../../utils/project.dart';
import '../components.dart';
import '../logo.dart';
import '../menu.dart';
import '../theme.dart';
import '../wave.dart';

class CreditsScreen extends StatefulWidget {
  const CreditsScreen({super.key});

  @override
  State<CreditsScreen> createState() => _CreditsScreenState();
}

class _CreditsScreenState extends State<CreditsScreen> {
  /// Some pages are no longer read by InnerTubeX: time to run tool/update.
  static bool get _isOutdated {
    final MusicPages music = catalog.music;
    return music is SteadyMusic && music.broken.isNotEmpty;
  }

  static const List<(String, String, String)> _services = [
    (
      'NewPipe Extractor',
      'Finds the audio on YouTube',
      'https://github.com/TeamNewPipe/NewPipeExtractor',
    ),
    (
      'InnerTubeX',
      'Reads the catalog of YouTube Music',
      'https://github.com/MetrolistGroup/innertubex',
    ),
    ('LRCLIB', 'Lyrics', 'https://lrclib.net'),
  ];
  static const List<(String, String)> _translators = [
    ('Andrea', 'Resident Polyglot, Italian and just about everything else <3'),
    ('ovosimpatico', 'Portuguese & Spanish'),
    ('PanChi', 'German'),
  ];
  static const List<(String, String)> _freezerTeam = [
    ('exttex', 'Developer'),
    ('Bas Curtiz', 'Icon, logo, banner, design suggestions, tester'),
    ('Tobs', 'Alpha testers'),
    ('Deemix', 'Better app <3'),
    ('Xandar Null', 'Tester, translations help'),
    ('Francesco', 'Tester'),
    ('Annexhack', 'Android Auto help'),
  ];
  static const List<(String, String)> _freezerTranslators = [
    ('Xandar Null', 'Arabic'),
    ('Markus', 'German'),
    ('Andrea', 'Italian'),
    ('Diego Hiro', 'Portuguese'),
    ('Orfej', 'Russian'),
    ('Chino Pacia', 'Filipino'),
    ('ArcherDelta & PetFix', 'Spanish'),
    ('Shazzaam', 'Croatian'),
    ('VIRGIN_KLM', 'Greek'),
    ('koreezzz', 'Korean'),
    ('Fwwwwwwwwwweze', 'French'),
    ('kobyrevah', 'Hebrew'),
    ('HoScHaKaL', 'Turkish'),
    ('MicroMihai', 'Romanian'),
    ('LenteraMalam', 'Indonesian'),
    ('RTWO2', 'Persian'),
  ];

  String _version = '';
  String _package = '';

  /// The seven metals of the alchemists, from the least noble one to gold.
  static const List<(String, Color)> _metals = [
    ('Lead', Color(0xFF6B7280)),
    ('Tin', Color(0xFF8794A3)),
    ('Iron', Color(0xFFB4553D)),
    ('Copper', Color(0xFFD9824B)),
    ('Mercury', Color(0xFF7FA9B8)),
    ('Silver', Color(0xFF97A3BA)),
    ('Gold', Color(0xFFF2B632)),
  ];

  /// How far the flask went. Nobody is told about it.
  int _step = -1;
  Color? _before;

  /// One tap on the flask, one metal. The last one becomes the color of the
  /// app, and one more tap gives back the one there was.
  void _transmute() {
    HapticFeedback.lightImpact();
    if (_step == _metals.length - 1) {
      setState(() => _step = -1);
      return _paint(_before ?? AlchemyColors.liquid);
    }
    setState(() => _step++);
    if (_step < _metals.length - 1) return;
    HapticFeedback.heavyImpact();
    _before = settings.primaryColor;
    _paint(_metals.last.$2);
    toast('Lead into gold. Nicolas Flamel would be jealous.'.i18n);
  }

  void _paint(Color color) {
    settings.primaryColor = color;
    updateTheme();
    settings.save();
  }

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (!mounted) return;
      setState(() {
        _version = 'v${info.version}';
        _package = info.packageName;
      });
    });
  }

  static void _openUrl(String url) => launchUrlString(url);

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: 'About Alchemy'.i18n,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
        child: GestureDetector(
          onTap: _transmute,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: ColoredBox(
              color: AlchemyPalette.of(context).surface,
              child: SizedBox(
                height: 214,
                child: LiquidWave(
                  isFromTop: true,
                  level: () => 0.82,
                  color: _step == -1
                      ? Theme.of(context).primaryColor
                      : _metals[_step].$2,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const LiveLogo(size: 86),
                      const SizedBox(height: 10),
                      Text(
                        'Alchemy',
                        style: displayStyle(22, color: Colors.white),
                      ),
                      Text(
                        _step == -1 ? _version : _metals[_step].$1.i18n,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        _package,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 40),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      Group(
        children: [
          GroupRow(
            leading: _picture('assets/PetitPrince.png'),
            title: 'PetitPrince',
            subtitle: 'Alchemy developer, tester, maintainer, ...'.i18n,
            onTap: () => _openUrl('https://github.com/PetitPrinc3'),
          ),
          GroupRow(
            leading: _picture('assets/DJDoubleD.jpg'),
            title: 'DJDoubleD',
            subtitle:
                'Original ReFreezer developer, tester and maintainer, ...'.i18n,
            onTap: () => _openUrl('https://github.com/DJDoubleD'),
          ),
        ],
      ),
      Group(
        children: [
          GroupRow(
            icon: LineIcons.embed,
            title: 'Repository'.i18n,
            subtitle: 'Source code, report issues there.'.i18n,
            onTap: () => _openUrl(projectPage),
          ),
          GroupRow(
            icon: LineIcons.bubble_comment,
            title: 'Crowdin',
            subtitle: 'Help translating this app on Crowdin!'.i18n,
            onTap: () => _openUrl('https://crowdin.com/project/refreezer'),
          ),
          GroupRow(
            icon: LineIcons.gift,
            title: 'Donate'.i18n,
            subtitle:
                'You should rather support your favorite artists, instead of this app!'
                    .i18n,
          ),
        ],
      ),
      Group(
        title: 'Made possible by'.i18n,
        children: [
          for (final (String name, String role, String url) in _services)
            GroupRow(
              title: name,
              subtitle: name == 'InnerTubeX' && _isOutdated
                  ? 'Needs an update: the backup reader took over'.i18n
                  : role.i18n,
              onTap: () => _openUrl(url),
            ),
        ],
      ),
      _people('Translations'.i18n, _translators),
      _people('The original freezer development team'.i18n, _freezerTeam),
      _people('Freezer translations'.i18n, _freezerTranslators),
      Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 24, pageMargin, 8),
        child: Text(
          'Huge thanks to all the contributors! <3'.i18n,
          textAlign: TextAlign.center,
        ),
      ),
    ],
  );

  Widget _picture(String asset) =>
      ClipOval(child: Image.asset(asset, width: 38, height: 38));

  Widget _people(String title, List<(String, String)> people) => Group(
    title: title,
    children: [
      for (final (String name, String role) in people)
        GroupRow(
          title: name,
          subtitle: role,
          // Hidden color, kept from Freezer
          trailing: const SizedBox.shrink(),
          onTap: name != 'Francesco'
              ? null
              : () {
                  settings.primaryColor = const Color(0xff333333);
                  updateTheme();
                  settings.save();
                },
        ),
    ],
  );
}
