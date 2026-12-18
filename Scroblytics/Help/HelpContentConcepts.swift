import Foundation

extension HelpContent {
    static let conceptsSection = HelpSection(id: "concepts", title: "Key concepts", articles: [
        HelpArticle(
            id: "concepts-identity",
            title: "Names, albums and artists",
            summary: "How the app decides two things are the same, and why screens can differ.",
            blocks: [
                .paragraph("A **scrobble** (a play) is one row from Last.fm: artist, album (possibly empty), track title and the time it was played. Everything else is built from those."),
                .heading("Artists"),
                .bullets([
                    "Artist names are compared ignoring capitalization and surrounding spaces, so “ARTIST” and “Artist” are one artist on every screen, including Overview, Milestones and the artist, album and track pages. Their plays are combined and the **most-played spelling** is shown (a tie goes to the later name alphabetically).",
                    "Punctuation, accents and “The” are significant: “The Artist” and “Artist” are different artists. (Sorting ignores a leading “The” so it files under A.)",
                    "A collaboration credit such as “A & B” is a different artist from “A”. For an artist’s **album** and **track** counts on a detail page, collaboration credits that name the artist are included.",
                ]),
                .heading("Albums"),
                .paragraph("Album identity depends on the screen:"),
                .table(headers: ["Where", "How albums are identified"], rows: [
                    ["**Top Charts, Library**", "By artist and album name, except that one album name credited to a main artist plus collaborators becomes a single row, and a **compilation** becomes one **Various Artists** row (see Compilations below). Overview's album cards and the chart race do the same. Editions credited to one artist (“Album” and “Album (Deluxe)”) stay separate rows."],
                    ["**Query, Trends, Timeline, Milestones, Overview totals, most Tools**", "By exact artist and album name as scrobbled. “Album” and “Album (Deluxe)” are separate. A compilation is one row per credited artist, except in **Query** and Trends' weather lists, where it is one album row under **Various Artists**, whatever capitalization or edition name each artist's plays carry (see Compilations below)."],
                    ["**Global Search**", "By artist and album name with capitalization ignored."],
                    ["**Collage and Chart Toppers**", "By artist and a normalized album name, which combines editions of one album by one artist (Deluxe, Remastered, Anniversary, Mono/Stereo, region tags and years are ignored). The combined album is shown under its plain name when you played it, else the edition you played most. An edition you count on its own (**Count this edition on its own** in Fix album match…) is its own row."],
                    ["**Album Turnover and Fix album match**", "Edition variants of one album are grouped by similar name (a compilation's by its exact name, edition words aside, since its plays are spread over many artists), and a decision you save applies to all variants, unless you choose **Count this edition on its own** in Fix album match… (an edition with extra discs or different tracks, such as an anniversary edition): it then has its own plays, tracklist and turnover. Editions counted together are shown under the plain name when you played it, else the edition you played most."],
                ]),
                .callout(.note, "Because of these differences an album’s play count can differ between screens, most often for compilations, collaborations and editions. Wherever editions are counted together (Collage, Chart Toppers, album turnover) the same two rules apply: an edition you chose to count on its own stays a separate album, and a combined album is shown under its plain name. Scrobbles with no album are skipped wherever albums are counted. Artist totals don’t have this problem: every screen combines an artist’s spellings (below)."),
                .heading("Compilations"),
                .paragraph("Last.fm keeps each play under the song's own artist and has no album artist, so a compilation arrives as several albums of the same name, one per contributing artist. On Top Charts, Library, Overview's album cards and the chart race an album name counts as one compilation under **Various Artists** when, in this order:"),
                .bullets([
                    "**You chose so.** Right-click an album and choose **Compilation**: **Always a Compilation**, **Never: File Under Each Artist**, or **Automatic**. The choice covers every edition name of the album and is part of your backups.",
                    "**Your Apple Music library says so** (only while [Apple Music library details](help://apple-music-details) are on, for an album the library holds with at least one of the artists you played it under). It is a compilation when its album artist is “Various Artists” or a soundtrack name, or when the album artist accounts for fewer than half of its songs and at least two other, unrelated artists are on it. So one artist's album with a few guest tracks stays that artist's, and two different albums that share a name stay apart. Music's own Compilation checkbox is not used, because Music also ticks it for one artist's best-of albums.",
                    "**Otherwise, your plays say so:** the name is credited to two or more artists unrelated to its most played one, in the selected date range.",
                ]),
                .paragraph("Choosing **Never** keeps an album with guests (“A” and “A feat. B”) together under its main artist; it only stops the Various Artists row. The menu's **Automatic** item says where the automatic answer comes from."),
                .paragraph("A compilation has **one album page**, under Various Artists, whichever of its artists you open it from. Its track table has an **Artist** column (or the artist under each title in a narrow window), and its listen-through counts every artist's songs: Last.fm is asked for the tracklist under “Various Artists”, and if that isn't the edition you play, **Fix album match…** works on a compilation like on any album. Album Turnover and the Overview count treat it as one album too (the Album Turnover tool lists compilations only when you include them), so no artist shows a few songs of it as an unfinished album of their own. Milestones, the Overview's Albums figure and top album, and the Timeline's top album of a week or month count it as one album as well, with every artist's plays together. Its picture is one you choose on its page; until you do, it shows one from its artists' copies of the album (a picture you chose for one of them first, then one that was found). That picture is the one shown wherever the compilation appears, an artist's “Appears on” list and the Overview included, and a song from it with no picture of its own shows it too. Its release date is the one Query shows: a date you set on its page first, then one you set on any of its artists' copies, then one that was looked up. On an artist's page the compilations the artist is on are listed under **Appears on**, with that artist's own plays, and **Various Artists** has a page listing every compilation ([Artist, album and track pages](help://screen-detail-pages)). **Search Library…** (⌘F) lists a compilation once, under Various Artists, and finds **Various Artists** itself as an artist."),
                .paragraph("In **Query**, an albums query shows a compilation as one row whose artist is **Various Artists**, with every artist's plays under every spelling and edition name of it, named by its most played spelling (as in Top Charts); whether an album is a compilation is decided over all your plays, so the period doesn't change it. Its release date and popularity come from its artists' copies, the most played first that has one. Its Apple Music details (date added, genre) count the album's songs Music files under Various Artists and those of every artist you played on it, on its album page as in Query. Its community tags are the compilation's own on Last.fm, else those of the first of its artists' copies of the album that has album tags, never one artist's genre tags, and its album page shows the same. Your own tags on it follow the same rule: the ones you put on the compilation, else on one of its artists' copies, never a tag you gave one of its artists. A condition such as “Artist is Artist A” on an albums query no longer finds the compilations Artist A is on; use “Artist is Various Artists” for those (a tracks query still lists every song under its own artist). A track's **Album's plays** and **Album's play rank** count the whole compilation. A [custom icon](help://tool-custom-icons) on albums marks that one row, and shows wherever the compilation is listed, under any of its spellings and in an artist's **Appears on** list."),
                .heading("Tracks"),
                .paragraph("A track is an artist plus a title. Loved, flagged and duration data are matched by artist and title **regardless of album**, so every album’s copy of a song shares them. Where the app compares tracks against your Apple Music library or tracklists, edition brackets, “feat.” credits and endings such as “– Remastered” are ignored."),
                .callout(.tip, "If a play counts under the wrong album, use **Fix album match…** (right-click the album art, or use its **…** button) or correct it on Last.fm and run a [Resync](help://sync-types)."),
            ]
        ),
        HelpArticle(
            id: "concepts-metric-compare",
            title: "Date range, comparison and Metric",
            summary: "The shared controls at the top of Overview, Top Charts and Library.",
            blocks: [
                .heading("Date range"),
                .paragraph("The **Period** menu sets the date range. The choice is remembered and shared by Overview, Top Charts and Library; Milestones and Timeline ignore it. The default is **Last 30 days**."),
                .table(headers: ["Choice", "Covers"], rows: [
                    ["All time", "From your oldest scrobble to now"],
                    ["Year to date / Month to date", "From the start of the year / month (local time) to now"],
                    ["Last 7 / 30 / 90 / 365 days", "The previous N × 24 hours up to now (not whole calendar days)"],
                    ["A calendar year", "January 1 00:00 to December 31 23:59:59, local time"],
                ]),
                .heading("Comparison (Prev and Move)"),
                .paragraph("The **Compare** menu says what to compare the current chart against: Yesterday, 7, 30, 90 or 365 days ago, or a custom date. It is **not** “the previous period of the same length”. The comparison chart keeps the range’s start and ends N days earlier, so it answers “what did the ranking look like N days ago?” A choice is offered only if N is smaller than the range’s length; if your current choice stops being valid after you change the period, the widest valid one is used. A custom date means the same start and an end at 23:59:59 of that day."),
                .paragraph("The percent change on Overview’s totals is (current − previous) ÷ previous × 100, rounded to a whole number. When the previous value is 0 it shows **New**. The change badge is hidden for Time listened."),
                .paragraph("**Trends** has its own, different comparison: previous period (the matching calendar span for a whole year or month-to-date, otherwise an equal-length stretch just before), the same period last year, or a custom period."),
                .heading("Metric"),
                .paragraph("**Scrobbles** counts plays; **Time listened** adds up track lengths. See [Plays and time listened](help://metrics-plays-time)."),
            ]
        ),
        HelpArticle(
            id: "concepts-time",
            title: "Dates, weeks and time zones",
            summary: "What counts as a “day” and when a week starts.",
            blocks: [
                .bullets([
                    "A play belongs to the **local calendar day** it happened in, using your Mac’s current time zone. Streaks, active days, heatmaps and “first/last played” comparisons all use it.",
                    "**Release dates** use UTC and are stored as “2019”, “2019-05” or “2019-05-17”. A year-only date counts as January 1, a month-only date as the 1st. Query’s **Release year** matches the year exactly even then.",
                    "**Weeks** start on the day you choose in **Settings › General › Dates › Week starts on**: Monday (the default), Sunday, or Friday (the day Last.fm’s own weeks start). The one setting applies everywhere: Timeline, Trends buckets and the rank bump chart, Overview sparklines, the **Active weeks** field, “this week” and “last week” in Query and Ask, Time Machine’s Week mode, and the release-week buckets in Collage and Chart Toppers. Changing it never alters your data; screens just regroup.",
                    "Heatmaps number weekdays from Sunday and the Trends grid displays rows Monday to Sunday, whatever the setting; **Day of week** and “certain days” filters name actual weekdays. **Seasons** are whole calendar months: in the northern hemisphere winter is December–February, spring March–May, summer June–August and autumn September–November, and in the southern hemisphere each is six months later. Choose yours in **Settings › General › Dates › Seasons**; it affects the **Season** field and the season chips in Query’s scope, never your data.",
                    "Time buckets in charts are chosen from the range’s length: days up to about 3 months, weeks up to about 2 years, months beyond (the rank bump chart uses weeks up to about 80 days and years beyond about 4).",
                ]),
            ]
        ),
        HelpArticle(
            id: "concepts-missing-pending",
            title: "Missing and pending values",
            summary: "Why some cells are empty, and what “is missing” and “has a value” match.",
            blocks: [
                .paragraph("Every value is one of three things:"),
                .definitions([
                    HelpDefinition(term: "A value", detail: "A number, text, date, yes/no or tag list."),
                    HelpDefinition(term: "No value (missing)", detail: "Known to have none: it has no plays in the range, the lookup found nothing, or the field doesn’t apply."),
                    HelpDefinition(term: "Pending", detail: "A background lookup (tags, track length, release date, popularity, album tracklist) hasn’t finished for it yet."),
                ]),
                .heading("How conditions treat them"),
                .bullets([
                    "**has a value** matches only real values. **is missing** matches only “no value”. A pending cell matches neither.",
                    "Every other operator, including negations like “≠” and “does not contain”, is false for a cell with no value or pending. “Not equal to 5” does not match an empty cell; use “is missing” for that.",
                    "**Tags are the exception**: no tags counts as an empty list, so “is none of [rock]” includes untagged items. A pending tag cell still matches nothing.",
                    "When a result has pending cells the header says “N still resolving”, with a **Resolve** button that starts only the lookups that query needs.",
                    "Sorting always puts rows with no value last, in either direction.",
                ]),
            ]
        ),
    ])
}
