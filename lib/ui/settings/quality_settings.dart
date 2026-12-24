import 'package:flutter/material.dart';

import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';

String qualityName(AudioQuality quality) => switch (quality) {
      AudioQuality.HIGH => 'High'.i18n,
      AudioQuality.LOW => 'Data saver'.i18n,
    };

class QualitySettings extends StatefulWidget {
  const QualitySettings({super.key});

  @override
  State<QualitySettings> createState() => _QualitySettingsState();
}

class _QualitySettingsState extends State<QualitySettings> {
  Future<void> _choose({
    required String title,
    required AudioQuality current,
    required void Function(AudioQuality quality) onChosen,
    bool isStreaming = false,
  }) async {
    final AudioQuality? quality = await chooseOne<AudioQuality>(
      context,
      title: title,
      selected: current,
      choices: [
        Choice(AudioQuality.HIGH, 'High'.i18n,
            subtitle: 'The best there is, about 1.1 MB per minute'.i18n),
        Choice(AudioQuality.LOW, 'Data saver'.i18n,
            subtitle: 'About 0.5 MB per minute'.i18n),
      ],
    );
    if (quality == null) return;
    setState(() => onChosen(quality));
    if (isStreaming) await settings.updateAudioServiceQuality();
    await settings.save();
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Audio quality'.i18n,
        children: [
          Group(
            title: 'Streaming'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.wifi,
                title: 'On Wi-Fi'.i18n,
                value: qualityName(settings.wifiQuality),
                onTap: () => _choose(
                  title: 'On Wi-Fi'.i18n,
                  current: settings.wifiQuality,
                  onChosen: (q) => settings.wifiQuality = q,
                  isStreaming: true,
                ),
              ),
              GroupRow(
                icon: LineIcons.phone,
                title: 'On mobile data'.i18n,
                value: qualityName(settings.mobileQuality),
                onTap: () => _choose(
                  title: 'On mobile data'.i18n,
                  current: settings.mobileQuality,
                  onChosen: (q) => settings.mobileQuality = q,
                  isStreaming: true,
                ),
              ),
            ],
          ),
          Group(
            title: 'Downloads'.i18n,
            note:
                'Files saved to a folder are always in AAC, which every player can read.'
                    .i18n,
            children: [
              GroupRow(
                icon: LineIcons.offline,
                title: 'For offline listening'.i18n,
                value: qualityName(settings.offlineQuality),
                onTap: () => _choose(
                  title: 'For offline listening'.i18n,
                  current: settings.offlineQuality,
                  onChosen: (q) => settings.offlineQuality = q,
                ),
              ),
            ],
          ),
        ],
      );
}
