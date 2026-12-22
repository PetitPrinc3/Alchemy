import 'package:flutter/material.dart';

import '../main.dart';
import '../translations.i18n.dart';
import 'liquid.dart';
import 'theme.dart';

/// Tabs of the app, on a panel with round shoulders. While something plays, the
/// panel grows to carry the mini bar, which the player draws above it.
class BottomBar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelect;
  final List<(IconData icon, IconData activeIcon, String label)> tabs;

  const BottomBar({
    required this.selected,
    required this.onSelect,
    required this.tabs,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return ListenableBuilder(
      listenable: playerBarState,
      builder: (context, child) => AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        height: BottomPanel.inset(MediaQuery.viewPaddingOf(context)) +
            BottomPanel.tabsHeight +
            BottomPanel.gap +
            (playerBarState.state ? BottomPanel.socket : 0),
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: BottomPanel.inset(MediaQuery.viewPaddingOf(context)),
        ),
        alignment: Alignment.bottomCenter,
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: const BorderRadius.vertical(top: BottomPanel.shoulder),
        ),
        child: child,
      ),
      child: SizedBox(
        height: BottomPanel.tabsHeight,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              for (int i = 0; i < tabs.length; i++)
                Expanded(
                  child: _Tab(
                    icon: i == selected ? tabs[i].$2 : tabs[i].$1,
                    label: tabs[i].$3.i18n,
                    isSelected: i == selected,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  const _Tab({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color color = isSelected
        ? Theme.of(context).primaryColor
        : AlchemyPalette.of(context).secondaryText;
    return Semantics(
      selected: isSelected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 24, color: color),
            const SizedBox(height: 4),
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
