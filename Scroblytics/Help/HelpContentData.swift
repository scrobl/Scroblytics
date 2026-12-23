import Foundation

extension HelpContent {
    static let dataSection = HelpSection(id: "data", title: "Your data", articles: [
        HelpArticle(
            id: "data-storage",
            title: "Where your data lives",
            summary: "What is stored on your Mac, and what is and isn’t removed.",
            blocks: [
                .paragraph("Scroblytics is not sandboxed, so these are ordinary folders in your home Library (the **Library** folder is hidden in Finder; use Go › Go to Folder…)."),
                .table(headers: ["What", "Where"], rows: [
                    ["Your history and everything the app computes or caches (scrobbles, loved tracks, tags, popularity, durations, tempos, release dates, your edits, saved queries)", "`~/Library/Application Support/Scroblytics/Scroblytics.store` (with its `-shm` and `-wal` companion files). Earlier versions kept it in a shared file named `default.store` beside the Scroblytics folder; the first launch of a newer version copies it over and checks the copy, and leaves the old file in place, so you can delete it once everything looks right"],
                    ["Your own images and downloaded artwork", "`~/Library/Application Support/Scroblytics/CustomImages` and `…/CachedImages`"],
                    ["Hourly weather for your home place and your trips (not for a trip you only typed a name for), only if you turned on **Settings › Weather** (never in a backup: it can be downloaded again)", "`~/Library/Application Support/Scroblytics/Weather`"],
                    ["What your Apple Music library says about each song (date added, genre, tempo tag), only if you turned on **Settings › Sync › Apple Music library details** (never in a backup: it is read again from Music; **Forget What Was Read** deletes it)", "`~/Library/Application Support/Scroblytics/MusicLibrary/library-details.json`"],
                    ["Your trips (where you were and when; they work with or without weather), only if you added any; they are in backups", "`~/Library/Application Support/Scroblytics/WeatherTrips.json`"],
                    ["Your Last.fm profile picture, only if you turned on **Include my profile picture** for shared cards", "`~/Library/Application Support/Scroblytics/ProfilePicture`"],
                    ["A full copy of the database, made just before the first launch of a new version (kept for two weeks, never fewer than the two newest; see [Backup, restore and CSV export](help://data-backup))", "`~/Library/Application Support/Scroblytics/Safety Copies`"],
                    ["A small log of what the app did, for [Report a Problem](help://report-a-problem) (no music, account name or keys; the newest few hundred lines)", "`~/Library/Application Support/Scroblytics/activity.log`"],
                    ["Preferences and screen settings (date range, Ask engine choice and model names, and so on)", "The app’s preferences file"],
                    ["Your Last.fm username and session key (and your own Last.fm key and secret, if you chose one), Ask API keys and your own GetSongBPM key", "The macOS Keychain, never in the database. The keys built into the app are part of the app, not saved on your Mac"],
                ]),
                .bullets([
                    "Nothing in the app **deletes your history**. Disconnecting Track Actions only removes the session key (and an own key’s secret) from the Keychain.",
                    "Everything in the database that came from Last.fm can be rebuilt by syncing again. Things **you** created (corrections, overrides, custom images, flagged tracks, saved queries, tag rules, editions you counted on their own, Library Gaps acceptances, Loved Status Audit and Release Year Audit decisions, artist origin corrections, name corrections, compilation choices, Unmatched Tracks decisions, automatic playlists, custom icons) are the part worth backing up: see [Backup and restore](help://data-backup).",
                    "To start completely fresh, quit the app and delete the database files and image folders above, and the Keychain items if you also want the credentials gone.",
                ]),
                .heading("If the app says your database has been emptied"),
                .paragraph("The database is a file only Scroblytics should open, but another program on your Mac could open it by mistake and remove the tables it doesn’t know. At launch, before anything is opened, Scroblytics looks at the file. If it is large but holds no listening history, the app doesn’t start an import over it: it explains what it found and changes nothing."),
                .bullets([
                    "If you have a copy of the file from before (Time Machine, Backblaze or another backup), quit Scroblytics, put the copy back as `Scroblytics.store` and open the app again.",
                    "**Start Over (Keep the File Aside)** moves the emptied file into a `Recovered Databases` folder beside it, so a new database starts and your history imports again. Nothing is deleted, and the file can still be used to recover data later.",
                    "After starting over, restore a Scroblytics backup (**File › Restore Backup…**) to bring back the things you created.",
                ]),
            ]
        ),
        HelpArticle(
            id: "data-backup",
            title: "Backup, restore and CSV export",
            summary: "What a backup contains, what a restore replaces, and the history export.",
            blocks: [
                .paragraph("Use the **File** menu to back up or restore Scroblytics data, or export your listening history. The command opens the Data Management window and starts the selected operation."),
                .heading("Scroblytics backup"),
                .paragraph("**File › Back Up Scroblytics Data…** writes one file (`.scroblyticsbackup`, named with the date) containing what **you created**. **File › Restore Backup…** reads one back."),
                .table(headers: ["Included", "Not included"], rows: [
                    ["Album edits (release-date overrides, custom images, match decisions and manual tracklists); editions you counted on their own, with their match decisions; track edits (duration, BPM and release-date overrides, custom images); artist and album images, as the actual image files; flagged tracks; saved queries and condition sets; liner notes; tool filter settings (including the Duplicate Scrobbles runs you marked as reviewed) and your Goals; Library Gaps acceptances; Loved Status Audit and Release Year Audit decisions; your weather home place and trips; Tag Management rules; your corrections of [where artists are from](help://artist-origin) (and the MusicBrainz artists you picked); your [name corrections](help://name-corrections) (capitalization and spacing of artist, album and track names); which albums you chose to count, or not count, as [compilations](help://concepts-identity); your [Unmatched Tracks](help://tool-unmatched-tracks) decisions; your [Auto-Updating Playlists](help://tool-auto-playlists) (what each is made from, not its tracks); your [Custom Icons](help://tool-custom-icons) and their rules; the light/dark theme; your [Overview](help://screen-overview) arrangement, if you changed it; the creation date, app version and Last.fm username", "Your scrobbles and the album/track/artist records themselves; loved tracks; tag, popularity, duration and release-date caches; automatically found artwork; your Last.fm credentials, shared secret, session key and Ask keys and settings; other preferences (date range, list or grid choices); pending milestone banners"],
                ]),
                .callout(.warning, "**Restore replaces** the covered data on this Mac: existing overrides, custom images, flagged tracks, saved queries, liner notes and tool filters are cleared before the backup is applied. Library Gaps acceptances, Loved Status Audit and Release Year Audit decisions, Tag rules, editions counted on their own, artist origin corrections, name corrections, compilation choices, Unmatched Tracks decisions, automatic playlists, custom icons, your weather places and your Overview arrangement are replaced only if the backup contains them (an older backup leaves yours alone). A summary is shown and you must confirm. Your listening history and Last.fm connection aren’t changed."),
                .paragraph("Listening history isn’t in a backup because it comes back by syncing from Last.fm; restore, then sync."),
                .paragraph("A backup contains your custom pictures as the actual image files, so if you have added many it can be large (hundreds of megabytes). Making one briefly uses a good deal of memory for the same reason."),
                .heading("Backup reminder"),
                .paragraph("Scroblytics remembers when you last made a backup. Once you have created something worth keeping, a line under the toolbar reminds you when your last backup is over a month old (or two weeks after you first created something, if you have never backed up). It never appears if you have created nothing yet. **Back Up Now** makes a backup, **Remind Me in a Week** hides it for a week, and **Turn Off Reminders** stops it (**Settings › General › Backup** turns it back on)."),
                .heading("Automatic backup (optional)"),
                .paragraph("In **Settings › General › Backup**, **Back up automatically every week** writes a dated backup file (`Scroblytics Automatic Backup …`) into a folder you choose. It is off until you turn it on and choose the folder."),
                .bullets([
                    "A new file is only written when something you created has changed since the newest backup in that folder, so a quiet month adds nothing. **Back Up Now** always writes one.",
                    "It keeps the newest three it made and deletes older ones of its own only; it never touches other files in the folder, including backups you saved yourself.",
                    "Each file is checked after it is written, and if it can’t be written (the folder is gone, the disk is full) the line under the toolbar and Settings say why.",
                    "Pick a folder that is itself backed up or on another disk, such as iCloud Drive or an external drive: a backup next to the database doesn’t help if the disk fails. Scroblytics writes the file and sends nothing anywhere.",
                    "Restore it like any backup: **File › Restore Backup…**.",
                ]),
                .heading("Safety copies before an update"),
                .paragraph("Before the first launch of a new version opens the database, Scroblytics saves a full copy of it, your listening history included, in `~/Library/Application Support/Scroblytics/Safety Copies`. It is checked table by table against the original, kept for two weeks (never fewer than the two newest), and listed in **Settings › General › Backup**, where you can show it in Finder or delete the copies. It exists so an update that goes wrong never leaves you with only a fresh import."),
                .bullets([
                    "To go back to a copy: quit Scroblytics, move `Scroblytics.store` (and its `-shm` and `-wal` files, if any) out of the way, and put the copy in its place named `Scroblytics.store`.",
                    "If there isn’t enough free disk space, no copy is made and the Activity log says so.",
                ]),
                .heading("Export history as CSV"),
                .paragraph("**Export History as CSV…** writes every synced play, oldest first, as a UTF-8 file with Windows-style line endings. Columns: `artist, album, track, played_at_utc, unix_timestamp, image_url`. The time is given both as an ISO-8601 UTC timestamp and as Unix seconds so spreadsheets don’t misread it. It contains no loved status, tags, durations, play counts, or any of your edits."),
            ]
        ),
        HelpArticle(
            id: "updating",
            title: "Updating Scroblytics",
            summary: "How the app tells you a newer version exists, and how to update.",
            blocks: [
                .paragraph("Scroblytics does not update itself. Once a day, when it starts, it asks GitHub (where new versions are published) whether a newer release exists. If one does, a strip under the toolbar says so: **Scroblytics 0.9.1 is available (you have 0.9.0).**"),
                .heading("What you can do"),
                .bullets([
                    "**View Release** opens the release page in your browser. Download the new disk image there, open it and drag Scroblytics to Applications, replacing the old copy. Your data stays where it is (see [Where your data lives](help://data-storage)); nothing is lost by replacing the app.",
                    "**Skip This Version** stops announcing that version. A newer one is still announced.",
                    "The **✕** hides the strip until the next launch.",
                    "**Scroblytics › Check for Updates…** (or **Settings › General › Updates › Check Now**) asks right away and always answers: up to date, a newer version, or why it couldn’t check.",
                ]),
                .heading("Turning it off"),
                .paragraph("Switch off **Check for updates automatically** in Settings › General › Updates. The app then never asks unless you choose Check for Updates…. [Offline mode](help://offline-mode) also stops the check."),
                .heading("What is sent"),
                .paragraph("The request goes to GitHub, like opening a web page: GitHub sees your IP address and the app’s name and version. Nothing about you or your listening is sent, and nothing is downloaded or installed by the app. See [What leaves your Mac](help://what-leaves-your-mac)."),
                .callout(.tip, "To check a download, compare its SHA-256 with the checksum file attached to the release: `shasum -a 256 Scroblytics-<version>.dmg`. The app is also signed and notarized by Apple, so macOS verifies it when you open it."),
            ]
        ),
    ])
}
