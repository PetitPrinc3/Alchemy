import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../../utils/service_keys.dart';
import '../components.dart';
import '../theme.dart';

/// Keys of ACRCloud, which recognizes the music around: they are personal, and
/// free during a trial.
class AcrCloudKeysScreen extends StatelessWidget {
  const AcrCloudKeysScreen({super.key});

  @override
  Widget build(BuildContext context) => _KeysScreen(
        title: 'Song recognition'.i18n,
        about:
            'ACRCloud finds the name of the music around you. It asks for a key, free for the first 14 days: create a project "Audio & Video Recognition" on its site, for recorded audio, then copy its host, key and secret here.'
                .i18n,
        site: 'https://console.acrcloud.com/',
        fields: const [
          (ServiceKey.acrcloudHost, 'Host'),
          (ServiceKey.acrcloudSongApiKey, 'Key for songs'),
          (ServiceKey.acrcloudSongApiSecret, 'Secret for songs'),
          (ServiceKey.acrcloudHumsApiKey, 'Key for humming (optional)'),
          (ServiceKey.acrcloudHumsApiSecret, 'Secret for humming (optional)'),
        ],
      );
}

/// Keys of Last.fm, which remembers what is listened to.
class LastFmKeysScreen extends StatelessWidget {
  const LastFmKeysScreen({super.key});

  @override
  Widget build(BuildContext context) => _KeysScreen(
        title: 'Last.fm',
        about:
            'Last.fm keeps track of what you listen to. It asks for a key: create an API account on its site, it is free, then copy the key and the secret here.'
                .i18n,
        site: 'https://www.last.fm/api/account/create',
        fields: const [
          (ServiceKey.lastFmApiKey, 'API key'),
          (ServiceKey.lastFmApiSecret, 'Shared secret'),
        ],
      );
}

class _KeysScreen extends StatefulWidget {
  final String title;
  final String about;
  final String site;
  final List<(ServiceKey, String)> fields;
  const _KeysScreen({
    required this.title,
    required this.about,
    required this.site,
    required this.fields,
  });

  @override
  State<_KeysScreen> createState() => _KeysScreenState();
}

class _KeysScreenState extends State<_KeysScreen> {
  late final Map<ServiceKey, TextEditingController> _values = {
    for (final (ServiceKey key, _) in widget.fields)
      key: TextEditingController(text: settings.keys[key.name]),
  };

  @override
  void dispose() {
    for (final TextEditingController value in _values.values) {
      value.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    settings.keys = {
      ...settings.keys,
      for (final MapEntry(:key, :value) in _values.entries)
        key.name: value.text.trim(),
    }..removeWhere((_, value) => value.isEmpty);
    await settings.save();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: widget.title,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
            child: Text(
              widget.about,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                color: AlchemyPalette.of(context).secondaryText,
              ),
            ),
          ),
          Group(
            children: [
              GroupRow(
                icon: LineIcons.open_new,
                title: 'Get a key'.i18n,
                subtitle: Uri.parse(widget.site).host,
                onTap: () => launchUrlString(widget.site),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 24, pageMargin, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (ServiceKey key, String label) in widget.fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: _values[key],
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: label.i18n,
                        helperText: key.isBuiltIn
                            ? 'Included in this version'.i18n
                            : null,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 50,
                  child: PillButton('Save'.i18n, onPressed: _save),
                ),
              ],
            ),
          ),
        ],
      );
}
