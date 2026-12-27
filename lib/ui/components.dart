import 'package:flutter/material.dart';
import 'package:i18n_extension/i18n_extension.dart';

import '../api/definitions.dart';
import '../fonts/line_icons.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/network.dart';
import 'cached_image.dart';
import 'elements.dart';
import 'theme.dart';

/// Building blocks shared by every screen. A screen describes what it shows, not
/// what a card or a row looks like: that is decided here, once.

/// Space on the sides of every page
const double pageMargin = 20;

Future<void> push(BuildContext context, Widget page) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (context) => page));

/// Page with a title bar and content that scrolls above the mini bar.
class AlchemyPage extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  const AlchemyPage({
    required this.title,
    required this.children,
    this.actions = const [],
    this.onRefresh,
    this.controller,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final Widget list = ListView(
      controller: controller,
      children: [...children, const MiniBarSpace()],
    );
    return Scaffold(
      appBar: FreezerAppBar(title, actions: actions),
      body: onRefresh == null ? list : Refreshable(onRefresh!, child: list),
    );
  }
}

class Refreshable extends StatelessWidget {
  final Future<void> Function() onRefresh;

  /// Height of what covers the top of the list: the sign shows up under it
  final double top;
  final Widget child;
  const Refreshable(this.onRefresh,
      {this.top = 0, required this.child, super.key});

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        color: Theme.of(context).colorScheme.onPrimary,
        backgroundColor: Theme.of(context).primaryColor,
        edgeOffset: top,
        onRefresh: onRefresh,
        child: child,
      );
}

/// Title of a tab, large, at the top of its content.
class TabTitle extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  const TabTitle(this.title, {this.actions = const [], super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 16, 10, 14),
        child: Row(
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(title, style: displayStyle(25)),
                ),
              ),
            ),
            ...actions,
          ],
        ),
      );
}

/// Rows that belong together, on one card.
class Group extends StatelessWidget {
  final String? title;

  /// Explains the group, under it
  final String? note;
  final List<Widget> children;
  const Group({this.title, this.note, required this.children, super.key});

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          SectionTitle(title!)
        else
          const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: pageMargin),
          child: Material(
            color: palette.surface,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (int i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 58,
                      color: palette.line,
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin + 16, 8, 32, 0),
            child: Text(
              note!,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: palette.secondaryText,
              ),
            ),
          ),
      ],
    );
  }
}

/// Row of a [Group]: something to open or to do.
class GroupRow extends StatelessWidget {
  final IconData? icon;
  final Widget? leading;
  final Color? iconColor;
  final String title;
  final String? subtitle;

  /// Current value, at the end
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool isDestructive;
  final bool isEnabled;

  const GroupRow({
    required this.title,
    this.icon,
    this.leading,
    this.iconColor,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.isDestructive = false,
    this.isEnabled = true,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final Color text =
        isDestructive ? Theme.of(context).colorScheme.error : palette.text;
    return Opacity(
      opacity: isEnabled ? 1 : 0.45,
      child: InkWell(
        onTap: isEnabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
            child: Row(
              children: [
                if (leading != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: leading,
                  )
                else if (icon != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 20),
                    child: Icon(
                      icon,
                      size: 22,
                      color: isDestructive
                          ? text
                          : iconColor ?? palette.secondaryText,
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: text,
                        ),
                      ),
                      if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.3,
                              color: palette.secondaryText,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (value != null)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 150),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text(
                        value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: palette.secondaryText,
                        ),
                      ),
                    ),
                  ),
                if (trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: trailing,
                  )
                else if (onTap != null && !isDestructive)
                  Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: Icon(
                      LineIcons.chevron_end,
                      size: 14,
                      color: palette.secondaryText,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Row of a [Group] that turns something on or off, from anywhere on the row.
class SwitchRow extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool isEnabled;

  const SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.icon,
    this.subtitle,
    this.isEnabled = true,
    super.key,
  });

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: GroupRow(
          icon: icon,
          title: title,
          subtitle: subtitle,
          isEnabled: isEnabled,
          onTap: () => onChanged(!value),
          trailing: LiquidSwitch(value: value),
        ),
      );
}

/// On or off. The whole row is what one taps.
class LiquidSwitch extends StatelessWidget {
  final bool value;
  const LiquidSwitch({required this.value, super.key});

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    const Duration duration = Duration(milliseconds: 200);
    return Semantics(
      toggled: value,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOut,
        width: 46,
        height: 28,
        padding: const EdgeInsets.all(4),
        alignment: value
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: value ? Theme.of(context).primaryColor : palette.track,
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedContainer(
          duration: duration,
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: value
                ? Theme.of(context).colorScheme.onPrimary
                : AlchemyPalette.alchemy.text,
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet of the app.
Future<T?> showAlchemySheet<T>(
  BuildContext context, {
  String? title,
  Widget? header,
  required List<Widget> Function(BuildContext context) children,
}) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AlchemyPalette.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (context) => Container(
        // Stays above the keyboard
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82 +
              MediaQuery.viewInsetsOf(context).bottom * 0.18,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                decoration: BoxDecoration(
                  color: AlchemyPalette.of(context)
                      .secondaryText
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                child: Text(title, style: displayStyle(17)),
              ),
            if (header != null) header,
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.only(
                  top: 4,
                  bottom: 12 + MediaQuery.viewPaddingOf(context).bottom,
                ),
                children: children(context),
              ),
            ),
          ],
        ),
      ),
    );

/// Asks to choose one value. Null when closed without choosing.
Future<T?> chooseOne<T>(
  BuildContext context, {
  required String title,
  required List<Choice<T>> choices,
  required T? selected,
}) =>
    showAlchemySheet<T>(
      context,
      title: title,
      children: (context) => [
        for (final Choice<T> choice in choices)
          GroupRow(
            leading: choice.leading,
            icon: choice.icon,
            title: choice.title,
            subtitle: choice.subtitle,
            isEnabled: choice.isEnabled,
            onTap: () => Navigator.of(context).pop(choice.value),
            trailing: Icon(
              choice.value == selected
                  ? LineIcons.check_circle_fill
                  : LineIcons.check,
              size: 22,
              color: choice.value == selected
                  ? Theme.of(context).primaryColor
                  : Colors.transparent,
            ),
          ),
      ],
    );

class Choice<T> {
  final T value;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? leading;
  final bool isEnabled;
  const Choice(
    this.value,
    this.title, {
    this.subtitle,
    this.icon,
    this.leading,
    this.isEnabled = true,
  });
}

/// Asks before something that cannot be undone.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool isDestructive = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title, style: displayStyle(17)),
        content: Text(message, style: const TextStyle(height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel'.i18n),
          ),
          TextButton(
            style: isDestructive
                ? TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error)
                : null,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              action,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    ) ??
    false;

/// Nothing to show: says why, and what can be done.
class StatusView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? action;
  final VoidCallback? onAction;

  const StatusView({
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.onAction,
    super.key,
  });

  /// The page was never opened before, and there is no network.
  factory StatusView.unavailable({VoidCallback? onRetry}) => StatusView(
        icon: network.isOffline ? LineIcons.offline : LineIcons.warning,
        title: network.isOffline
            ? 'Not available offline'.i18n
            : 'This page did not load'.i18n,
        message: network.isOffline
            ? 'Pages you have already opened, and what you downloaded, stay available here.'
                .i18n
            : 'Please check your connection and try again later...'.i18n,
        action: onRetry == null ? null : 'Try again'.i18n,
        onAction: onRetry,
      );

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 44),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: palette.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: palette.secondaryText),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: displayStyle(16),
            ),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.4,
                    color: palette.secondaryText,
                  ),
                ),
              ),
            if (action != null)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: PillButton(action!, onPressed: onAction),
              ),
          ],
        ),
      ),
    );
  }
}

/// Main action of a page.
class PillButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  /// Less visible, for the second choice
  final bool isQuiet;

  const PillButton(
    this.label, {
    this.icon,
    this.onPressed,
    this.isQuiet = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final ButtonStyle style = FilledButton.styleFrom(
      backgroundColor: isQuiet ? palette.raised : Theme.of(context).primaryColor,
      foregroundColor:
          isQuiet ? palette.text : Theme.of(context).colorScheme.onPrimary,
      disabledBackgroundColor: palette.raised.withValues(alpha: 0.5),
      disabledForegroundColor: palette.secondaryText,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 22),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      elevation: 0,
      textStyle: Theme.of(context)
          .textTheme
          .labelLarge
          ?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w700),
    );
    final Widget text =
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
    return icon == null
        ? FilledButton(style: style, onPressed: onPressed, child: text)
        : FilledButton.icon(
            style: style,
            onPressed: onPressed,
            icon: Icon(icon, size: 19),
            label: text,
          );
  }
}

/// Text made smaller rather than cut in the middle of a word. A title by
/// default: the display face is wide.
class FittedText extends StatelessWidget {
  final String text;
  final double size;
  final int maxLines;
  final TextStyle Function(double size) style;
  const FittedText(
    this.text, {
    this.size = 20,
    this.maxLines = 2,
    this.style = displayStyle,
    super.key,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final TextScaler scaler = MediaQuery.textScalerOf(context);
          final TextStyle inherited = DefaultTextStyle.of(context).style;
          double fitted = size;
          while (fitted > size * 0.65 &&
              !_fits(inherited.merge(style(fitted)), constraints.maxWidth,
                  scaler)) {
            fitted -= size < 16 ? 0.5 : 1;
          }
          return Text(
            text,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: style(fitted),
          );
        },
      );

  bool _fits(TextStyle style, double width, TextScaler scaler) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: maxLines,
    )..layout();
    // Narrower than its longest word, the text would cut it
    bool fits = painter.minIntrinsicWidth <= width;
    if (fits) {
      painter.layout(maxWidth: width);
      fits = !painter.didExceedMaxLines;
    }
    painter.dispose();
    return fits;
  }
}

/// "4,8 Go", in the units of the language of the app
String formatSize(int bytes) {
  const List<String> letters = ['', 'K', 'M', 'G', 'T'];
  double value = bytes.toDouble();
  int unit = 0;
  while (value >= 1000 && unit < letters.length - 1) {
    value /= 1024;
    unit++;
  }
  final bool isFrench = I18n.locale.languageCode == 'fr';
  final String number = value.toStringAsFixed(unit > 1 && value < 100 ? 1 : 0);
  return '${isFrench ? number.replaceAll('.', ',') : number} '
      '${letters[unit]}${isFrench ? 'o' : 'B'}';
}

/// "1.5", or "1,5": one digit after the point at most
String formatNumber(double value) {
  final String number = value.toStringAsFixed(1).replaceFirst('.0', '');
  // The other languages with a comma are not told apart for the sizes either
  return I18n.locale.languageCode == 'fr'
      ? number.replaceAll('.', ',')
      : number;
}

/// Round button with one sign, beside a field or on a card.
class CircleButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;
  final Color? color;
  final Color? iconColor;
  const CircleButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.size = 56,
    this.color,
    this.iconColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: color ?? AlchemyPalette.of(context).surface,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox.square(
            dimension: size,
            child: Icon(
              icon,
              size: 24,
              color: iconColor ?? AlchemyPalette.of(context).text,
              semanticLabel: label,
            ),
          ),
        ),
      );
}

/// Cover made of a color and a sign: downloads, top tracks...
class SignCover extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color iconColor;
  final double size;
  const SignCover({
    required this.icon,
    required this.color,
    required this.iconColor,
    this.size = 56,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(Cover.radiusFor(size)),
        ),
        child: Icon(icon, size: size * 0.46, color: iconColor),
      );
}

/// Large card of a color with a sign in its corner: what is loved, what is on
/// the device.
class HeroCard extends StatelessWidget {
  final Color color;
  final Color onColor;
  final Color signColor;
  final IconData sign;
  final String title;
  final String subtitle;
  final double signSize;
  final double signEnd;
  final double height;
  final VoidCallback? onTap;
  final VoidCallback? onShuffle;
  const HeroCard({
    required this.color,
    required this.onColor,
    required this.signColor,
    required this.sign,
    required this.title,
    required this.subtitle,
    this.signSize = 190,
    this.signEnd = 6,
    this.height = 132,
    this.onTap,
    this.onShuffle,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Stack(
              children: [
                PositionedDirectional(
                  end: signEnd,
                  top: -34,
                  child: Icon(sign, size: signSize, color: signColor),
                ),
                PositionedDirectional(
                  start: 20,
                  end: 90,
                  bottom: 18,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: displayStyle(19, color: onColor),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: onColor,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onShuffle != null)
                  PositionedDirectional(
                    end: 18,
                    bottom: 18,
                    child: CircleButton(
                      icon: LineIcons.shuffle,
                      label: 'Shuffle'.i18n,
                      color: onColor,
                      iconColor: color,
                      onPressed: onShuffle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// Placeholder rows, in the shape of what is coming.
class LoadingRows extends StatefulWidget {
  final int count;
  final bool isRound;
  const LoadingRows({this.count = 8, this.isRound = false, super.key});

  @override
  State<LoadingRows> createState() => _LoadingRowsState();
}

class _LoadingRowsState extends State<LoadingRows>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    lowerBound: 0.45,
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _bar(double width, double height, Color color) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(height / 2),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final Color color = AlchemyPalette.of(context).surface;
    return Semantics(
      label: 'Loading...'.i18n,
      child: FadeTransition(
        opacity: _controller,
        child: Column(
          children: [
            for (int i = 0; i < widget.count; i++)
              Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: pageMargin, vertical: 9),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: color,
                        shape: widget.isRound
                            ? BoxShape.circle
                            : BoxShape.rectangle,
                        borderRadius:
                            widget.isRound ? null : BorderRadius.circular(13),
                      ),
                    ),
                    const SizedBox(width: 13),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _bar(120.0 + (i * 47) % 90, 13, color),
                        const SizedBox(height: 9),
                        _bar(70.0 + (i * 31) % 60, 11, color),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Image of an album, an artist... always with the same corners.
class Cover extends StatelessWidget {
  final ImageDetails? image;
  final double size;
  final bool isRound;

  /// Drawn over it: playing wave, play button...
  final Widget? overlay;

  const Cover(
    this.image, {
    required this.size,
    this.isRound = false,
    this.overlay,
    super.key,
  });

  /// Proportional, so that a small cover does not look like a circle
  static double radiusFor(double size) => (size * 0.28).clamp(9, 28);

  /// One picture, in a square of this size
  static Widget _picture(
      BuildContext context, ImageDetails? image, double size) {
    final double pixels = size * MediaQuery.devicePixelRatioOf(context);
    return CachedImage(
      url: (pixels > 160 ? image?.full : image?.thumb) ?? '',
      width: size,
      height: size,
    );
  }

  /// What is drawn for [image], without its shape.
  static Widget pictureOf(
      BuildContext context, ImageDetails? image, double size) {
    final List<ImageDetails>? parts = image?.parts;
    if (parts == null) return _picture(context, image, size);
    Widget row(ImageDetails a, ImageDetails b) => Row(
          children: [
            for (final ImageDetails part in [a, b])
              Expanded(child: _picture(context, part, size / 2)),
          ],
        );
    return SizedBox.square(
      dimension: size,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: row(parts[0], parts[1])),
          Expanded(child: row(parts[2], parts[3])),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        color: AlchemyPalette.of(context).surface,
        shape: isRound
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radiusFor(size)),
              ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          pictureOf(context, image, size),
          if (overlay != null)
            ColoredBox(
              color: Colors.black.withValues(alpha: 0.35),
              child: Center(child: overlay),
            ),
        ],
      ),
    );
  }
}

/// Text field for a search or a filter.
class SearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;

  /// Round button beside the field
  final Widget? action;

  const SearchField({
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.focusNode,
    this.onSubmitted,
    this.onClear,
    this.action,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: pageMargin),
        child: Row(
          children: [
            Expanded(child: _field()),
            if (action != null) ...[const SizedBox(width: 10), action!],
          ],
        ),
      );

  Widget _field() => ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              hintText: hint,
              contentPadding: const EdgeInsets.symmetric(vertical: 17),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 50, minHeight: 54),
              prefixIcon: const Icon(LineIcons.search, size: 22),
              suffixIcon: value.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear'.i18n,
                      icon: const Icon(LineIcons.cross, size: 16),
                      onPressed: () {
                        controller.clear();
                        onChanged('');
                        onClear?.call();
                      },
                    ),
            ),
          ),
        );
}

/// One of several choices, seen all at once.
class ChoicePill extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  /// On a sheet, which has the color of the pills
  final bool isOnSurface;
  const ChoicePill(
    this.label, {
    required this.isSelected,
    required this.onTap,
    this.isOnSurface = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return Semantics(
      selected: isSelected,
      button: true,
      child: Material(
        color: isSelected
            ? palette.text
            : isOnSurface
                ? palette.raised
                : palette.surface,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 17),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? palette.background : palette.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Filters, one tap each. Scrolls when there are many.
class ChipRow<T> extends StatelessWidget {
  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T> onSelected;
  const ChipRow({
    required this.labels,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: pageMargin),
          children: [
            for (final MapEntry(key: value, value: label) in labels.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoicePill(
                  label,
                  isSelected: value == selected,
                  onTap: () => onSelected(value),
                ),
              ),
          ],
        ),
      );
}

/// Thin strip at the top of the app while it is offline: why, and what to do.
class OfflineStrip extends StatelessWidget {
  const OfflineStrip({super.key});

  static bool get isVisible => network.isOffline;

  (IconData, String, String?, VoidCallback?) _content() =>
      switch (network.reason) {
      OfflineReason.forced => (
          LineIcons.offline,
          'Offline mode'.i18n,
          'Turn off'.i18n,
          () => setOfflineMode(false),
        ),
      OfflineReason.unreachable => (
          LineIcons.offline,
          'The network does not answer'.i18n,
          'Try again'.i18n,
          network.check,
        ),
      _ => (LineIcons.offline, 'Offline'.i18n, null, null),
    };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: network,
        builder: (context, _) {
          final bool isShown = isVisible;
          final AlchemyPalette palette = AlchemyPalette.of(context);
          return AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !isShown
                ? const SizedBox(width: double.infinity)
                : Builder(builder: (context) {
                    final (icon, text, action, onAction) = _content();
                    return Material(
                      color: palette.surface,
                      child: SafeArea(
                        bottom: false,
                        child: SizedBox(
                          height: 44,
                          child: Row(
                            children: [
                              const SizedBox(width: pageMargin),
                              Icon(icon, size: 16, color: palette.secondaryText),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  text,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (action != null)
                                TextButton(
                                  onPressed: onAction,
                                  child: Text(
                                    action,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Theme.of(context).primaryColor,
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 8),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
          );
        },
      );
}
