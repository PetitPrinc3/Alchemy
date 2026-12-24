import 'package:flutter/material.dart';

import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'logo.dart';
import 'theme.dart';
import 'wave.dart';

/// First thing seen: what the app does, and that there is nothing to fill in.
class WelcomeScreen extends StatelessWidget {
  final VoidCallback onStart;

  /// Starts, then brings a library from another service, or another phone
  final VoidCallback onImport;
  const WelcomeScreen({
    required this.onStart,
    required this.onImport,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
        // Scrolls when there is no room, in landscape
        body: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 200),
                      child: LiquidWave(
                        isFromTop: true,
                        level: () => 0.82,
                        color: Theme.of(context).primaryColor,
                        child: const Center(child: LiveLogo(size: 156)),
                      ),
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Welcome to Alchemy'.i18n,
                            style: displayStyle(28),
                          ),
                          const SizedBox(height: 22),
                          _point(
                            context,
                            LineIcons.double_note,
                            'Music from YouTube, podcasts and the files of this phone.'
                                .i18n,
                          ),
                          _point(
                            context,
                            LineIcons.human_circle,
                            'No account. Your library stays on this phone.'
                                .i18n,
                          ),
                          _point(
                            context,
                            LineIcons.download,
                            'Downloads to listen without a network.'.i18n,
                          ),
                          const SizedBox(height: 18),
                          SizedBox(
                            height: 52,
                            child: PillButton(
                              'Get started'.i18n,
                              onPressed: onStart,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 52,
                            child: TextButton(
                              onPressed: onImport,
                              child: Text(
                                  'My music is somewhere else'.i18n),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  static Widget _point(BuildContext context, IconData icon, String text) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          children: [
            Icon(icon, size: 22, color: Theme.of(context).primaryColor),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  color: AlchemyPalette.of(context).secondaryText,
                ),
              ),
            ),
          ],
        ),
      );
}
