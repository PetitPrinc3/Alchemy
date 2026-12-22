import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../../api/lastfm.dart';
import '../../service/audio_service.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';

/// Content of a sheet. Closes once logged in.
class LastFMLogin extends StatefulWidget {
  const LastFMLogin({super.key});

  @override
  State<LastFMLogin> createState() => _LastFMLoginState();
}

class _LastFMLoginState extends State<LastFMLogin> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _isBusy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _logIn() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final LastFm account = await LastFm.login(
        username: _name.text.trim(),
        password: _password.text,
      );
      settings.lastFMUsername = account.username;
      settings.lastFMPassword = account.passwordHash;
      await settings.save();
      await GetIt.I<AudioPlayerHandler>().authorizeLastFM();
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      Logger.root.severe('Error authorizing LastFM: $e');
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _error = 'Last.fm refused this name and password.'.i18n;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: 'Username'.i18n),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Password'.i18n,
                errorText: _error,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _logIn(),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 48,
              child: _isBusy
                  ? const Center(child: CircularProgressIndicator())
                  : PillButton('Log in'.i18n, onPressed: _logIn),
            ),
          ],
        ),
      );
}
