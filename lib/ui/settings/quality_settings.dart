import 'package:flutter/material.dart';

import '../../fonts/line_icons.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';

String qualityName(AudioQuality quality) => switch (quality) {
      AudioQuality.MP3_128 => 'MP3 128',
      AudioQuality.MP3_320 => 'MP3 320',
      AudioQuality.FLAC => 'FLAC',
      AudioQuality.ASK => 'Ask each time'.i18n,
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
    bool canAsk = false,
    bool isStreaming = false,
  }) async {
    final AudioQuality? quality = await chooseOne<AudioQuality>(
      context,
      title: title,
      selected: current,
      choices: [
        Choice(AudioQuality.MP3_128, 'MP3 128 kbps',
            subtitle: 'About 1 MB per minute'.i18n),
        Choice(AudioQuality.MP3_320, 'MP3 320 kbps',
            subtitle: 'About 2.4 MB per minute'.i18n),
        Choice(AudioQuality.FLAC, 'FLAC',
            subtitle: 'Lossless, about 7 MB per minute'.i18n),
        if (canAsk) Choice(AudioQuality.ASK, 'Ask each time'.i18n),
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
              GroupRow(
                icon: LineIcons.download,
                title: 'To a folder'.i18n,
                value: qualityName(settings.downloadQuality),
                onTap: () => _choose(
                  title: 'To a folder'.i18n,
                  current: settings.downloadQuality,
                  onChosen: (q) => settings.downloadQuality = q,
                  canAsk: true,
                ),
              ),
            ],
          ),
        ],
      );
}
