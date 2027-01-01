import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../../api/library_sync.dart';
import '../../api/web_dav.dart';
import '../../fonts/line_icons.dart';
import '../../service/sync.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../copies.dart';
import '../menu.dart';
import '../theme.dart';

String _problemText(ServerProblem problem) => switch (problem) {
      ServerProblem.unreachable =>
        'The server does not answer. If it is only at home, it will work there.'
            .i18n,
      ServerProblem.certificate =>
        'The certificate of this server is not recognized by Android.'.i18n,
      ServerProblem.notSecure =>
        'Out of your home, the address has to start with https: your password would be readable on the way.'
            .i18n,
      ServerProblem.refused =>
        'The server refuses this name and password. With Nextcloud, use an app password.'
            .i18n,
      ServerProblem.notWebDav =>
        'There is no WebDAV at this address. Copy the one that your server gives for WebDAV.'
            .i18n,
      ServerProblem.full => 'There is no room left on the server.'.i18n,
      ServerProblem.other =>
        'The server had a problem. Alchemy will try again.'.i18n,
    };

/// One line about it, for the pages that lead here. Null if it is off.
String? syncState(BuildContext context) {
  final LibrarySync sync = librarySync;
  if (!sync.isOn) return null;
  if (sync.isBusy) return 'Syncing…'.i18n;
  if (sync.removals != null) return 'Waits for your answer'.i18n;
  if (sync.isTooOld) {
    return 'Another device has a later version of Alchemy: update this one.'
        .i18n;
  }
  if (sync.problem case final ServerProblem problem) {
    return _problemText(problem);
  }
  return switch (sync.last) {
    null => null,
    final DateTime last => 'Last sync: %s'
        .i18n
        .replaceFirst('%s', AutoCopyGroup.dateText(context, last)),
  };
}

/// The same library on several devices, through a server of the user.
class SyncScreen extends StatelessWidget {
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: librarySync,
        builder: (context, _) => AlchemyPage(
          title: 'On several devices'.i18n,
          children:
              librarySync.isOn ? _connected(context) : const [_ConnectForm()],
        ),
      );

  static String _removed(ManyRemovals removals) => (removals.isHere
          ? '%s items were removed on this phone'
          : '%s items were removed on another device')
      .i18n
      .replaceFirst('%s', '${removals.count}');

  Future<void> _settle(BuildContext context, ManyRemovals removals) async {
    final bool? isWanted = await chooseOne<bool>(
      context,
      title: _removed(removals),
      selected: null,
      choices: [
        Choice(false, 'Bring them back'.i18n,
            subtitle: 'On all your devices'.i18n),
        Choice(
            true,
            removals.isHere
                ? 'Remove them everywhere'.i18n
                : 'Remove them here too'.i18n),
      ],
    );
    if (isWanted != null) await librarySync.settle(isWanted: isWanted);
  }

  Future<void> _disconnect(BuildContext context) async {
    if (await confirm(
      context,
      title: 'Stop syncing?'.i18n,
      message:
          'What is on this phone stays, and what is on the server too. Your other devices go on.'
              .i18n,
      action: 'Stop'.i18n,
      isDestructive: false,
    )) {
      await librarySync.disconnect();
    }
  }

  List<Widget> _connected(BuildContext context) {
    final LibrarySync sync = librarySync;
    final ManyRemovals? removals = sync.removals;
    final bool isWrong = sync.problem != null || sync.isTooOld;
    return [
      if (removals != null)
        Group(
          children: [
            GroupRow(
              icon: LineIcons.warning,
              iconColor: Theme.of(context).colorScheme.error,
              title: _removed(removals),
              subtitle: 'Alchemy waits for your answer before it goes on.'.i18n,
              onTap: () => _settle(context, removals),
            ),
          ],
        ),
      Group(
        note:
            'The favorites, the playlists, the podcasts and where you left them, and what you listened to. The downloads, the files of the phone, the settings and the keys stay on each device.'
                .i18n,
        children: [
          GroupRow(
            icon: isWrong ? LineIcons.warning : LineIcons.refresh,
            iconColor: isWrong ? Theme.of(context).colorScheme.error : null,
            title: 'Sync now'.i18n,
            subtitle: syncState(context),
            isEnabled: !sync.isBusy && removals == null,
            onTap: () => sync.sync(isAsked: true),
          ),
          GroupRow(
            icon: LineIcons.link,
            title: sync.host,
            subtitle: sync.user,
          ),
          GroupRow(
            icon: LineIcons.logout,
            title: 'Stop syncing'.i18n,
            isDestructive: true,
            onTap: () => _disconnect(context),
          ),
        ],
      ),
    ];
  }
}

class _ConnectForm extends StatefulWidget {
  const _ConnectForm();

  @override
  State<_ConnectForm> createState() => _ConnectFormState();
}

class _ConnectFormState extends State<_ConnectForm> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _isBusy = false;
  ServerProblem? _problem;

  @override
  void dispose() {
    _address.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await librarySync.connect(_address.text, _name.text, _password.text);
      // The page shows how it goes
      if (await librarySync.sync(isAsked: true)) toast('Devices in sync'.i18n);
    } catch (e, st) {
      Logger.root.warning('Server not used', e, st);
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = e is ServerException ? e.problem : ServerProblem.other;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final TextStyle about = TextStyle(
      fontSize: 15,
      height: 1.4,
      color: AlchemyPalette.of(context).secondaryText,
    );
    final bool isPassword = _problem == ServerProblem.refused;
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'The same favorites, playlists, podcasts and history on all your devices. Alchemy has no server and no account: it uses yours, if it speaks WebDAV, like Nextcloud, ownCloud or many NAS.'
                  .i18n,
              style: about,
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _address,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Address of the server'.i18n,
                hintText: 'cloud.example.com',
                errorText: _problem == null || isPassword
                    ? null
                    : _problemText(_problem!),
                errorMaxLines: 4,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.username],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: 'Username'.i18n),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _connect(),
              decoration: InputDecoration(
                labelText: 'Password'.i18n,
                helperText:
                    'With Nextcloud, create an app password in its settings, under Security.'
                        .i18n,
                helperMaxLines: 3,
                errorText: isPassword ? _problemText(_problem!) : null,
                errorMaxLines: 4,
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 50,
              child: _isBusy
                  ? const Center(child: CircularProgressIndicator())
                  : PillButton('Connect'.i18n, onPressed: _connect),
            ),
            const SizedBox(height: 20),
            Text(
              'The first time, what is on this phone and on the server is put together: nothing is removed. Then what you add or remove on one device changes on the others.'
                  .i18n,
              style: about.copyWith(fontSize: 13.5),
            ),
          ],
        ),
      ),
    );
  }
}
