import 'package:alchemy_surfaces/copy_folder.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../api/auto_copy.dart';
import '../api/backup.dart';
import '../api/user_library.dart';
import '../fonts/line_icons.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'menu.dart';
import 'migration_screen.dart';

/// Where the copies of the library go, how often, and how to get one back.
class AutoCopyGroup extends StatelessWidget {
  const AutoCopyGroup({super.key});

  static const Map<int, String> _often = {
    1: 'Every day',
    7: 'Every week',
    30: 'Every month',
    0: 'Never',
  };

  /// Also in the settings: nobody comes here to see if it works.
  static String? stateOf(BuildContext context, AutoCopy copies) =>
      switch (copies.problem) {
        CopyProblem.folderGone =>
          'The folder is no longer there: choose it again.'.i18n,
        CopyProblem.notWritten => 'The last copy could not be made.'.i18n,
        null => switch (copies.last) {
            null => null,
            final DateTime last =>
              'Last copy: %s'
                  .i18n
                  .replaceFirst('%s', dateText(context, last)),
          },
      };

  static String dateText(BuildContext context, DateTime date) {
    final MaterialLocalizations words = MaterialLocalizations.of(context);
    return '${words.formatShortDate(date)}, '
        '${words.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  }

  Future<void> _choose(BuildContext context) async {
    try {
      if (!await autoCopy.choose() || !context.mounted) return;
      // The app was just installed again: what matters is what is in there
      if (userLibrary.isEmpty) {
        final List<FolderItem> there = await autoCopy.copies();
        if (there.isNotEmpty && context.mounted) {
          return await _open(context, there.first);
        }
      }
      if (autoCopy.isWorthIt()) await _copy();
    } catch (e, st) {
      Logger.root.warning('Folder not chosen', e, st);
      toast("This can't be done right now.".i18n);
    }
  }

  Future<void> _copy() async {
    if (!autoCopy.isWorthIt()) {
      return toast('There is nothing to copy yet.'.i18n);
    }
    if (await autoCopy.make()) toast('Copy made'.i18n);
  }

  Future<void> _chooseDays(BuildContext context) async {
    final int? days = await chooseOne<int>(
      context,
      title: 'How often'.i18n,
      selected: autoCopy.days,
      choices: [
        for (final MapEntry(key: days, value: name) in _often.entries)
          Choice(days, name.i18n),
      ],
    );
    if (days != null) await autoCopy.setDays(days);
  }

  Future<void> _restore(BuildContext context) async {
    try {
      final List<FolderItem> copies = await autoCopy.copies();
      if (copies.isEmpty) {
        return toast('There is no copy in this folder.'.i18n);
      }
      if (!context.mounted) return;
      final FolderItem? chosen = await chooseOne<FolderItem>(
        context,
        title: 'Your copies'.i18n,
        selected: null,
        choices: [
          for (final FolderItem copy in copies)
            Choice(
              copy,
              dateText(context, AutoCopy.dateOf(copy.name)!),
              subtitle: '%s KB'
                  .i18n
                  .replaceFirst('%s', '${(copy.size / 1024).ceil()}'),
            ),
        ],
      );
      if (chosen != null && context.mounted) await _open(context, chosen);
    } catch (e, st) {
      Logger.root.warning('Copies not read', e, st);
      toast("This can't be done right now.".i18n);
    }
  }

  /// Shows what it holds: nothing is brought back before the user says so.
  Future<void> _open(BuildContext context, FolderItem copy) async {
    final XFile file = XFile((await autoCopy.take(copy)).path);
    final Widget? page = await readLibraryFiles([file]);
    if (page != null && context.mounted) await push(context, page);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: autoCopy,
        builder: (context, _) {
          final bool isChosen = autoCopy.place != null;
          return Group(
            title: 'Automatic copy'.i18n,
            note: isChosen
                ? 'The last five copies of this phone stay in this folder, even if you uninstall Alchemy. Your keys and accounts are not in them, but your listening history is.'
                    .i18n
                : 'Alchemy then keeps a copy of your library there every week. Android refuses its main folders, like Download: create one inside.'
                    .i18n,
            children: [
              GroupRow(
                icon: LineIcons.folder,
                title: 'Folder'.i18n,
                value: autoCopy.place ?? 'Choose'.i18n,
                onTap: () => _choose(context),
              ),
              if (isChosen) ...[
                GroupRow(
                  icon: LineIcons.arrow_time,
                  title: 'How often'.i18n,
                  value: (_often[autoCopy.days] ?? '').i18n,
                  onTap: () => _chooseDays(context),
                ),
                GroupRow(
                  icon: autoCopy.problem == null
                      ? LineIcons.copy
                      : LineIcons.warning,
                  title: 'Copy now'.i18n,
                  subtitle: stateOf(context, autoCopy),
                  isEnabled: !autoCopy.isBusy,
                  onTap: _copy,
                ),
                GroupRow(
                  icon: LineIcons.replay,
                  title: 'Restore a copy'.i18n,
                  onTap: () => _restore(context),
                ),
              ],
            ],
          );
        },
      );
}
