# Scroblytics

A native Mac app for exploring and managing your [Last.fm](https://www.last.fm) listening history.

Scroblytics copies your scrobbles to your Mac and keeps them there. You can browse them, chart them over time, ask questions about
them in plain English, and tidy up the details that Last.fm itself can't. It has no account and no server of its own.

> **Beta.** It is usable every day but still young. Please report anything that looks wrong.

## What it does

- **Overview, Top Charts and Library.** Your most-played artists, albums and tracks for any date range, with how each moved against
  the previous period, plus the full library with artwork, tags, lengths, tempos and release dates.

  <img width="60%" alt="Overview dashboard" src="https://github.com/user-attachments/assets/bc87c310-76a1-4685-ad8d-0ca0e22e028e" />

- **Share cards.** **Share** on Overview makes a listening profile for any period: totals, top artists and albums, genres, release
  decades, countries, the hours you listen, how much of it was new to you, an album for each season and kind of weather, and your most
  played song. Switch sections on and off, choose a dark or light card and your own accent colour, then copy or save the image. Charts and
  goals have Share buttons too. Cards are made on your Mac and nothing is sent anywhere unless you post the image yourself.

  <img width="40%" alt="A listening profile share card" src="docs/images/profile-card.png" />

- **Trends, Timeline and Milestones.** Listening over time, streaks, heatmaps, "on this day", round-number milestones, and how your taste
  has shifted.

  <img width="60%" alt="Trends" src="https://github.com/user-attachments/assets/28fce6d2-d2a5-46f2-9a22-f4d1b718d38a" />

- **Ask.** Type a request such as "my most played album from each release year" or "loved tracks I haven't played in two years". Ask shows
  how it understood the sentence, as filters you can adjust, before anything runs. It can use Apple's on-device model, or a larger model
  through your own API key (Claude, OpenAI, Gemini) or one you run yourself (for example Ollama).

  <img width="60%" alt="Ask" src="https://github.com/user-attachments/assets/e4af6426-7196-431d-b8a4-fcf95fcfbba3" />

- **Query.** The same engine by hand: combine more than 100 fields (plays, rank movement, release year, tempo, loved status and more)
  with conditions, sorting, per-artist, per-album and per-release-year caps, and date scopes.

  <img width="60%" alt="Query" src="https://github.com/user-attachments/assets/dc5ea294-c50e-4ddb-87f9-2165b6bddd04" />

- **Tools.** Time Machine, Similar Sounds, Fading Favorites, The Climb, Rabbit Hole, Album Turnovers, Chart Toppers, Missing Data,
  Library Gaps, Loved Status Audit, Tag Management, a Collage Generator, and more.

  <img width="60%" alt="Rabbit Hole, one of the Tools" src="https://github.com/user-attachments/assets/a1792dc3-99a1-45fd-894d-3288731ef92e" />

- **Custom icons.** Make your own marks to sit beside songs, albums and artists: search for a symbol, pick a colour, and say when it shows,
  for example by one of your tags, by how often you have played it, or by whether a song is in an Apple Music playlist.

- **Your own corrections.** Fix spellings, release dates, tempos and artwork on your Mac. Back them up and restore them.

  <img width="60%" alt="Editing a release date" src="https://github.com/user-attachments/assets/22d49660-357e-4875-a2a9-fe0ade79443f" />

Everything is explained in the app under **Help**.

## Requirements

- macOS 15 or later (Apple silicon or Intel).
- A Last.fm account. All Scroblytics needs is your username: it comes with its own Last.fm API key, so you don't register one. (If you
  prefer to use a key of your own, that is an advanced option in Settings; Last.fm requires a Last.fm Pro subscription on the account
  that owns an API key.) Your username stays on your Mac, in the Keychain.
- Optional: the Music app, for the features that look at your Music library. The on-device Ask model needs macOS 26 or later.

## Install

1. Download the latest `Scroblytics-<version>.dmg` from the [Releases](../../releases) page.
2. Open it and drag **Scroblytics** to **Applications**.
3. Open the app and follow the Welcome screen.

Scroblytics tells you when a newer release exists (once a day, and you can turn that off); it never updates itself, so you download
the new disk image from the Releases page the same way.

Releases are signed and notarized by Apple's process, so macOS will only ask the usual "downloaded from the internet" question the
first time. Each release also includes a SHA-256 checksum file if you want to verify the download.

## Privacy

Your history lives in a database on your Mac. The app contacts only the services it needs (Last.fm, Deezer, GetSongBPM, MusicBrainz and
the Ask provider you choose), and **Offline mode** stops all of it. There is no telemetry. Read the full policy in
[PRIVACY.md](PRIVACY.md).

## Feedback

Found a bug or have an idea? [Open an issue](../../issues), or write to scroblytics@tutamail.com (**Help › Send Feedback…** starts the message). Please don't paste your API keys. If something goes wrong, **Help › Report a Problem…** gathers a summary (no account name, keys or music) and the latest crash report for you to send; nothing is sent unless you choose to.

## License and acknowledgements

Scroblytics is free to use but is proprietary software: see [LICENSE](LICENSE). The source is visible for reading and for reporting
problems, not for reuse.

Scroblytics is an independent project. It is not affiliated with or endorsed by Last.fm, Apple, Deezer, GetSongBPM, MusicBrainz,
Anthropic, OpenAI or Google. Listening data comes from your own Last.fm account; supplementary data comes from Deezer, MusicBrainz and
[GetSongBPM.com](https://getsongbpm.com) (tempo data).

Map data that ships inside the app: country outlines from [Natural Earth](https://www.naturalearthdata.com) (public domain), and a list of cities from [GeoNames](https://www.geonames.org), licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/). The cities are trimmed to name, region, country, coordinates and population; the list is otherwise as GeoNames published it.
