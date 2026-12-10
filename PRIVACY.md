# Scroblytics Privacy Policy

*Last updated: 11 October 2026 (version 0.9.0, beta)*

Scroblytics is a Mac app for exploring your own listening history. It runs on your Mac and keeps your data there.
**The developer of Scroblytics does not run any server for the app, does not collect your data, and has no analytics, advertising,
tracking or crash-reporting code in it.** There is no Scroblytics account.

This page explains what the app stores on your Mac and which outside services it talks to, so you can decide whether you are
comfortable with that. The same information is available inside the app under **Help › What leaves your Mac**.

## What stays on your Mac

- **Your listening history and everything the app computes from it** (scrobbles, loved tracks, tags, popularity, durations,
  tempos, release dates, your own corrections, saved queries, decisions you make in the tools) live in a database in
  `~/Library/Application Support/`. Downloaded and custom images live in folders beside it.
- **Preferences** (for example your chosen date range and which Ask engine you use) are stored in the app's macOS preferences.
- **Credentials** (your Last.fm username, any Ask API key, an optional GetSongBPM key of your own and, if you turn on Track
  Actions, a Last.fm session key; also your own Last.fm API key and secret if you choose to use them instead of the app's) are
  stored in your **macOS Keychain**, never in the database, in backups or in logs. The Last.fm API key and shared secret built into
  Scroblytics belong to the app, are the same for everyone who uses it, and are not stored on your Mac separately.
- **Your Music library.** With your permission the app reads your Music app through macOS's scripting interface for features
  such as matching albums, auditing loved tracks, finding gaps and exporting playlists. That information is not sent anywhere.
  If a custom icon or a query asks about an Apple Music playlist, the app reads your playlists' names and the songs in the ones
  you choose, and keeps them in a file in the same folder (`Scroblytics/MusicLibrary/`), never in backups.
  If you turn on *Apple Music library details* in Settings, the app keeps a copy of when each song was added to your library, its
  genre and its tempo tag in a file beside the database (`Scroblytics/MusicLibrary/`), never in backups, which you can delete in Settings.
  The app changes Music only when you ask it to: *Create Apple Music Playlist* (which creates a playlist, or adds tracks to one
  you pick, from tracks already in your library), the Loved Status Audit's *Remove from Favorites…* (after you confirm), and the
  Release Year Audit's *Update Apple Music* (which changes the Year of the tracks it lists, after you confirm).
- **Shared images and text.** The Share button makes an image or text on your Mac. It contains your name only if you turn that
  on, and your Last.fm profile picture only if you also turn that on. Nothing is sent anywhere by the app, and what you copy,
  save or send from the Share menu is your choice. If you turn the picture on, the app asks Last.fm for its address (an ordinary
  request with your username and the API key, like a sync) and downloads it from Last.fm's image server, then keeps it in the
  Scroblytics folder on your Mac and refreshes it about once a week.
- **Weather.** If you turn on weather in Settings, the weather for your home place is downloaded and kept in a `Weather` folder
  in the Scroblytics folder on your Mac. It is not part of backups (it can be downloaded again) and *Remove Downloaded Weather*
  deletes it. Your home place is stored in the app's preferences as a rounded coordinate. Trips (where you were and when) work with or
  without weather: you can record one to see what you listened to on it, and nothing is sent anywhere for that. They are stored in a
  small file in the Scroblytics folder and included in backups (which are not encrypted). A place you only typed a name for stays on
  your Mac. Only with weather turned on is the weather for a trip requested, for its place (chosen in the city search) and dates, so
  Open-Meteo sees where and when, but never who or what you listened to.
- **Backups and exports** you create are files you choose the location of. A backup holds what you created in Scroblytics (edits,
  saved queries, corrections and so on, with your custom pictures and your Last.fm username, but not your listening history); a
  history export holds your plays. Neither is encrypted, so store them as carefully as you would any personal file. They never contain
  your keys. The optional **automatic backup** writes the same kind of file into a folder you choose, weekly, and the app keeps a
  **safety copy** of its database (your history too) for two weeks before the first launch of a new version, in its own folder in
  Application Support. Both stay on your Mac (or in the folder you picked) and nothing is sent anywhere.

The developer has no access to any of this.

## Outside services the app contacts

The app only contacts these services, and only the ones for features you use. Turning on **Offline mode** stops every one of them.

| Service | Why | What it receives |
| --- | --- | --- |
| **Last.fm** | Importing and updating your history, loved tracks, tags, popularity, similar music, now playing. With **Track Actions** connected: loving or unloving tracks, editing your tags and scrobbling plays you ask it to (these change your public Last.fm profile). A scrobble contains the artist, track and album names and the time Music last played the song. | Your Last.fm username and the API key (the one built into the app, or your own if you chose one); artist, album, track and tag names in the requests. Writes also send a session key and a signature (the shared secret is used on your Mac to sign and is never sent). Because the built-in key is shared, Last.fm sees requests from everyone who uses Scroblytics under that one key, as it already sees each username. |
| **Deezer** (no sign-in) | Track lengths, tempos and release dates as a fallback, artwork, popularity | Artist, album and track names as search text |
| **GetSongBPM** | Tempo, time signature and musical key | Artist and track names as search text, with a GetSongBPM key |
| **MusicBrainz** | Album release dates; where artists were born or formed (Settings › Sync › Artist origins, can be turned off) | Artist and album names, or just artist names. As MusicBrainz asks, requests identify the app and a project contact address. Answers about artists' places are kept on your Mac. |
| **Image servers** (Last.fm, Deezer) | Downloading artwork, and your Last.fm profile picture if you turn it on for shared cards | An ordinary image request (your IP address is visible to the server, as with any download) |
| **Open-Meteo** (no sign-in) | Hourly weather for your home place, only if you turn on weather in Settings, and the city search there | The coordinates (rounded to about 11 km) of your home place and of any trip, with date ranges; the city name you type when searching. Nothing about your music or your history. Open-Meteo asks that its data be credited ("Weather data by Open-Meteo.com", CC BY 4.0). |
| **Apple's public catalogue** (`itunes.apple.com`) | *View in Apple Music*, only when you choose it | Artist, album or track name as search text |
| **GitHub** (no sign-in) | Once a day, checking whether a newer version of Scroblytics has been released. You can turn this off in Settings. | An ordinary web request: your IP address and the app's name and version (for example "Scroblytics/0.9.0"). Nothing about you or your library. The app never downloads or installs anything by itself. |
| **The Ask provider you choose** (optional) | Turning a sentence into a query | See below |

Links such as *View in Last.fm* and *View Lyrics on Genius* open in your web browser only when you click them; the browser,
not the app, then talks to that site under its own policy.

### Ask

Ask turns a sentence into filters using a language model that **you choose** in Settings.

- **Apple on-device** (the default where available) runs on your Mac and sends nothing anywhere.
- **Ollama or another server you run** receives requests at the address you set. If that is your own Mac, nothing leaves it.
- **Claude (Anthropic), OpenAI or Google Gemini** are used with **your own account and API key**. When you ask a question, that
  provider receives: your sentence, a description of the query fields, today's date and your time-zone offset, the date your history
  begins, and up to 60 of your tag names. **Your scrobbles and your results are not sent**; the query itself runs on your Mac.
  What the provider does with that is governed by its own terms and privacy policy and by your agreement with it. Scroblytics
  does not see or store your sentences anywhere except your own Mac.

## What the developer receives

Nothing, unless you send it. The app has no telemetry, no usage statistics and no crash reporter. If you choose to share
diagnostic information with Apple through macOS settings, that is between you and Apple.

To help with problems, the app keeps a small **activity log** on your Mac (the newest few hundred lines, in
`~/Library/Application Support/Scroblytics/activity.log`): when a sync started, finished or failed and why, rate-limit waits, Offline
mode changes and similar events. It records no artist, album, track, tag or question text, no Last.fm username and no keys. Nothing
reads it except you: **Help › Report a Problem…** shows it, with a summary of the app's state, and you can copy it, save it, or start an
email or a GitHub issue with it. The app never sends it by itself, and **Clear Activity Log** deletes it. A crash report macOS
writes is yours to attach or not; it names your Mac account in its file paths. If you contact the developer (below), the developer
receives what you choose to send.

## Your choices and control

- Use **Offline mode** to stop all network use.
- Remove a saved key at any time in Settings (the Keychain item is deleted). Revoke Last.fm access in your Last.fm account settings.
- To delete everything the app stores, quit it and delete its database and image folders (see **Help › Where your data lives**)
  and its Keychain items. Because the developer holds none of your data, there is nothing for the developer to delete.
- Your rights over data held by Last.fm, Deezer, GetSongBPM, MusicBrainz, Apple or your Ask provider are exercised with those
  services directly.

## Children

Scroblytics is a general-purpose tool and is not directed at children.

## Changes to this policy

If the app starts using a new outside service or collecting anything, this page will be updated first and the date above changed.
Earlier versions are available in this repository's history.

## Contact

Questions about this policy: scroblytics@tutamail.com

*Scroblytics is an independent project. It is not affiliated with, endorsed by or sponsored by Apple, Last.fm, Deezer, GetSongBPM,
MusicBrainz, Anthropic, OpenAI or Google. Product and service names belong to their owners.*
