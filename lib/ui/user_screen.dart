import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:logging/logging.dart';

import '../api/cache.dart';
import '../api/deezer.dart';
import '../api/definitions.dart';
import '../api/music_library.dart';
import '../api/offline_library.dart';
import '../api/phone_library.dart';
import '../fonts/line_icons.dart';
import '../startup.dart';
import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/cover_colors.dart';
import '../utils/network.dart';
import 'cached_image.dart';
import 'components.dart';
import 'details_screens.dart';
import 'downloaded_screen.dart';
import 'downloads_screen.dart';
import 'elements.dart';
import 'library.dart';
import 'login_screen.dart';
import 'menu.dart';
import 'phone_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';

class UserScreen extends StatefulWidget {
  const UserScreen({super.key});

  @override
  State<UserScreen> createState() => _UserScreenState();
}

class _UserScreenState extends State<UserScreen> {
  ImageDetails get _picture => ImageDetails.fromJson(cache.userPicture);

  Future<void> _load() async {
    if (!await isConnected()) return;
    try {
      final User? user = await deezerAPI.getUser(deezerAPI.userId);
      if (user == null) return;
      cache.userName = user.name ?? cache.userName;
      if (user.image != null) cache.userPicture = user.image!.toJson();
      await cache.save();
      if (mounted) setState(() {});
    } catch (e) {
      Logger.root.info('Profile not refreshed: $e');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: network,
        builder: (context, _) =>
            _build(context, network.reason != OfflineReason.noAccount),
      );

  Widget _build(BuildContext context, bool hasAccount) => Scaffold(
        body: Refreshable(
          _load,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              _Header(picture: _picture),
              Group(
                children: [
                  GroupRow(
                    icon: LineIcons.settings,
                    title: 'Settings'.i18n,
                    onTap: () => push(context, const SettingsScreen()),
                  ),
                  if (!hasAccount)
                    GroupRow(
                      icon: LineIcons.human_circle,
                      title: 'Log in'.i18n,
                      subtitle: 'To play music from Deezer too'.i18n,
                      onTap: () => openLogin(context),
                    )
                  else
                    GroupRow(
                      icon: LineIcons.pen,
                      title: 'Edit your profile'.i18n,
                      subtitle:
                          network.isOffline ? 'Needs a connection'.i18n : null,
                      isEnabled: !network.isOffline,
                      onTap: () async {
                        await push(context, const UpdateUserScreen());
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
              if (hasAccount)
                ListenableBuilder(
                  listenable: Listenable.merge(
                      [offlineLibrary, network, musicLibrary]),
                  builder: (context, _) {
                    final int waiting = musicLibrary.pending.visibleLength;
                    return Group(
                      title: 'Offline'.i18n,
                      note: waiting == 0
                          ? null
                          : '%s changes will be sent to Deezer once online.'
                              .i18n
                              .replaceFirst('%s', '$waiting'),
                      children: [
                        GroupRow(
                          icon: LineIcons.download,
                          iconColor: Theme.of(context).primaryColor,
                          title: 'Downloads'.i18n,
                          value: '${offlineLibrary.trackCount}',
                          onTap: () => push(context, const DownloadedScreen()),
                        ),
                        GroupRow(
                          icon: LineIcons.arrows_top_down,
                          title: 'Downloads in progress'.i18n,
                          onTap: () => push(context, const DownloadsScreen()),
                        ),
                        SwitchRow(
                          icon: LineIcons.offline,
                          title: 'Offline mode'.i18n,
                          subtitle: 'Only plays what is on this device'.i18n,
                          value: network.isForced,
                          onChanged: setOfflineMode,
                        ),
                      ],
                    );
                  },
                ),
              Group(
                title: 'Library'.i18n,
                children: [
                  GroupRow(
                    icon: LineIcons.heart_fill,
                    iconColor: AlchemyColors.gold,
                    title: 'Favorites'.i18n,
                    value: hasAccount
                        ? '${cache.libraryTracks?.length ?? 0}'
                        : '${phoneLibrary.favorites.trackCount}',
                    onTap: () => push(
                      context,
                      PlaylistDetails(hasAccount
                          ? Playlist(id: cache.favoritesPlaylistId)
                          : phoneLibrary.favorites),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: phoneLibrary,
                    builder: (context, _) => GroupRow(
                      icon: LineIcons.phone,
                      title: 'On this phone'.i18n,
                      value: phoneLibrary.isEmpty
                          ? null
                          : '${phoneLibrary.trackCount}',
                      onTap: () => push(context, const PhoneScreen()),
                    ),
                  ),
                  GroupRow(
                    icon: LineIcons.note_list,
                    title: 'Playlists'.i18n,
                    onTap: () => push(context, const LibraryPlaylists()),
                  ),
                  GroupRow(
                    icon: LineIcons.album,
                    title: 'Albums'.i18n,
                    onTap: () => push(context, const LibraryAlbums()),
                  ),
                  GroupRow(
                    icon: LineIcons.human_circle,
                    title: 'Artists'.i18n,
                    onTap: () => push(context, const LibraryArtists()),
                  ),
                  GroupRow(
                    icon: LineIcons.podcast,
                    title: 'Podcasts'.i18n,
                    onTap: () => push(context, const LibraryShows()),
                  ),
                  GroupRow(
                    icon: LineIcons.arrow_time,
                    title: 'History'.i18n,
                    onTap: () => push(context, const HistoryScreen()),
                  ),
                ],
              ),
              const MiniBarSpace(),
            ],
          ),
        ),
      );
}

class _Header extends StatelessWidget {
  final ImageDetails picture;
  const _Header({required this.picture});

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool isDark = palette.brightness == Brightness.dark;
    final Color color = Color(cache.userColor ?? CoverColors.plain.panel);
    return Container(
      padding: EdgeInsets.fromLTRB(
          pageMargin, MediaQuery.paddingOf(context).top + 26, pageMargin, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(palette.background, color, isDark ? 0.85 : 0.4)!,
            palette.background,
          ],
        ),
      ),
      child: Row(
        children: [
          Cover(picture, size: 84, isRound: true),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cache.userName.isEmpty ? 'Alchemy' : cache.userName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(21),
                ),
                if (cache.userEmail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      cache.userEmail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        color: Color.lerp(
                            palette.secondaryText, palette.text, 0.4),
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

class UpdateUserScreen extends StatefulWidget {
  const UpdateUserScreen({super.key});

  @override
  State<UpdateUserScreen> createState() => _UpdateUserScreenState();
}

class _UpdateUserScreenState extends State<UpdateUserScreen> {
  final TextEditingController _name =
      TextEditingController(text: cache.userName);
  String _sex = cache.userSex;
  Uint8List? _newPicture;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final Map<String, dynamic> data =
          await deezerAPI.callGwLightApi('deezer.getUserData');
      final dynamic user = data['results']?['USER'];
      if (user == null) return;
      final bool isUntouched = _name.text == cache.userName;
      cache.userName = user['BLOG_NAME'] ?? cache.userName;
      cache.userEmail = user['EMAIL'] ?? cache.userEmail;
      cache.userSex = user['USER_GENDER'] ?? cache.userSex;
      await cache.save();
      if (!mounted) return;
      setState(() {
        if (isUntouched) _name.text = cache.userName;
        _sex = cache.userSex;
      });
    } catch (e) {
      Logger.root.info('Profile not loaded: $e');
    }
  }

  Future<void> _choosePicture() async {
    final XFile? file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1000,
      maxHeight: 1000,
    );
    final Uint8List? bytes = await file?.readAsBytes();
    if (bytes != null && mounted) setState(() => _newPicture = bytes);
  }

  Future<void> _chooseGender() async {
    final String? sex = await chooseOne<String>(
      context,
      title: 'Gender'.i18n,
      selected: _sex,
      choices: [Choice('F', 'Female'.i18n), Choice('M', 'Male'.i18n)],
    );
    if (sex != null && mounted) setState(() => _sex = sex);
  }

  Future<void> _save() async {
    final String name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = "The username can't be empty.".i18n);
      return;
    }
    setState(() => _isSaving = true);
    try {
      if (_newPicture != null) {
        final String picture =
            await deezerAPI.profilePictureUpload(imageData: _newPicture!);
        if (picture.isNotEmpty) {
          cache.userPicture =
              ImageDetails.fromPrivateString(picture, type: 'user').toJson();
        }
      }
      if (name != cache.userName) {
        await deezerAPI.updateUser(name: name);
        cache.userName = name;
      }
      if (_sex != cache.userSex) {
        await deezerAPI.updateUser(sex: _sex);
        cache.userSex = _sex;
      }
      await cache.save();
      toast('Profile updated!'.i18n);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      Logger.root.warning('Profile not saved: $e');
      toast('Please check your connection and try again later...'.i18n);
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlchemyPage(
        title: 'Edit your profile'.i18n,
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: PillButton('Save'.i18n, onPressed: _isSaving ? null : _save),
          ),
        ],
        children: [
          const SizedBox(height: 16),
          Center(
            child: EditablePicture(
              isRound: true,
              size: 148,
              onTap: _choosePicture,
              child: _newPicture != null
                  ? Image.memory(_newPicture!, fit: BoxFit.cover)
                  : CachedImage(
                      url: ImageDetails.fromJson(cache.userPicture).full ?? '',
                      width: 148,
                      height: 148,
                    ),
            ),
          ),
          SectionTitle('Username'.i18n),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin),
            child: TextField(
              controller: _name,
              decoration: InputDecoration(errorText: _error),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
          ),
          Group(
            note: 'The email address can only be changed on deezer.com.'.i18n,
            children: [
              GroupRow(
                icon: LineIcons.mail,
                title: 'Email'.i18n,
                value: cache.userEmail,
              ),
              GroupRow(
                icon: LineIcons.human,
                title: 'Gender'.i18n,
                value: switch (_sex) {
                  'F' => 'Female'.i18n,
                  'M' => 'Male'.i18n,
                  _ => '',
                },
                onTap: _chooseGender,
              ),
            ],
          ),
        ],
      );
}
