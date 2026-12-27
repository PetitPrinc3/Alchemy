import 'package:alchemy_music/alchemy_music.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../api/google_account.dart';
import '../api/version_finder.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'menu.dart';
import 'theme.dart';

/// Of a song that YouTube keeps for adults, when the user has not met one yet.
const String _limited = '2AuCcGv7ERM';

/// A track that YouTube only gives to adults, to know what it thinks of an
/// account.
String get ageLimitedVideo =>
    otherVersions.all
        .where((about) =>
            about.reason == 'age' || about.reason == 'unverified')
        .firstOrNull
        ?.original
        .id ??
    _limited;

/// The user signs in on the page of Google, once they know what for. False if
/// they changed their mind.
Future<bool> signInToGoogle(BuildContext context) async {
  final bool isSure = await confirm(
    context,
    title: 'Your Google account'.i18n,
    message: [
      'It is only used for tracks with an age limit. Everything else stays without an account.'
          .i18n,
      'You sign in on the page of Google: Alchemy does not see your password. The session stays on this phone, encrypted.'
          .i18n,
      'YouTube does not provide for this: it could suspend an account that is used this way. If that matters to you, choose a secondary account.'
          .i18n,
    ].join('\n\n'),
    action: 'Go on'.i18n,
    isDestructive: false,
  );
  if (!isSure || !context.mounted) return false;

  final ThemeData theme = Theme.of(context);
  final AlchemyPalette palette = AlchemyPalette.of(context);
  String? problem;
  try {
    problem = await AccountChannel.signIn(
      title: 'Your Google account'.i18n,
      close: 'Close'.i18n,
      wait: 'One moment...'.i18n,
      background: theme.scaffoldBackgroundColor.toARGB32(),
      text: theme.colorScheme.onSurface.toARGB32(),
      secondary: palette.secondaryText.toARGB32(),
      accent: theme.primaryColor.toARGB32(),
      isDark: settings.isDark,
    );
  } catch (e) {
    Logger.root.warning('No sign-in: $e');
    problem = 'noPage';
  }
  if (problem == 'noPage') {
    toast('This phone cannot show the page of Google'.i18n);
  } else if (problem == 'notKept') {
    toast('The session could not be saved on this phone'.i18n);
  }
  if (problem != null) return false;
  await googleAccount.refresh();
  return googleAccount.isSignedIn;
}

/// Asks YouTube whether it knows the age of the account, and tells the user.
Future<void> checkGoogleAge() async {
  final bool? isAdult = await googleAccount.check(ageLimitedVideo);
  toast(switch (isAdult) {
    true => 'All set: YouTube knows the age of this account'.i18n,
    false when googleAccount.problem == 'signedOut' =>
      'YouTube did not keep this session. Sign in again.'.i18n,
    false => 'YouTube does not know the age of your Google account'.i18n,
    null => 'YouTube did not answer. A track will tell.'.i18n,
  });
}
