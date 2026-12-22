import 'package:alchemy/fonts/line_icons.dart';
import 'package:alchemy/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../translations.i18n.dart';
import 'liquid.dart';
import 'theme.dart';

class FreezerAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final List<Widget> actions;
  final Widget? bottom;
  //Should be specified if bottom is specified
  final double height;

  const FreezerAppBar(this.title,
      {super.key, this.actions = const [], this.bottom, this.height = 56.0});

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final Brightness icons =
        Theme.of(context).brightness == Brightness.light
            ? Brightness.dark
            : Brightness.light;
    return AppBar(
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: icons,
          systemNavigationBarColor: Theme.of(context).scaffoldBackgroundColor,
          systemNavigationBarIconBrightness: icons,
        ),
        elevation: 0.0,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        foregroundColor: AlchemyPalette.of(context).text,
        titleSpacing: 0,
        centerTitle: false,
        toolbarHeight: height,
        // A page at the root of a tab has no arrow: lined up with its content
        leadingWidth: 56,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                icon: Icon(
                  LineIcons.chevron_start,
                  size: 24,
                  semanticLabel:
                      MaterialLocalizations.of(context).backButtonTooltip,
                ),
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null,
        title: Padding(
          padding: EdgeInsetsDirectional.only(
              start: Navigator.of(context).canPop() ? 0 : 20),
          child: Text(title, style: displayStyle(18)),
        ),
        actions: actions,
        bottom: bottom as PreferredSizeWidget?,
    );
  }
}

/// Title of a section in a page.
class SectionTitle extends StatelessWidget {
  final String title;

  /// Shown at the end: a count, a chevron...
  final Widget? trailing;
  final VoidCallback? onTap;

  const SectionTitle(this.title, {this.trailing, this.onTap, super.key});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 30, 20, 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(17, weight: FontWeight.w500),
                ),
              ),
              if (trailing != null)
                trailing!
              else if (onTap != null)
                Text(
                  'See all'.i18nOr('Show more'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AlchemyPalette.of(context).secondaryText,
                  ),
                ),
            ],
          ),
        ),
      );
}

/// Room left at the end of a page for the mini bar.
class MiniBarSpace extends StatelessWidget {
  const MiniBarSpace({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: playerBarState,
        builder: (context, _) => SizedBox(
          // In portrait, the bottom bar says how much it covers
          height: 20 +
              MediaQuery.paddingOf(context).bottom +
              (playerBarState.state &&
                      MediaQuery.orientationOf(context) == Orientation.landscape
                  ? PlayerMetrics.miniHeight + 12
                  : 0),
        ),
      );
}
