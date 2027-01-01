<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/banner_dark.png">
  <img src="./assets/banner.png" alt="Alchemy">
</picture>

[![Latest commit](https://img.shields.io/github/last-commit/PetitPrinc3/Alchemy)](../../commit/master)
[![License](https://img.shields.io/github/license/PetitPrinc3/Alchemy)](./LICENSE)

[![Flutter](https://img.shields.io/badge/Flutter-v3.50.4-blue?logo=flutter)](https://flutter.dev/)
[![Dart](https://img.shields.io/badge/Dart-v3.14.4-blue?logo=dart)](https://dart.dev/)
[![Android API](https://img.shields.io/badge/Android%20API-35-green?logo=android)](https://developer.android.com/about/versions/15)
[![Java JDK](https://img.shields.io/badge/Java%20JDK-25-blue?logo=openjdk)](https://openjdk.java.net/projects/jdk/25/)

---

> [!IMPORTANT]
> As I transition to other personal projects, development on Alchemy will slow down.  
> I am actively seeking developers who are interested in contributing and continuing this project.  
> If you’re interested, please feel free to get in touch—I’d be happy to assist you.  
> Thank you to everyone who has shown interest and support for this project.  

---

Alchemy plays music from YouTube, podcasts and the files of your phone. There is no account to create: your favorites, your playlists and your history stay on your phone.

#### :rocket: Alchemy Features:

*   Search the whole catalog of YouTube Music, and play any track without ads;
*   Like, save, and add your favorite tracks to your own playlists, without an account;
*   Bring your music with you: favorites, playlists and years of listening from Deezer, Spotify, Apple Music and YouTube Music, read on your phone from a file, at once for most of them, or from the link of a playlist that you share with Alchemy;
*   Listen to Flow, an endless mix, or pick a mood: YouTube gives the tracks, your phone sorts them by your tastes;
*   Get playlists made for you, on your phone: discoveries of the week, forgotten tracks, your top of each year, and a recap of your year in music;
*   Sing along to the songs you love with synchronized lyrics, on your lock screen too if you turn them on there;
*   Set the sound your way: every track at the same volume, fades between tracks, an equalizer to draw with a finger, and the speed of the podcasts;
*   Download tracks, playlists, and albums for offline listening, or to a folder with their tags;
*   Keep going without a network: library, search, lyrics, mixes and blind tests all work offline;
*   Play the music files of your phone next to the rest: same player, same search, and playlists that mix both;
*   Search podcasts and their episodes on YouTube Music, or paste the address of any feed: the home screen shows their new episodes and those you did not finish. Each one picks up where you left it, and you can jump 10 seconds back or forward;
*   Get a notification for the new episodes of the podcasts you choose, as often as you like;
*   Play from the home screen with two widgets, from your car with Android Auto, and from the notification;
*   Set the liquid of the player as an animated wallpaper: it rises with the song on your lock screen;
*   Challenge yourself with playlist-based blind tests;
*   With your own keys: scrobbling to Last.fm, and song recognition with ACRCloud;
*   Keep your library safe: Alchemy copies it on its own to a folder you choose, every week for instance, and brings it back from there;
*   Keep the same library on several devices, through a server of yours that speaks WebDAV: Nextcloud, a NAS, and others;
*   Change phone with one file that holds everything, or leave with a CSV file that other apps can read;
*   Choose what leaves your phone: private listening, search only when you confirm it, no history if you prefer;
*   Customize themes, accent colors, and more.

This project originates from [ReFreezer](https://github.com/DJDoubleD/ReFreezer) by @DJDoubleD. Up to version 2, it was a client for Deezer. Nothing of that is left: this version has no Deezer key, no login and no decryption.

## :hammer_and_wrench: Compile from Source

Get Alchemy running: Follow [these instructions](./HOWTO.md) to compile it yourself.

## :camera_flash: Screenshots

<p align="center">
    <img src="./assets/screenshots/Readme.png" alt="Alchemy: a playlist, the offline home, the player, the lyrics and the light theme">
</p>

<details>
<summary>More screens</summary>

<table>
  <tr>
    <td align="center" width="25%"><img src="./assets/screenshots/home.png" alt="Home"><br>Home</td>
    <td align="center" width="25%"><img src="./assets/screenshots/search.png" alt="Search"><br>Search</td>
    <td align="center" width="25%"><img src="./assets/screenshots/library.png" alt="Library"><br>Library</td>
    <td align="center" width="25%"><img src="./assets/screenshots/playlist.png" alt="Playlist"><br>Playlist</td>
  </tr>
  <tr>
    <td align="center" width="25%"><img src="./assets/screenshots/player.png" alt="Player"><br>Player</td>
    <td align="center" width="25%"><img src="./assets/screenshots/lyrics.png" alt="Lyrics"><br>Lyrics</td>
    <td align="center" width="25%"><img src="./assets/screenshots/podcast.png" alt="Podcasts"><br>Podcasts</td>
    <td align="center" width="25%"><img src="./assets/screenshots/artist.png" alt="Artist"><br>Artist</td>
  </tr>
  <tr>
    <td align="center" width="25%"><img src="./assets/screenshots/offline.png" alt="Offline"><br>Offline</td>
    <td align="center" width="25%"><img src="./assets/screenshots/phone.png" alt="On this phone"><br>On this phone</td>
    <td align="center" width="25%"><img src="./assets/screenshots/blind_test.png" alt="Blind test"><br>Blind test</td>
    <td align="center" width="25%"><img src="./assets/screenshots/song_catcher.png" alt="Song recognition"><br>Song recognition</td>
  </tr>
  <tr>
    <td align="center" width="25%"><img src="./assets/screenshots/migration.png" alt="Bring your music"><br>Bring your music</td>
    <td align="center" width="25%"><img src="./assets/screenshots/made_for_you.png" alt="Made for you"><br>Made for you</td>
    <td align="center" width="25%"><img src="./assets/screenshots/recap.png" alt="Yearly recap"><br>Yearly recap</td>
    <td align="center" width="25%"><img src="./assets/screenshots/privacy.png" alt="Privacy"><br>Privacy</td>
  </tr>
</table>

<p align="center">
    <img src="./assets/screenshots/player_landscape.png" alt="Player in landscape mode" width="80%">
</p>

</details>

## :robot: AI usage

I have less time for Alchemy than before, so I decided to work with an AI, Claude, as my assistant from version 2.0. [This page](./AI_USAGE.md) says what was already there, what it changed and what it added. The app itself contains no AI.

## :star2: Credits

*   Built upon [ReFreezer](https://github.com/DJDoubleD/ReFreezer) by @DJDoubleD;
*   Audio found by [NewPipe Extractor](https://github.com/TeamNewPipe/NewPipeExtractor) by Team NewPipe, under the GPLv3;
*   Search, albums, artists and home read by [InnerTubeX](https://github.com/MetrolistGroup/innertubex) by the Metrolist team, under the GPLv3;
*   [ytmusicapi](https://github.com/sigma67/ytmusicapi) by @sigma67 documents the pages of YouTube Music, some of which are used by the tests;
*   Lyrics provided by [LRCLIB](https://github.com/tranxuanthang/lrclib) by @tranxuanthang;
*   Fonts: [Unbounded](https://fonts.google.com/specimen/Unbounded) and [Figtree](https://fonts.google.com/specimen/Figtree), under the SIL Open Font License;
*   Icons: based on [Lucide](https://lucide.dev), under the ISC License;
*   The first Alchemy design was inspired by [Mallari Kishor's Spotify Redesign](https://www.behance.net/gallery/194018249/Spotify-App-Redesign).

## :lady_beetle: Bugs

*   YouTube changes often. When something stops working, [update the two libraries that follow it](./HOWTO.md#when-youtube-changes): the fix usually comes from them;
*   [Tell me!](https://github.com/PetitPrinc3/Alchemy/issues)

## :lock: Privacy

**Alchemy** has no server and collects nothing. It asks YouTube, LRCLIB and the feeds of some podcasts for what you search and listen to, and Apple's directory for the podcasts that YouTube does not have: they see your IP address, like any site you visit. YouTube gets no account and no cookie that identifies you, and the number it gives to each visitor is forgotten every three hours. There is one exception, off by default: if you sign in with a Google account in the settings, it is used for the tracks that YouTube refuses because of an age limit, and for nothing else. Its session is encrypted on your phone. YouTube does not provide for this use, and could suspend the account.

Your library, your history and your tastes stay on your phone, and out of the backups of your Google account. If you choose to sync your devices, your library and your history also go to your own server, whose password stays in the private storage of the app. The files of other services are read there too. Deezer and Spotify are only contacted when you give the link of a playlist, Last.fm and ACRCloud once you give their keys, and Google Fonts if you choose another font. GitHub is asked once a day for new versions of the app, and the podcasts you choose for their new episodes even when the app is closed: both can be turned off in the settings.

## :balance_scale: Disclaimer & Legal

**Alchemy** is free software under the [GPLv3](./LICENSE), made for educational and private use.
You are responsible for how you use it, and for respecting the law of your country and the rights of the artists.

**Alchemy** reads public pages of YouTube without its official API, which goes against YouTube's [Terms of Service](https://www.youtube.com/t/terms).

**Alchemy** has no partnership with, and is not endorsed by, YouTube, Google, Deezer, Spotify, Apple, Last.fm or ACRCloud. Their names and brands belong to their respective owners.
