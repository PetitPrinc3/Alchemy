import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../fonts/line_icons.dart';
import '../../main.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../logo.dart';
import '../theme.dart';
import '../wave.dart';

class CreditsScreen extends StatefulWidget {
  const CreditsScreen({super.key});

  @override
  State<CreditsScreen> createState() => _CreditsScreenState();
}

class _CreditsScreenState extends State<CreditsScreen> {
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

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _version = 'v${info.version}');
    });
  }

  static void _openUrl(String url) => launchUrlString(url);

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'About Alchemy'.i18n,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: ColoredBox(
                color: AlchemyPalette.of(context).surface,
                child: SizedBox(
                  height: 190,
                  child: LiquidWave(
                    isFromTop: true,
                    level: () => 0.82,
                    color: Theme.of(context).primaryColor,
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
                          _version,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 22),
                      ],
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
                    'Original ReFreezer developer, tester and maintainer, ...'
                        .i18n,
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
                onTap: () =>
                    _openUrl('https://github.com/PetitPrinc3/Alchemy'),
              ),
              GroupRow(
                icon: LineIcons.bubble_comment,
                title: 'Crowdin',
                subtitle: 'Help translating this app on Crowdin!'.i18n,
                onTap: () =>
                    _openUrl('https://crowdin.com/project/refreezer'),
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
