import Foundation

extension HelpContent {
    static let accountsSection = HelpSection(id: "accounts", title: "Accounts, keys & privacy", articles: [
        HelpArticle(
            id: "lastfm-account",
            title: "Your Last.fm account (and your own API key)",
            summary: "What to enter, where it is kept, what it lets the app do, and the optional own key.",
            blocks: [
                .paragraph("Scroblytics reads your listening history from Last.fm. All it needs is your **Last.fm username**. There is no password, and you don’t need an API key: the app comes with its own."),
                .heading("Set it up"),
                .steps([
                    "On the welcome screen, or in **Settings (⌘,) › Sync**, type your username (the name in your profile address, last.fm/user/…) and click **Test & Save**. The app first asks Last.fm whether the account works. If it does, you see how many scrobbles it found, the account is saved, and the first import starts by itself. If not, nothing is saved and the message says what to fix (a misspelled username, a private profile, no connection).",
                    "Watch the import in the banner at the top. A large history takes a while (see [Sync, Full Resync, and Targeted Resync](help://sync-types)), but you can use the app while it runs.",
                ]),
                .heading("What this allows"),
                .paragraph("With just the username the app can **read**: your scrobbles, loved tracks, tags, now-playing track, similar-music data, album tracklists and popularity numbers. It cannot change anything on Last.fm until you also connect [Track Actions](help://track-actions)."),
                .callout(.note, "If you have hidden your recent listening in Last.fm’s privacy settings, Last.fm may refuse to return it to the app. Check your Last.fm privacy settings if a sync reports an error."),
                .heading("The app’s key, and using your own (advanced)"),
                .paragraph("Requests to Last.fm carry an **API key**. Scroblytics has its own key built in, shared by everyone who uses the app. It identifies the app, not you, and it is not stored in your Keychain. Last.fm requires a **Last.fm Pro** subscription on the account that owns an API key, so the app’s developer keeps one."),
                .paragraph("If you would rather use a key of your own, open **Settings › Sync** and click **Use my own API key instead (advanced)**. Register an API application at **last.fm/api/account/create** (any name and description); Last.fm shows an **API key** and a **Shared secret**. The account you register it under needs **Last.fm Pro**, and a key whose owner has no Pro stops working (Last.fm error 33). Enter the key and click **Test & Save**."),
                .bullets([
                    "**Moving between the app’s key and your own** keeps your username, your history and everything else. Last.fm’s approval for [Track Actions](help://track-actions) belongs to one key, so you approve those once more after a switch.",
                    "**If you used your own key before the app had one built in,** a strip offers a one-click **Switch** (also in Settings › Sync as **Switch to Scroblytics’ built-in key**). Nothing changes unless you click, and if Last.fm ever refuses your key, the failed sync offers **Use built-in key** too.",
                    "**If Last.fm refuses the app’s key** (“Last.fm isn’t accepting the key built into Scroblytics right now”), it isn’t something you did wrong: Last.fm can limit or suspend a key. Try again later, or use your own key. **Help › Report a Problem…** tells the developer.",
                ]),
                .heading("Where it is stored"),
                .bullets([
                    "Your username and, if you connect Track Actions, the session key are saved as one item in the **macOS Keychain** (service `app.scroblytics.Scroblytics.lastfm`, account `credentials`). If you use your own key, that key and its shared secret are saved in the same item. None of it is stored in the app’s database, preferences or logs.",
                    "Your **username** is also recorded in the local database (with your sync progress) and in the metadata of a backup file. A [backup](help://data-backup) never contains an API key, secret or session key.",
                    "Each request to Last.fm carries your username and the API key in the web address, over HTTPS. If you use your own key, treat it as yours: don’t share it. Last.fm can limit or revoke a key that is misused.",
                ]),
                .heading("If the app can’t read it"),
                .paragraph("Now and then macOS won’t hand the saved account back: your login keychain is locked (for example after it auto-locked), access was refused when macOS asked, or the saved item has become unreadable. Scroblytics then says so, with the reason, instead of treating it as if you had no account: with nothing imported yet you see **Scroblytics can’t read your Last.fm account from the Keychain** with **Try Again**, **Set Up Again…** and **Open the app anyway**; with history already imported, a strip under the toolbar says syncing and lookups are paused and offers **Try Again**. Unlock your login keychain (Keychain Access, or sign out and in), or choose **Allow** or **Always Allow** if macOS asks, then press **Try Again**. If it keeps happening, **Set Up Again…** (or Settings › Sync) lets you enter the account again; if the Keychain refuses to save it, delete the item named `app.scroblytics.Scroblytics.lastfm` in **Keychain Access** and try again. Your imported history isn’t affected. Scroblytics reads the account from the Keychain once per session, and again when you come back to the app, so a change you make elsewhere is picked up."),
                .heading("Things to know"),
                .bullets([
                    "**Saving a different username, or switching or changing the API key, clears write access.** The session key (and an own key’s secret) are reset, so you reconnect Track Actions. Saving the same account again keeps it.",
                    "**Remove Account…** (in the same Settings › Sync section) makes the app forget your username, any API key you entered and your write access. Your synced history, loved tracks, edits and everything else stay on your Mac (see [Where your data lives](help://data-storage)), and the authorization you gave Last.fm is not revoked. You can add the account again later.",
                    "**Switching to a different Last.fm username isn’t supported.** Synced history isn’t kept separately per account, so a second account’s plays would be merged into the first’s.",
                ]),
            ]
        ),
        HelpArticle(
            id: "track-actions",
            title: "Track Actions (writing to Last.fm)",
            summary: "The optional connection that lets the app love tracks, edit your tags and scrobble missed plays.",
            blocks: [
                .paragraph("**Track Actions** is the app’s write access to your Last.fm account. It enables:"),
                .bullets([
                    "**Love / Unlove Track** in the right-click menu.",
                    "Adding and removing **your own tags** on artists, albums and tracks, and the [Tag Management](help://tool-tag-management) tool.",
                    "**Scrobbling missed plays** from [Unscrobbled Plays](help://tool-unscrobbled-plays): plays Apple Music made that were never scrobbled, sent with the time Music says it last played each song.",
                ]),
                .callout(.warning, "Anything Track Actions writes changes your **public Last.fm profile**. Loves, tags and scrobbles are visible to others on your profile. Tag Management and Unscrobbled Plays can change many tracks at once; each always shows a review of exactly what it will do first. A scrobble can only be deleted on Last.fm’s own website, not from Scroblytics."),
                .heading("Connect"),
                .steps([
                    "First save your Last.fm username (see [Your Last.fm account](help://lastfm-account)).",
                    "In **Settings › Sync › Track Actions**, click **Connect**. Your browser opens a Last.fm page asking you to approve access.",
                    "Approve it, return to Scroblytics and click **I’ve approved access**. “Track actions are enabled” appears.",
                ]),
                .paragraph("If you use your own API key instead of the app’s, Track Actions first asks for its shared secret: click **View my API accounts**, copy the **Shared secret** for the application you registered (not the API key), paste it into **API Secret** and click **Save Secret**, then **Connect**."),
                .heading("What is stored and sent"),
                .bullets([
                    "The **session key** Last.fm returns is stored in the same Keychain item as your username. The app’s own shared secret is part of the app; if you use your own key, its secret is stored in that item too.",
                    "A shared secret is **never sent to Last.fm**. It is used on your Mac to sign each write request; Last.fm receives the signature and the session key.",
                ]),
                .heading("Disconnect"),
                .paragraph("**Disconnect Track Actions** deletes the session key (and, with your own key, its secret) from your Mac. Your username stays, so reading and syncing keep working. It does **not** revoke the authorization at Last.fm: to fully revoke it, remove the application in your Last.fm account settings. To reconnect, click **Connect** again (with your own key you also re-enter its secret)."),
                .heading("If it stops working"),
                .paragraph("“Last.fm rejected the session… Reconnect Track Actions in Settings” means the session key is no longer valid (for example you revoked it, or you switched keys or username). Connect again."),
            ]
        ),
        HelpArticle(
            id: "ask-keys",
            title: "Ask engines and their API keys",
            summary: "Which engines exist, what each sends, and where keys are kept.",
            blocks: [
                .paragraph("[Ask](help://ask) turns a sentence into filters using a language model. You choose the engine in **Settings › Ask**. In [Offline mode](help://offline-mode) the cloud engines (Claude, OpenAI, Gemini) are unavailable; Apple on-device, Ollama and a server on this Mac keep working."),
                .paragraph("A model that runs on your own Mac can be slow on the first question: Ask’s instructions are long, and the model reads them before answering (about a minute for a 14-billion-parameter model the first time, then a few seconds while Ollama keeps it loaded and remembers them). Ollama is sent a leaner answer shape than the cloud services, so a smaller model has less to fill in."),
                .table(headers: ["Engine", "Where it runs", "Key"], rows: [
                    ["**Apple on-device** (default)", "On this Mac, with Apple’s own model. Needs macOS 26 or later.", "None"],
                    ["**Claude (Anthropic)**", "Anthropic’s servers", "Your Anthropic API key"],
                    ["**OpenAI**", "OpenAI’s servers", "Your OpenAI API key"],
                    ["**Google Gemini**", "Google’s servers", "Your Google API key"],
                    ["**Ollama (local)**", "The server you point at, normally this Mac", "None"],
                    ["**OpenAI-compatible server**", "The server you point at", "Optional"],
                ]),
                .heading("What a cloud engine receives"),
                .paragraph("Your sentence, the list of query fields with their descriptions, today’s date and your UTC offset, the date your history begins, and up to 60 of your **tag names**. **No scrobbles and no results are sent**; the query runs on your Mac. A sentence is capped at 2,000 characters."),
                .paragraph("Apple on-device sends nothing anywhere. Ollama sends to the address you set (private if it is on your Mac). An OpenAI-compatible server receives what a cloud provider would, so use one you trust."),
                .heading("Keys"),
                .bullets([
                    "Paste a key in Settings › Ask and click **Save**. It is stored in the macOS Keychain, one item per provider (service `app.scroblytics.Scroblytics.ask`). It is never written to settings, logs, backups or web addresses. **Remove** deletes it.",
                    "**Fetch models** asks the provider which models it offers; model names change often, so they are editable.",
                    "**Test** sends a real question and shows how long it took and how many tokens it used, and how it was read.",
                ]),
                .heading("Cost, speed and accuracy"),
                .bullets([
                    "You pay your provider for cloud use; the app doesn’t track spending. Each question carries a long instruction prompt (on the order of ten thousand tokens), which providers may cache. An account on a provider’s lowest rate-limit tier can hit its per-minute limit after a few questions; Ask then says it is being rate-limited.",
                    "Larger cloud models read requests much more accurately than the on-device model, which is private and free but often misreads, and can’t do “similar to…” requests. Settings › Ask shows the latest measured results for each provider.",
                    "Requests time out after 90 seconds. Failed requests are never silently retried.",
                ]),
            ]
        ),
        HelpArticle(
            id: "apple-music-details",
            title: "Apple Music library details",
            summary: "Date added, genre, tempo and length from your Music library, for Query, the song, album and artist pages, and where a tempo or length was missing.",
            blocks: [
                .paragraph("Last.fm knows when a song was scrobbled, not when you got it. Your Music library does, and it also holds each song's genre, tempo tag and length. Turn on **Settings › Sync › Apple Music library details** and Scroblytics reads those four things, keeps them in a file on this Mac, and uses them in the places below. It only reads: nothing is changed in Music or on Last.fm, and nothing leaves your Mac."),
                .heading("Where it shows up"),
                .bullets([
                    "**Query** gains two fields, **Date added to Apple Music** and **Apple Music genre**, for songs, albums and artists (an album or artist gets the earliest date added and the most common genre among its songs). A song that isn't in your library, and everything before the first read, has no value.",
                    "**Song, album and artist pages** show **Added to Music** and **Genre** tiles once a read has been saved. A song that isn't in your library says so, with a small circular-arrow button on the tile that reads Music again (the read is a snapshot, so a song or album you renamed in Music since the last read looks missing until you do; Music must be open). The pages update when the read finishes.",
                    "**Length** gets one more source, the same way. The song's length in your library fills in where Deezer had nothing and you entered none, so those songs get a length on their page, in **Time listened** and out of the Missing Data list, and are never looked up on Deezer. A length you entered wins. A length found online wins over the one in your library, unless you switch on **Use Apple Music’s length instead of the online one** in Settings, which makes your library’s length win wherever it has one (Time listened and Missing Data change as soon as you switch it; it is off by default because it changes numbers already counted). Songs missing a length that this can't fill (no identical title, or copies that disagree and no album settles it) can still use Missing Data's **Import from Apple Music**, which matches more loosely.",
                    "**Tempo** gets one more source. The tempo tag in your library fills in where no tempo was found online and you entered none, so those songs show it on their page and in the **BPM**, **Tempo range** and **Tempo source** fields (the source reads Apple Music), and are never looked up online. A tempo you entered wins, and a tempo found online wins over the tag.",
                ]),
                .heading("When it reads"),
                .paragraph("Off until you turn it on, because the first read asks macOS for permission to control Music. After that it never opens Music or reads on a timer of its own. After each sync, and only while Music is already open, it asks Music how many songs the library holds. If the number has changed (songs were added or removed), or the last read is over 12 hours old (which is how an edited genre or tempo tag is noticed), it reads the whole library, which takes about eight seconds in the background. **Refresh Now** reads at once. A song added while Music was closed shows up at the first sync after Music is opened. **Forget What Was Read** deletes the file."),
                .heading("How songs are matched"),
                .paragraph("A Last.fm song is just an artist name and a title, so matching it to a library song is done cautiously."),
                .steps([
                    "**The same artist and title** (capitals and spacing don't matter) is the song, and **the album decides which version**. When the library holds a song more than once (a studio album, a compilation, a live record), the copy on the album Last.fm has the song scrobbled under is the one used, and its date added, genre, tempo and length are the ones shown; the other copies are ignored. An album name that differs only by an edition note or punctuation counts as the same album. If you play a song under several albums, the one you play most that your library has a copy of wins. When no album settles it (the song has no album on Last.fm, or none of its albums is in your library), all the copies are used together: the earliest date added counts, the genre most copies carry, and a tempo only when the copies agree to within 2 BPM (a length, 2 seconds).",
                    "**A different spelling of the same song** (the library says “Title”, Last.fm says “Title (feat. Someone)”) is matched only when it pairs one to one: exactly one library title and exactly one Last.fm title are left once the identical ones are paired. Tempo and length are the exception: they belong to a recording, so only identical titles ever get them.",
                    "**Anything else is skipped.** When the library has more than one title a Last.fm song could be, it gets nothing from Music, and **Songs that couldn't be matched** in Settings lists them with the candidates, so you can make the titles agree. A library title that already belongs to an identical Last.fm title is never lent to another spelling.",
                ]),
                .paragraph("Date added is the date in your library as Music records it. If part of your library was imported or rebuilt in one go, many songs share that date."),
            ]
        ),
        HelpArticle(
            id: "tempo-lookup",
            title: "Tempo (BPM) and its sources",
            summary: "Where a track’s tempo comes from, how to correct it, and the optional GetSongBPM key.",
            blocks: [
                .paragraph("Scroblytics shows a track’s **tempo** in beats per minute on its page, as the **BPM** and **Tempo range** columns in [Query](help://query-basics), and as a field in [Missing Data](help://metrics-missing-data). Tempos are looked up one track at a time and remembered. A track you open, or that a Query or Missing Data list asks for, is looked up first. In between, the app works slowly through your **1,500 most-played tracks** that have no tempo yet, at launch and after each sync; turn that off in **Settings › Tempo › Look up tempos in the background**. The status line shows progress, and the tempos fill in as they arrive."),
                .heading("Where it comes from"),
                .steps([
                    "**Your correction.** A tempo you enter on the track page always wins, and is included in a [backup](help://data-backup).",
                    "**GetSongBPM**, using the key built into the app (or your own, if you save one in Settings › Tempo). It also supplies a **time signature** and **key** (the Time signature and Musical key fields). A result is accepted only if its artist and title match the track, so a different artist’s song of the same name is not used.",
                    "**Deezer**, which needs no sign-in. It is the fallback when GetSongBPM has no match or can’t be used. Here too a result counts only when it is the same song (artist and title, apart from case, punctuation and edition notes). Deezer has no tempo on some copies of a song, so up to three copies are read before it counts as no value.",
                    "**Apple Music**, the tempo tag in your own library, if you have turned on [Apple Music library details](help://apple-music-details). It is used only where nothing was found online and you entered nothing, and only for a song with the same artist and title (the copy on the album you play it under, if the library holds it more than once); those songs are then never looked up online.",
                ]),
                .paragraph("When neither source has a tempo, “no value” is remembered and the track is looked up again after about three months. A lookup that fails for a temporary reason (no connection, a rate limit) is never remembered as “no value”; it is retried. GetSongBPM’s allowance (3,000 lookups an hour) is shared by every copy of the app, so each Mac looks up GetSongBPM slowly, about one track every seven seconds, so working through 1,500 tracks takes a few hours. You can quit at any time; it carries on at the next launch."),
                .heading("Correcting a tempo"),
                .paragraph("Tempo detectors often report half or double the tempo you feel. On the track page, click the pencil beside Tempo and use **÷ 2** or **× 2**, or type a value (a positive number up to 999, kept to two decimals). **Reset to Detected** removes your correction."),
                .heading("The GetSongBPM key"),
                .bullets([
                    "The app includes its own key, so nothing needs setting up. If you have a key of your own (request one at getsongbpm.com/api), paste it in **Settings › Tempo** and click **Save**; it is used instead. **Test** does one real lookup so a wrong key is reported.",
                    "Your own key is stored in the macOS Keychain (service `app.scroblytics.Scroblytics.getsongbpm`), never in settings, logs or backups. **Remove** deletes it and the built-in key is used again.",
                    "GetSongBPM’s free tier requires a credit, shown in Settings › Tempo: tempo data from GetSongBPM.com.",
                    "A key GetSongBPM refuses is skipped for the rest of the session, so tempos keep resolving from Deezer.",
                ]),
                .callout(.note, "Tempo lookups send only artist and track names as search text, and stop in [Offline mode](help://offline-mode)."),
            ]
        ),
        HelpArticle(
            id: "name-corrections",
            title: "Correcting names",
            summary: "Show an artist, album or track name with the capitalization and spacing you prefer, on this Mac only.",
            blocks: [
                .paragraph("Last.fm sometimes spells a name oddly: an album its artist titles “Midnight Garden” can come back as “MidNight GARDEN”, a track as “Song TWO”. **Correct Name…** lets you choose how a name is **shown** in Scroblytics. Only capitalization and spacing can change, so the corrected name is always the same name. Nothing is changed on Last.fm, and your saved plays keep Last.fm’s spelling."),
                .heading("How to correct a name"),
                .bullets([
                    "Right-click an artist, album or track anywhere (Top Charts, Library, Overview, Tools…) or use its “…” button, and choose **Correct Name…**.",
                    "On an artist, album or track page, click the pencil beside the title.",
                    "Or let [Name Corrections](help://tool-name-corrections) find them: it lists names that look oddly capitalized or spaced, with a suggestion to apply, edit or dismiss.",
                    "Type the spelling you want under **Show as**. The sheet lists the spellings Last.fm has, with their plays. **Save** is available once your spelling differs from what is shown and still reads as the same name; a different word, an inserted space or a missing letter is refused, with the reason.",
                    "**Reset to Last.fm’s spelling** takes a correction back.",
                ]),
                .heading("What it changes"),
                .bullets([
                    "The name everywhere it is shown: Top Charts and Library, Overview, Trends, Timeline, Query and Ask results, the artist, album and track pages, Tools, share cards and collages.",
                    "Two spellings that differ only by capitalization or spacing become one row, with their plays added together. Top Charts already did this for albums and tracks that differ only by case, showing the first spelling it met; a correction decides which one is shown, and makes the other screens agree.",
                    "A correction on an album applies to that album by that artist (and to tracks credited to the artist with guests). A compilation, shown under Various Artists, is corrected as one album: the correction applies to every artist's plays of it, and Name Corrections lists it once. An album with “(Deluxe Edition)” or another edition name in its title is a different album and keeps its own name; correct each one. A track correction applies to every album that track is on.",
                    "Query finds names by their text without regard to capitalization, so a saved query that names an album still works.",
                ]),
                .heading("What it does not change"),
                .paragraph("Last.fm, the plays in your database, a backup of your history, and everything Scroblytics sends to Last.fm or looks up (tags, loves, scrobbles, release dates, Apple Music matching). Those keep using Last.fm’s spelling, which Last.fm and Apple Music treat as the same name. Playlists exported to Apple Music find their tracks the same way as before."),
                .heading("Backup"),
                .paragraph("Your corrections are part of a Scroblytics backup and come back with a restore (an older backup without them leaves yours alone). They are stored only on this Mac and are never sent anywhere."),
            ]
        ),
        HelpArticle(
            id: "artist-origin",
            title: "Where artists are from",
            summary: "The city, state or region and country each artist was born or formed in, from MusicBrainz, and how to correct it.",
            blocks: [
                .paragraph("Scroblytics asks MusicBrainz, a free open music database, where each of your artists is from, starting with the ones you play most, and keeps the answers on this Mac. A person is shown as **Born in** a place and a group as **Formed in** one. It runs quietly in the background (the status strip reads “artist origins”), a library of a few hundred artists takes under an hour and a few thousand several hours, and it only asks about artists it has not asked about before. Switch it off in **Settings › Sync › Artist origins**."),
                .heading("Where it shows up"),
                .bullets([
                    "**Artist pages** show the place in a tile, with a pencil to correct it. An artist waiting for its turn says “Checking…”, and opening an artist's page moves it to the front of the queue.",
                    "**Query** has [Origin fields](help://fields-origin): the artist's city, state or region, country, the whole place in one piece, and whether a best guess is waiting to be checked. An album or track takes its artist's place, and **Resolve** asks for the artists your results are waiting on.",
                    "**Trends › Taste & eras** has a world map of where the artists you played in a period are from: countries shaded by their share, cities as dots, hover for the details, click to open those artists in Query ([how it is worked out](help://metrics-trends-other)).",
                    "**Trends › Taste & eras › Close to home** shows, week by week, month by month or year by year, how much of what you play is by artists from your own city, region and country ([how it is worked out](help://metrics-trends-other)).",
                    "**Trends › Taste & eras › Countries you’ve heard** is a passport: every country you have heard an artist from, with the day you first did and who it was ([how it is worked out](help://metrics-trends-other)).",
                    "**[Trips](help://tool-trips)** says what share of the plays on each trip were by artists from the country you were in, and **[Rabbit Hole](help://tool-rabbit-hole)** has a Places option that favours the same scene or crosses borders.",
                    "**[Artist Map](help://tool-artist-map)** can color its dots by country, and its panel says where the selected artist is from and what country a group mostly comes from.",
                    "**[Missing Data](help://tool-missing-data)** lists the artists with no origin, and the best guesses still to check.",
                    "**Ask** understands a request like “artists I play from the United Kingdom”.",
                ]),
                .heading("City, state or region and country"),
                .paragraph("MusicBrainz knows the city. Scroblytics walks up from it to the state, province or nation and the country. The state or region is the highest of those below the country: Georgia, England, Ontario. A city directly under its country has none. Countries are spelled one way for every artist, so “is United Kingdom” finds them all."),
                .heading("Best guesses and wrong artists"),
                .paragraph("Several artists can share a name. When MusicBrainz lists close namesakes, the best one is used and the tile says **Best guess: check**. Open the pencil: **Looks Right** keeps it, or under **Wrong artist?** pick the right one from the artists MusicBrainz has with that name (**Search MusicBrainz** lists them again), and its place is looked up. An artist MusicBrainz does not know shows **Unknown**; you can still type a place for it."),
                .heading("Correcting a place yourself"),
                .paragraph("The pencil opens **City**, **State / region** and **Country** (a menu of countries). Whatever you save is shown as “corrected” and is never replaced by a lookup. **Reset to Detected** takes it back. Your corrections, and the MusicBrainz artists you picked, are part of a [backup](help://data-backup); the places that were looked up are not, because they can be looked up again."),
                .heading("Map data and credits"),
                .paragraph("Places on a map come from data inside the app, so drawing one sends nothing anywhere: country outlines from [Natural Earth](https://www.naturalearthdata.com) (public domain) and a list of cities from [GeoNames](https://www.geonames.org), licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/). A city that is not on the list is placed at the middle of its state or region, or of its country, and marked as approximate."),
                .heading("What leaves your Mac"),
                .paragraph("Only artist names, sent to MusicBrainz one at a time, about every few seconds (its limit is about one a second). [Offline mode](help://offline-mode) pauses it. A lookup that fails for a temporary reason is never remembered as “unknown”; it is tried again at the next launch or sync. An artist MusicBrainz did not know is asked about again after about three months, and a found place after a year. **Forget Looked-Up Places…** in Settings deletes what was looked up and keeps your own corrections."),
            ]
        ),
        HelpArticle(
            id: "what-leaves-your-mac",
            title: "What leaves your Mac",
            summary: "Every outside service the app talks to, and what it is told.",
            blocks: [
                .paragraph("Everything you build in Scroblytics (history, edits, saved queries) lives on your Mac. These are the only outside services it contacts. There is no analytics or tracking. [Offline mode](help://offline-mode) stops every one of them."),
                .paragraph("The full privacy policy is published online: [Scroblytics Privacy Policy](\(AppIdentity.privacyPolicyURLString))."),
                .table(headers: ["Service", "Used for", "What it receives"], rows: [
                    ["**Last.fm** (`ws.audioscrobbler.com`)", "Sync, loved tracks, tags, now playing, similar music (Rabbit Hole and Artist Map keep the answers on your Mac for 30 days), tracklists, popularity; and writes (loves, tags, scrobbles) if Track Actions is connected", "Your username and the API key (the app’s, or your own if you chose one); artist, album, track and tag names in the request. Writes add a session key and signature."],
                    ["**Deezer** (`api.deezer.com`, no sign-in)", "Track lengths, tempos (fallback), release dates (fallback), artwork, popularity", "Artist, album and track names as search text"],
                    ["**GetSongBPM** (`api.getsong.co`)", "Track tempo, time signature and key", "Artist and track names as search text, with the app’s (or your own) GetSongBPM key"],
                    ["**MusicBrainz**", "Album release dates, and where artists are from (Settings › Sync › Artist origins)", "Artist and album name, or just the artist name, with the project’s contact address in the request header, as MusicBrainz asks. Answers about artists’ places are kept on your Mac"],
                    ["**Image servers** (Last.fm, Deezer)", "Downloading artwork, and your Last.fm profile picture if you turn on **Include my profile picture** for shared cards (the address of the picture comes from Last.fm’s `user.getInfo`)", "An ordinary image request"],
                    ["**Apple Music catalogue** (`itunes.apple.com`, no sign-in)", "**View in Apple Music**, only when you choose it", "Artist, album or track name as search text; the answer is the page to open in the Music app"],
                    ["**Open-Meteo** (`archive-api.open-meteo.com`, `api.open-meteo.com`, `geocoding-api.open-meteo.com`, no sign-in)", "Hourly weather for your home place and any trips you add, only if you turn on **Settings › Weather**; and the city search there", "The coordinates (rounded to about 11 km) of your home place and of any trip, with date ranges; the city name you type when searching. Nothing about your music."],
                    ["**GitHub** (`api.github.com`, no sign-in)", "The daily check for a newer version of Scroblytics (turn it off in Settings › General › Updates)", "An ordinary web request: your IP address and the app’s name and version, such as “Scroblytics/0.9.0”. Nothing about you or your library."],
                    ["**Your Ask provider** (if you pick one)", "Ask", "See [Ask engines](help://ask-keys)"],
                ]),
                .heading("Things that stay on your Mac"),
                .bullets([
                    "Your **Apple Music / Music app** library. The app reads it through Music’s own scripting for Fix Album Match, Loved Status Audit, Library Gaps, Songs Without Albums, Unscrobbled Plays (and its optional check after each sync), Duplicate Scrobbles’ play-count comparison, the optional Apple Music library details, the playlists your [custom icons](help://tool-custom-icons) and queries ask about (their names, and the songs in the ones you choose), importing durations, and playlist export. None of it is sent anywhere. Scroblytics changes Music only when you ask it to: **Create Apple Music Playlist** makes a playlist (or adds to one you pick) from tracks already in your library; if you turn on **Keep this playlist updated after each sync** for a playlist, Scroblytics then changes that one playlist (found by its Music ID, never the rest of your library) after each sync, only while Music is open and never launching it (see [Auto-Updating Playlists](help://tool-auto-playlists)); the Loved Status Audit’s **Remove from Favorites…** un-favorites entries that aren’t in your library, after you confirm; and the Release Year Audit’s **Update Apple Music** sets the Year of the tracks it lists to the year shown in Scroblytics, after you confirm.",
                    "Your **database, images and preferences**. See [Where your data lives](help://data-storage).",
                    "A small **activity log** of what the app did (no music, no account name, no keys), used only by [Report a Problem](help://report-a-problem). It is sent nowhere unless you choose to share it.",
                ]),
                .heading("The Music permission prompt"),
                .paragraph("The first time a feature reads or writes Music, macOS asks whether Scroblytics may control Music. Allow it, or enable it later in **System Settings › Privacy & Security › Automation**. Without it you’ll see “Scroblytics isn’t authorized to control Music.app”. Some features also need Music to be open (“Music isn’t open. Open Music, then try again.”)."),
                .paragraph("Links such as **View in Last.fm**, **View Lyrics on Genius**, and the Last.fm approval page open in your browser only when you choose them. **View in Apple Music** looks the item up in Apple’s public catalogue (see the table above) and opens its page in the Music app; if no page matches, or you are offline, it opens Music’s search instead."),
            ]
        ),
        HelpArticle(
            id: "report-a-problem",
            title: "Reporting a problem",
            summary: "Gather a summary and the latest crash report to send, or send feedback, without anything leaving your Mac by itself.",
            blocks: [
                .paragraph("If Scroblytics misbehaves, **Help › Report a Problem…** (or **Settings › General › Support**) opens a window that gathers what is useful to send. It shows everything first, and **nothing is sent until you press a button**: Scroblytics has no crash reporter and no analytics."),
                .heading("What the window offers"),
                .bullets([
                    "**Crash reports.** If macOS wrote a crash report for Scroblytics, it is listed with its date. **Show in Finder** opens the folder with it selected, ready to attach. A crash report names your Mac account in its file paths, so send it by email rather than posting it publicly. After a crash, a one-line notice under the toolbar offers the same window the next time you open the app.",
                    "**Diagnostic summary.** A short text you can read in the window: the Scroblytics and macOS versions, the kind of Mac, how many scrobbles and artists are imported, how much memory the app is using, whether an account is connected (not its name), where the last sync got to, whether Offline mode is on, and the last 60 lines of the activity log. It contains **no Last.fm name, no keys and no music** (no artist, album or track names), and file paths are removed. **Copy** it, **Save…** it as a text file, or **Refresh** it.",
                    "**Email…** opens a Mail draft to the project address with the summary and, if you leave the box ticked, the newest crash report attached. You decide whether to press Send. If your Mac has no Mail compose window, the summary is copied and your mail app opens with just the address.",
                    "**Open GitHub Issue…** copies the summary and opens the issue page in your browser; paste it in. Issues are public, so leave crash reports for email.",
                ]),
                .heading("The activity log"),
                .paragraph("To make sync problems easy to explain, Scroblytics keeps a small log of what it did and what went wrong, in plain words: that the app launched, that a sync started, finished, stopped or failed and why, that Last.fm asked it to slow down and for how long, that Offline mode changed, and that a database could not be opened. It never records artist, album, track, tag or question text, your Last.fm name or your keys. It keeps only the newest few hundred lines in `~/Library/Application Support/Scroblytics/activity.log`, it is not part of backups, and nothing reads it except you, through this window. **Clear Activity Log** deletes it."),
                .callout(.tip, "When you write to ask for help, say what you were doing and what you expected. The summary shows what the app saw; you know what you were trying to do."),
                .heading("Sending feedback"),
                .paragraph("For an idea, a question or anything you liked or didn't, **Help › Send Feedback…** (also in **Settings › General › Support**) opens a Mail draft to the project address. It gathers nothing: the draft has room for your message and, at the bottom, the Scroblytics and macOS versions, which you can delete. You decide whether to press Send. Without a Mail compose window, your mail app opens with the address, subject and that line filled in."),
                .paragraph("See also [What leaves your Mac](help://what-leaves-your-mac) and [Sync messages and what to do](help://sync-messages)."),
            ]
        ),
    ])
}
