![Alchemy](./assets/banner.png?raw=true)

[![Flutter](https://img.shields.io/badge/Flutter-v3.50.4-blue?logo=flutter)](https://flutter.dev/)
[![Dart](https://img.shields.io/badge/Dart-v3.14.4-blue?logo=dart)](https://dart.dev/)
[![Android API](https://img.shields.io/badge/Android%20API-35-green?logo=android)](https://developer.android.com/about/versions/14)
[![Java JDK](https://img.shields.io/badge/Java%20JDK-25-blue?logo=openjdk)](https://openjdk.java.net/projects/jdk/25/)
[![License](https://img.shields.io/github/license/PetitPrinc3/Deezer?flat)](./LICENSE)

---

> [!IMPORTANT]
> This page aims at providing compilation steps for Alchemy.
> By compiling and using this app, you have read and understood the [legal](./README.md#balance_scale-disclaimer--legal) section of the Alchemy project.
> You take full responsibility for using the app according to the aforementioned disclaimer.

# :hammer_and_wrench: Getting Started: Compilation Guide

> [!TIP]
> While individual commits should compile and produce working APKs, it is highly recommended to use releases.
> To download the latest release, visit [latest](https://github.com/PetitPrinc3/Alchemy/releases/latest)

## Quick start

You need [Flutter](https://docs.flutter.dev/get-started) 3.50 and Android Studio, whose own JDK is the one Flutter uses. Any JDK from 17 to 25 works. Dart comes with Flutter, and the first build downloads Gradle, the Android SDK packages and the NDK.

```bash
git clone https://github.com/PetitPrinc3/Alchemy.git
cd Alchemy
./tool/setup.sh          # Windows: powershell -ExecutionPolicy Bypass -File tool\setup.ps1
```

The script creates `lib/.env`, fetches every dependency (forks included) and generates the code. Fill in `lib/.env`, run the script again, then:

```bash
flutter run              # on a connected device or an emulator
```

> [!NOTE]
> Run the script again whenever you change `lib/.env` or a class annotated with `@JsonSerializable`.

## Providing API Keys

`lib/.env` is created from [`lib/.env.example`](./lib/.env.example) and is never committed:

*   Deezer: the full gateway API key and the Mobile Key (required for authentication)
*   Last.fm: [https://www.last.fm/api](https://www.last.fm/api) (optional, for scrobbling)
*   ACRCloud: [https://console.acrcloud.com/](https://console.acrcloud.com/) (optional, for song or humming recognition)

The project compiles with empty keys, which is what the continuous integration does.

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

The generated APKs will be found under `build/app/outputs/flutter-apk`.

## How the project is organized

*   `lib/api`: Deezer, and everything that works without it. `music_library.dart` is what the screens talk to: it answers from the device first, then from the network. `offline_library.dart` is the database of the downloads, `pending_actions.dart` keeps the changes made offline.
*   `lib/utils/network.dart`: whether Deezer can be reached, and why not.
*   `lib/service`: the player and its notification. `startup.dart` starts them without any screen, for Android Auto and the widgets.
*   `lib/ui`: the screens. They are all made of `components.dart` and `tiles.dart`.
*   `packages/alchemy_surfaces`: the Android side of the widgets, the wallpaper and the covers of Android Auto.

`flutter test` runs the tests of the offline library, the network, the search and the pending changes on your computer.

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
*   **`env.g.dart` or `*.g.dart` not found**: run `tool/setup` again.
*   **A dependency changed after a `git pull`**: run `flutter pub get`. Versions are locked by `pubspec.lock`, commit it when you upgrade a package on purpose.

---

⭐ If this project helps you, don’t forget to **star the repo**!
