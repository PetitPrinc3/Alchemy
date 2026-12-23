import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:logging/logging.dart';

import '../api/deezer.dart';
import '../api/deezer_login.dart';
import '../fonts/line_icons.dart';
import '../settings.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/network.dart';
import 'components.dart';
import 'elements.dart';
import 'logo.dart';
import 'theme.dart';
import 'wave.dart';

/// Logs in from inside the app, used without an account until then.
Future<void> openLogin(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      builder: (context) => LoginWidget(
        canSkip: false,
        callback: () {
          Navigator.of(context).pop();
          inBackground('session', startSession);
        },
      ),
    ));

class LoginWidget extends StatefulWidget {
  final VoidCallback? callback;

  /// Whether the app can be used without an account from here: not when it
  /// already is
  final bool canSkip;
  const LoginWidget({required this.callback, this.canSkip = true, super.key});

  @override
  State<LoginWidget> createState() => _LoginWidgetState();
}

class _LoginWidgetState extends State<LoginWidget> {
  bool _isBusy = false;
  bool _isUnavailable = false;

  @override
  void initState() {
    super.initState();
    _checkAvailability();
  }

  Future<void> _checkAvailability() async {
    try {
      final bool? isAvailable = await DeezerAPI.checkAvailability();
      if (mounted && isAvailable == false) {
        setState(() => _isUnavailable = true);
      }
    } catch (e) {
      Logger.root.info('Availability not checked: $e');
    }
  }

  /// Tries the session [arl]. It is only kept if Deezer accepts it.
  Future<void> _signIn(String? arl) async {
    final String token = arl?.trim() ?? '';
    if (token.isEmpty || _isBusy) return;
    setState(() => _isBusy = true);
    String? error;
    try {
      deezerAPI.keyBag.arl = token;
      switch (await deezerAPI.signIn()) {
        case SignInResult.success:
          settings
            ..arl = token
            ..withoutAccount = false;
          await settings.save();
        case SignInResult.refused:
          error = 'Deezer refused this session. Please log in again.'.i18n;
        case SignInResult.failed:
          error = 'Please check your connection and try again later...'.i18n;
      }
    } catch (e) {
      Logger.root.warning('Login failed: $e');
      error = '$e';
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (error == null) {
      widget.callback?.call();
      return;
    }
    deezerAPI.keyBag.arl = null;
    await _showError(error);
  }

  Future<void> _showError(String error) => confirm(
    context,
    title: 'Error logging in!'.i18n,
    message: error,
    action: 'OK'.i18n,
  );

  Future<void> _withoutAccount() async {
    settings.withoutAccount = true;
    await settings.save();
    widget.callback?.call();
  }

  Future<void> _withEmail() async {
    final String? arl = await Navigator.of(
      context,
    ).push(MaterialPageRoute<String>(builder: (context) => const EmailLogin()));
    await _signIn(arl);
  }

  Future<void> _withBrowser() async {
    final String? arl = await Navigator.of(context).push(
      MaterialPageRoute<String>(builder: (context) => const LoginBrowser()),
    );
    await _signIn(arl);
  }

  Future<void> _withToken() async {
    final String? arl = await showAlchemySheet<String>(
      context,
      title: 'Use a session token'.i18n,
      children: (context) => const [_TokenSheet()],
    );
    await _signIn(arl);
  }

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    return Scaffold(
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
                        const SizedBox(height: 8),
                        Text(
                          'Log in with your Deezer account.'.i18n,
                          style: TextStyle(
                            fontSize: 16,
                            color: palette.secondaryText,
                          ),
                        ),
                        if (_isUnavailable)
                          Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(
                              'Deezer is not available in your country: the app may not work properly.'
                                  .i18n,
                              style: TextStyle(
                                height: 1.35,
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        const SizedBox(height: 26),
                        if (_isBusy)
                          SizedBox(
                            height: widget.canSkip ? 232 : 172,
                            child: const Center(
                                child: CircularProgressIndicator()),
                          )
                        else ...[
                          SizedBox(
                            height: 52,
                            child: PillButton(
                              'Continue with email'.i18n,
                              onPressed: _withEmail,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 52,
                            child: TextButton(
                              onPressed: _withBrowser,
                              child: Text('Continue in the browser'.i18n),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 52,
                            child: TextButton(
                              onPressed: _withToken,
                              child: Text('Use a session token'.i18n),
                            ),
                          ),
                          if (widget.canSkip) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 52,
                              child: TextButton(
                                onPressed: _withoutAccount,
                                child:
                                    Text('Only play the files of this phone'.i18n),
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 14),
                        Text(
                          "By using this app, you don't abide by Deezer's ToS."
                              .i18n,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.secondaryText,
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
  }
}

class _TokenSheet extends StatefulWidget {
  const _TokenSheet();

  @override
  State<_TokenSheet> createState() => _TokenSheetState();
}

class _TokenSheetState extends State<_TokenSheet> {
  final TextEditingController _token = TextEditingController();

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_token.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _token,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: 'Token (ARL)'.i18n),
          onSubmitted: (_) => _done(),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 48,
          child: PillButton('Log in'.i18n, onPressed: _done),
        ),
      ],
    ),
  );
}

/// Login page of Deezer. Closes with the session once logged in.
class LoginBrowser extends StatefulWidget {
  const LoginBrowser({super.key});

  @override
  State<LoginBrowser> createState() => _LoginBrowserState();
}

class _LoginBrowserState extends State<LoginBrowser> {
  bool _isDone = false;

  Future<void> _onPage(InAppWebViewController controller, WebUri? url) async {
    if (url == null || _isDone) return;
    // Out of the login pages: ask for the app link, which holds the session
    if (!url.path.contains('/login') && !url.path.contains('/register')) {
      await controller.evaluateJavascript(
        source: 'window.location.href = "/open_app"',
      );
    }
    if (!url.toString().startsWith('intent://deezer.page.link')) return;
    try {
      final Uri link = Uri.parse(url.queryParameters['link']!);
      final String? arl = link.queryParameters['arl'];
      if (arl == null) return;
      _isDone = true;
      // Otherwise the next login would be the same account
      await CookieManager.instance().deleteAllCookies();
      if (mounted) Navigator.of(context).pop(arl);
    } catch (e) {
      Logger.root.severe('Error loading ARL from browser login: $e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: FreezerAppBar('Log in'.i18n),
    body: InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri('https://deezer.com/login')),
      onLoadStart: _onPage,
    ),
  );
}

/// Closes with the session once logged in.
class EmailLogin extends StatefulWidget {
  const EmailLogin({super.key});

  @override
  State<EmailLogin> createState() => _EmailLoginState();
}

class _EmailLoginState extends State<EmailLogin> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _isBusy = false;
  bool _isHidden = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _logIn() async {
    if (_isBusy) return;
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Missing email or password!'.i18n);
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    String? arl;
    String? error;
    try {
      arl = (await DeezerLogin.signInWithEmail(
        _email.text.trim(),
        _password.text,
      ))?.arl;
    } on DeezerLoginException catch (e) {
      error = '$e';
    } on OfflineException {
      error = 'Please check your connection and try again later...'.i18n;
    } catch (e) {
      Logger.root.warning('Email login failed: $e');
      error = '$e';
    }
    if (!mounted) return;
    if (arl?.isNotEmpty ?? false) {
      Navigator.of(context).pop(arl);
      return;
    }
    setState(() {
      _isBusy = false;
      _error =
          error ??
          'Error logging in using email, please check your credentials.'.i18n;
    });
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
    title: 'Continue with email'.i18n,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 0),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _email,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.email],
                decoration: InputDecoration(labelText: 'Email'.i18n),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: _isHidden,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _logIn(),
                decoration: InputDecoration(
                  labelText: 'Password'.i18n,
                  errorText: _error,
                  errorMaxLines: 4,
                  suffixIcon: IconButton(
                    tooltip: 'Show the password'.i18n,
                    icon: Icon(
                      _isHidden
                          ? LineIcons.eye
                          : LineIcons.eye_hidden,
                      size: 21,
                    ),
                    onPressed: () => setState(() => _isHidden = !_isHidden),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 52,
                child: _isBusy
                    ? const Center(child: CircularProgressIndicator())
                    : PillButton('Log in'.i18n, onPressed: _logIn),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}
