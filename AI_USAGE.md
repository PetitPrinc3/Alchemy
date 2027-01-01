# How AI is used in Alchemy

I wrote Alchemy 1.0 on top of [ReFreezer](https://github.com/DJDoubleD/ReFreezer). I have less time for it than I used to. Rather than letting it stop working, I decided to work with an AI as my assistant, starting with version 2.0 (December 2026). The AI is [Claude](https://claude.com), made by Anthropic.

I decide what Alchemy does and how it should behave. I try each change on my own phone, send back what is wrong, and publish the code. Claude proposes solutions, writes code, tests and documentation, and looks for the cause of the bugs.

The app itself contains no AI, and sends nothing to one. Flow, the mixes and the playlists made for you are plain calculations, done on your phone.

## What was there before

Most of what Alchemy does was already in version 1.0, and worked:

*   The downloads of tracks, albums, playlists and podcasts;
*   The offline mode, with its library, its search and its blind tests;
*   The blind tests, their scores and their results;
*   The podcasts;
*   Song recognition, with the history of what was recognized;
*   The synchronized lyrics, the sleep timer, the scrobbling to Last.fm;
*   Android Auto, the import of playlists from Spotify, the themes and the fonts;
*   The name, the logo, and the liquid that the design is built on.

## What Claude changed

These parts existed. Claude rewrote some of their code, or added to them:

*   The screens: a new design, its icons, and work to make them more fluid;
*   The downloads: from YouTube, without decryption, with a single notification;
*   The offline mode: it follows the network by itself, and has mixes;
*   The podcasts: search on YouTube Music, any feed, episodes that start again where they were left, and alerts for the new ones;
*   The blind tests, song recognition, the lyrics and Android Auto: a new look, and what the change of source asked for;
*   The imports: files from Deezer, Spotify, Apple Music and YouTube Music, and CSV files.

## What Claude added

*   The catalog and the audio of YouTube Music instead of Deezer, with InnerTubeX and NewPipe Extractor, which do most of that work;
*   The favorites, playlists and history that stay on the phone, without an account;
*   The two widgets, the animated wallpaper, and the lyrics in the notifications;
*   The music files of the phone;
*   Flow and the mixes sorted on the phone, the playlists made for you and the yearly recap;
*   The same volume for every track, the fades, the equalizer to draw, the speed of the podcasts;
*   The transfer to another phone, the automatic copies, and the sync between devices;
*   What to do with the tracks that YouTube refuses because of an age limit;
*   The data saving;
*   The automated tests, and most of the documentation.

## What to expect

Counted in lines, more than 80% of the code was written or rewritten since version 2.0. This says how much was typed again, not where the ideas come from: a good part of it replaces code that already did the job.

The automated tests only cover part of the app, and I try it on my phone, not on yours. Do not assume that a human has read every line. If you plan to reuse some of this code, read it first, and if something looks wrong, [tell me](https://github.com/PetitPrinc3/Alchemy/issues).
