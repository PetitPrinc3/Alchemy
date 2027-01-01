<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/banner_dark.png">
  <img src="./assets/banner.png" alt="Alchemy">
</picture>

[![Flutter](https://img.shields.io/badge/Flutter-v3.50.4-blue?logo=flutter)](https://flutter.dev/)
[![Dart](https://img.shields.io/badge/Dart-v3.14.4-blue?logo=dart)](https://dart.dev/)
[![Android API](https://img.shields.io/badge/Android%20API-35-green?logo=android)](https://developer.android.com/about/versions/15)
[![Java JDK](https://img.shields.io/badge/Java%20JDK-25-blue?logo=openjdk)](https://openjdk.java.net/projects/jdk/25/)
[![License](https://img.shields.io/github/license/PetitPrinc3/Alchemy)](./LICENSE)

---

> [!IMPORTANT]
> This page aims at providing compilation steps for Alchemy.
> By compiling and using this app, you have read and understood the [legal](./README.md#balance_scale-disclaimer--legal) section of the Alchemy project.
> You take full responsibility for using the app according to the aforementioned disclaimer.

# :hammer_and_wrench: Getting Started: Compilation Guide

> [!TIP]
> Alchemy is built by those who use it: versions are published as source code.

## Quick start

You need [Flutter](https://docs.flutter.dev/get-started) 3.50 and Android Studio, whose own JDK is the one Flutter uses. Any JDK from 17 to 25 works. Dart comes with Flutter, and the first build downloads Gradle, the Android SDK packages and the NDK.

```bash
git clone https://github.com/PetitPrinc3/Alchemy.git
cd Alchemy
./tool/setup.sh          # Windows: powershell -ExecutionPolicy Bypass -File tool\setup.ps1
```

The script fetches every dependency (forks included) and generates the code. Then:

```bash
flutter run              # on a connected device or an emulator
```

> [!NOTE]
> Run the script again whenever you change a class annotated with `@JsonSerializable`.

## API keys: none needed

Music, podcasts and lyrics work without any key. Two services ask for one, and each user can type theirs in the settings of the app:

*   Last.fm, for scrobbling: [https://www.last.fm/api](https://www.last.fm/api)
*   ACRCloud, for song or humming recognition: [https://console.acrcloud.com/](https://console.acrcloud.com/). Free for 14 days, then paid. When nothing is recognized anymore, the screen says why, with the [code](https://docs.acrcloud.com/sdk-reference/error-codes) of ACRCloud

To have them in the app that you build, copy [`lib/.env.example`](./lib/.env.example) to `lib/.env`, fill it in, and add `--dart-define-from-file=lib/.env` to `flutter run` or `flutter build`. The file is never committed, but the keys can be read in the APK: do not publish an APK built with keys that you want to keep for yourself.

## Creating Signing Keys

This step is optional. Without `android/key.properties`, release builds are signed with the debug key: fine for your own device, not for distribution.

Generate signing keys for your release build using Java's `keytool`:

```powershell
keytool -genkey -v -keystore ./keys.jks -keyalg RSA -keysize 2048 -validity 10000 -alias <YourKeyAlias>
```

Move `keys.jks` to `android/app` and create `android/key.properties`:

```properties
storePassword=<storePassword>
keyPassword=<keyPassword>
keyAlias=<keyAlias>
storeFile=keys.jks
```

## Building the App

Finally, build the release APK:

```bash
flutter build apk --split-per-abi --release
```

The generated APKs will be found under `build/app/outputs/flutter-apk`. Install the one of your device, `arm64-v8a` for almost every recent phone:

```bash
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

## Updating the version

Android compares build numbers, the part after the `+` of `version` in `pubspec.yaml`, and refuses a lower one. It follows the version, with two digits for each of the last two parts: `3.0.0+30000`, then `3.0.1+30001` or `3.1.0+30100`. With `--split-per-abi`, Flutter adds 1000 (armeabi-v7a), 2000 (arm64-v8a) or 4000 (x86_64) to it: update an app installed this way with an APK built the same way, because `flutter run` gives a lower number.

The app looks for the latest release of the repository once a day, and compares its tag, `3.0.1` for instance, with its own version. It shows the notes of the release and a link to it. If an APK is attached to the release, it also downloads and installs it: keep the names that Flutter gives them, as `app-arm64-v8a-release.apk`, and sign them with the same key as the installed app, or Android refuses them. Releases are looked for where `lib/utils/project.dart` says: change it in a fork.

## The name of the app for Android

Android knows version 3 as `definitely.not.refreezer`, and version 2 as `definitely.not.deezer`: both can be installed side by side. It is `applicationId` in `android/app/build.gradle`, the only place to change it. Do it before you start to use the app: under another name it is another app, with an empty library. *Settings > Copy and transfer* moves what you have from one to the other.

## How the project is organized

*   `lib/api`: where everything comes from. `music_library.dart` is what the screens talk to: it answers from the device first, then from `catalog.dart`.
    *   `music_pages.dart` says what a page of YouTube Music gives. `innertube_pages.dart` gets it from InnerTubeX, through `packages/alchemy_music`; `youtube_music.dart` and `youtube_parser.dart` are its backup.
    *   `clips.dart` puts songs in the place of music videos: a video has no cover. `video_title.dart` works out what each one is about.
    *   `podcasts.dart` finds podcasts on YouTube Music with `youtube_podcasts.dart`, reads the feeds of the others, and asks Apple's directory when YouTube has nothing.
    *   `lyrics_finder.dart` does the same for lyrics.
    *   `podcast_news.dart` keeps the last episodes of the podcasts in the library, `episode_progress.dart` where each one was left: the home screen shows both. `episode_alerts.dart` holds which ones tell about their new episodes, and `EpisodeCheck.java` looks for them while the app is closed.
    *   `user_library.dart` holds the favorites and the playlists, `offline_library.dart` is the database of the downloads, `phone_library.dart` holds the music files of the phone.
    *   `importer.dart` adds the library of another service at once. `waiting.dart` finds each of its tracks on YouTube Music later, when it is on the screen or about to play. `utils/same_item.dart` tells that two files are about the same track, album or podcast, whatever their words.
    *   `listening.dart` sums up what is listened to, `tastes.dart` works out what the user likes, `made_lists.dart` makes playlists of it.
    *   `google_account.dart` is the Google account that the user may give for the tracks with an age limit. See below.
    *   `recognition.dart` reads the answers of ACRCloud, refusals included, and finds the song on YouTube Music.
    *   `backup.dart` puts everything in one file, `library_csv.dart` makes one for other apps. `auto_copy.dart` makes the first one from time to time, through `CopyFolder.java`, in a folder that the user opens to the app. The files stay there when the app is uninstalled; once it is back, the user has to choose the folder again.
*   `lib/exports`: reads the files that Deezer, Spotify, Apple and Google give to their users. `export_reader.dart` recognizes them by what they hold. The names of their columns come from people who published them: if yours is refused, that is where to look. `csv_export.dart` reads those of [Exportify](https://github.com/watsonbox/exportify) and of version 2.
*   `android/app/src/main/java`: `MusicSource.java` gets the address of the audio from NewPipe Extractor, `StreamServer.java` hands it to the player, `DownloadService.java` downloads it. `RemoteAudio.java` waits a few seconds when an address that was just given is refused, then asks for another one. When YouTube refuses a video itself, for an age limit or a country, `other_versions.dart` looks for the same recording under another address: nothing gets around the limit. The user chooses in the settings: another version, always marked as such (`refused.dart`), their own Google account, for YouTube to check their age itself, or nothing. `Loudness.java` reads how loud each track is in the same answer of YouTube: if it changes, tracks play at a guessed volume, and nothing else breaks. `EpisodeCheck.java` is started by Android from time to time: `FeedReader.java` reads feeds as `rss_feed.dart` does, and has to give the same dates and ids. `ShareActivity.java` receives the links and the files that other apps share, for `shared.dart`.
*   `packages/alchemy_music` also holds the Google account of the user, for the tracks with an age limit and nothing else. `SignInActivity.kt` shows the page of Google and takes the cookies that YouTube Music got, `AccountStore.kt` encrypts them with a key of the Android Keystore, out of any backup, and `GoogleAccount.kt` is what the app calls, once YouTube refused a track without an account. `AccountReader.kt` reads the list (HLS) that the site gives to Safari, `SoundLists.kt` chooses the sound in it, `AacParts.kt` takes its frames out of the parts, whatever is around them, and `M4aFile.kt` puts them in a file. YouTube forgets this list now and then: it is asked for again. If it does not come, the sound is read as YouTube Music does (SABR), which YouTube only allows to some accounts. Nothing imitates the proof that it asks its own pages for: if both ways end up asking for it, these tracks no longer play. When a part is not understood, the application log gives its first bytes. On the side of Java, `AgeLimited.java` keeps the last ones for the player. Cookies never go to the media servers, nor to a log.
*   `lib/utils/network.dart`: whether the network answers, and why not.
*   `lib/service`: the player and its notification. `startup.dart` starts them without any screen, for Android Auto and the widgets.
    *   `sound.dart` holds the numbers: volumes, fades, curves of the equalizer. `decks.dart` has the queue, and the two players that a fade needs: `decks_test.dart` checks that Android plays what is on the screen, with players that behave as those of `just_audio`, `loudness.dart` finds how loud each track is, `equalizer.dart` sets the equalizer of the phone.
*   `lib/ui`: the screens. They are all made of `components.dart` and `tiles.dart`.
*   `packages/alchemy_music`: the Android side of InnerTubeX. It gives plain names to what the library finds, and nothing else.
*   `packages/alchemy_surfaces`: the Android side of the widgets, the wallpaper, the covers of Android Auto, the equalizer, the music files of the phone and the folder of the copies.

`flutter test` runs the tests on your computer, without a network: `test/data` has pages of YouTube Music as they were in 2026.

## When YouTube changes

Nothing has to be watched. The day something stops working, one command takes the latest versions of the two libraries that follow YouTube, builds the app with them, and brings the previous ones back if they do not fit:

```powershell
powershell -ExecutionPolicy Bypass -File tool\update.ps1 -Install   # Windows
```
```bash
tool/update.sh --install                                           # Linux, macOS
```

`-Install` puts the app on the connected phone. The two versions are in `android/gradle.properties`:

| Library | What it does in Alchemy | Followed by |
| --- | --- | --- |
| [NewPipe Extractor](https://github.com/TeamNewPipe/NewPipeExtractor/releases) | Finds the audio to play and to download | The NewPipe team |
| [InnerTubeX](https://github.com/MetrolistGroup/innertubex/blob/main/CHANGELOG.md) | Reads the search, albums, artists, playlists, home, moods and mixes | The Metrolist team |

`lib/api/youtube_music.dart` reads the same pages as InnerTubeX, and answers when it cannot. The credits, in the settings of the app, tell when that happens.

If the build says that a dependency "requires libraries and applications that depend on it to compile against version 38" (or higher), write that number instead of 37 in `android/build.gradle`, `android/app/build.gradle` and `packages/alchemy_music/android/build.gradle`, then start again.

If the build fails with the new versions, their code changed in a way that the app has to follow: `packages/alchemy_music` for InnerTubeX, `MusicSource.java` for NewPipe Extractor. If it works but a page stays empty, the libraries are not ready yet: try again a few days later.

`flutter test test_live` asks the real services, without InnerTubeX, and tells which ones changed.

## Build tools

These versions go together. After a Flutter upgrade, take the new ones from the output of `flutter create` in an empty folder rather than from the latest release of each tool.

| Tool | Version | Where |
|---|---|---|
| Flutter (with Dart) | 3.50.4 (3.14.4) | `flutter upgrade` |
| Gradle | 9.5.0 | `android/gradle/wrapper/gradle-wrapper.properties` |
| Android Gradle Plugin | 9.3.1 | `android/settings.gradle` |
| Kotlin Gradle Plugin | 2.4.20 | `android/settings.gradle` |
| JDK | 17 to 25 | the one of Android Studio, or `flutter config --jdk-dir` |

## Troubleshooting

*   **`InternalProblems` was removed in Gradle 9.6.0**: something upgraded Gradle alone, often a suggestion of Android Studio. Put back the version above in `gradle-wrapper.properties`.
*   **`cannot find symbol` `BAKLAVA`, `threadId()` or `of(String,String,String)` in sqflite**: `compileSdk` is lower than 36. Do not edit the package, check `androidApiVersion` in `android/build.gradle`.
*   **`INSTALL_FAILED_VERSION_DOWNGRADE`**: the build number is lower than the one of the installed app, see [Updating the version](#updating-the-version). Build again after changing it: `flutter install` installs the last APK as it is.
*   **`INSTALL_FAILED_UPDATE_INCOMPATIBLE`**: the installed app was signed with another key. Uninstalling it also removes its downloads and settings, so look for the right `android/key.properties` first.
*   **`*.g.dart` not found**: run `tool/setup` again.
*   **A dependency changed after a `git pull`**: run `flutter pub get`. Versions are locked by `pubspec.lock`, commit it when you upgrade a package on purpose.

---

⭐ If this project helps you, don’t forget to **star the repo**!
