import 'package:flutter/material.dart';

import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import 'components.dart';

class ErrorScreen extends StatelessWidget {
  final String? message;
  final VoidCallback? onRetry;
  const ErrorScreen({this.message, this.onRetry, super.key});

  @override
  Widget build(BuildContext context) => message == null
      ? StatusView.unavailable(onRetry: onRetry)
      : StatusView(
          icon: LineIcons.warning,
          title: message!,
          action: onRetry == null ? null : 'Try again'.i18n,
          onAction: onRetry,
        );
}
