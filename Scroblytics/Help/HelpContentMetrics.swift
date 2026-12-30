import Foundation

extension HelpContent {
    static let metricsSection = HelpSection(id: "metrics", title: "Measures & definitions", articles: [
        HelpArticle(
            id: "metrics-plays-time",
            title: "Plays and time listened",
            summary: "The two measures behind the Metric switch, and where track lengths come from.",
            blocks: [
                .paragraph("**Scrobbles** (also called plays) counts listens. **Time listened** adds up how long you listened: for every track, its length multiplied by its plays, summed over whatever is being measured."),
                .heading("Where a track’s length comes from"),
                .steps([
                    "A length you entered yourself (Edit track duration, or imported from Apple Music) always wins.",
                    "Otherwise the length found on Deezer, cached once found. Deezer is the only source looked up automatically; it is searched five ways (exact artist and title, a looser form, with bracketed notes removed, with apostrophes spaced, and finally the album’s tracklist). A search result is used only when it is the same song: the same artist and the same title, apart from case, punctuation and edition notes such as “(Remastered)”. A broader search often returns the artist’s best-known song first, and that one is never taken for a song Deezer doesn’t have. Where Deezer has several recordings, the one on the album you played is used, then one with exactly the same title.",
                    "Where Deezer has nothing, the length in your Apple Music library, if you turned on [Apple Music library details](help://apple-music-details) (only for a song with the same artist and title: the copy on the album you play it under, or, when no album settles it, only if its copies agree to within 2 seconds). Those songs are never looked up on Deezer. If you switch on **Use Apple Music’s length instead of the online one** (Settings › Sync), your library’s length comes before Deezer’s wherever it has one.",
                    "If neither has anything, that “no match” is remembered and not retried. Add a length by hand, or use Missing Data › Import from Apple Music.",
                ]),
                .paragraph("Last.fm itself gives no track lengths, and MusicBrainz is never consulted for them. Apple Music is consulted only through Apple Music library details, or when you press Missing Data › Import from Apple Music."),
                .heading("Re-checking older lengths"),
                .paragraph("Earlier versions sometimes took another song’s length, often a long mix, which overstates Time listened. If your database holds lengths found back then, Missing Data › Duration › Tracks says how many and offers **Re-check**. It looks them up again in the background, the longest first; you can stop it and continue later, and it waits while you are offline."),
                .bullets([
                    "A song in your [Apple Music library details](help://apple-music-details) takes its length from there, without a lookup. Where you let Apple Music’s lengths come first, those songs are already right and aren’t counted.", "For the others, the recording on the album you played decides. If Deezer doesn’t have that one, an old length stays when any copy of the song has it, since a song can have a longer or shorter version.", "A length more than 10 seconds off is corrected; a smaller difference is left as it is.",
                    "A song that isn’t found this time keeps its old length.",
                    "Lengths you entered or imported are never touched.",
                    "**See Results** lists the corrected songs with both lengths, and the ones not found. Click a song to enter its length yourself.",
                ]),
                .heading("While lengths are still being found"),
                .bullets([
                    "**Top Charts and Overview** show a partial total that grows as lookups finish; a track whose length is unknown counts as zero for now.",
                    "**Query** treats **Time listened** as pending until every played track is resolved, so an incomplete total is never compared.",
                    "**Trends** leaves unresolved plays out and tells you how many are pending.",
                ]),
                .paragraph("Query’s **Album duration** adds up the lengths of every track on an album’s tracklist, played or not. Lengths of tracks you have never played are only looked up when you press **Resolve** there."),
                .paragraph("Aggregate time is written like `2d 4h 12m 9s`; one track’s length like `3:45` or `1:03:45`."),
                .callout(.note, "A track with no length found contributes 0 once it is “resolved as missing”, so a Time-listened total can still be understated. Missing Data lists those tracks so you can fill them in."),
            ]
        ),
        HelpArticle(
            id: "metrics-chart-columns",
            title: "Top Charts columns: This, Prev, Move, Peak",
            summary: "How ranks, previous ranks and movement are worked out.",
            blocks: [
                .paragraph("Top Charts ranks items by the chosen Metric within the selected date range. Ties are broken by artist name, then track name (for albums and artists, remaining ties go to whichever was scrobbled first)."),
                .table(headers: ["Column", "Meaning"], rows: [
                    ["**This**", "Current rank in the selected range."],
                    ["**Prev**", "Its rank in the comparison chart. The comparison ranks the whole comparison range, not just the visible rows. “–” means there is no comparison range."],
                    ["**Move**", "Places gained or lost: Prev minus This. Up and down arrows show the number of places. If the item wasn’t ranked in the comparison chart it shows a purple **Hot Shot Debut** (expanded table) or a green **New** (compact layout)."],
                    ["**Peak**", "The best rank it held at any point inside the selected range, found by re-ranking at checkpoints (below). Never worse than **This**. Computed only for the rows displayed."],
                    ["**Plays / Time / Full listens**", "The value the chart is ranked by, with a bar showing its share relative to the top row."],
                ]),
                .heading("How Peak is sampled"),
                .paragraph("The chart is rebuilt cumulatively from the start of the range at checkpoints: daily if the range is up to about 3 months, weekly up to about 2 years, monthly beyond. The spacing is never less than one sixtieth of the range, so there are at most about 60 checkpoints, and the last one is the end of the range. Peak is the best rank across them. A rank that was reached and lost between two checkpoints can be missed."),
                .heading("The comparison range"),
                .paragraph("See [Date range and comparison](help://concepts-metric-compare). The comparison keeps the selected range’s start and moves its end back by the comparison choice; it is not a same-length “previous period”."),
                .heading("Popularity diamond"),
                .paragraph("The diamond beside a row is [Popularity](help://metrics-popularity): teal for popular across your whole library, orange for popular within that artist’s own catalog."),
            ]
        ),
        HelpArticle(
            id: "metrics-hot-shot",
            title: "Hot Shot Debut",
            summary: "A label with three related meanings.",
            blocks: [
                .paragraph("“Hot Shot Debut” always means a track that has just arrived. The exact test depends on where you see it."),
                .table(headers: ["Where", "Test"], rows: [
                    ["Top Charts and Overview’s Most recent table, **Move** column", "The item has no rank in the comparison chart (it wasn’t on that chart at all). Shown as a purple badge."],
                    ["The Climb and the Overview Climbing card", "The track had no rank at the start of the window, and now ranks inside the Top N tier."],
                    ["Query field **Hot Shot Debut**", "No plays on or before the start of the window, and now in the top quarter of all tracks by plays."],
                ]),
            ]
        ),
        HelpArticle(
            id: "metrics-climb",
            title: "The Climb",
            summary: "Tracks that broke into your all-time Top N recently.",
            blocks: [
                .paragraph("The Climb finds tracks that have recently risen into your all-time “Top N” (100 up to 5,000) and were not there before."),
                .steps([
                    "The window is the Compare choice, snapped to the nearest of 30, 60, 90, 180 or 365 days. The Overview card is fixed at 90 days, Top 500, at least 5 plays.",
                    "Ranks are all-time play ranks, computed at 6 evenly spaced checkpoints from the window’s start to now, using only plays up to each checkpoint.",
                    "A track qualifies if its current rank is within Top N, it was outside Top N (or unranked) at the window’s start, and it has at least the **Minimum plays now** in the window.",
                    "Rows are ordered by how fast and how late the climb happened: gains in later segments count more, so accelerating climbs rank above early ones.",
                ]),
                .paragraph("**Just broke out** means most of the climb happened late in the window. A debut with no earlier rank is labelled **Hot Shot Debut**."),
                .paragraph("The **Places climbed**, **Rank N days ago** and **Climb score** fields in [Rank & momentum](help://fields-rank) expose the same numbers to Query."),
                .callout(.note, "The saved Query template “Climbing (Overview card)” uses exactly these conditions (Top 500, 90 days, 5 plays), so it lists the same tracks as the card. Its ranks are over the plays the query counts, so adding a period or a days/hours filter changes them."),
            ]
        ),
        HelpArticle(
            id: "metrics-fading",
            title: "Fading Favorites",
            summary: "Peak plays, fade ratio and rediscovery score.",
            blocks: [
                .paragraph("Fading Favorites finds tracks that were once played heavily and have gone quiet."),
                .definitions([
                    HelpDefinition(term: "Window", detail: "A length in days: 30, 60, 90, 180 or 365."),
                    HelpDefinition(term: "Peak plays", detail: "The most plays the track had in any stretch shorter than the window."),
                    HelpDefinition(term: "Recent plays", detail: "Plays in the trailing window ending now (or at the end of the range, for the Overview card)."),
                    HelpDefinition(term: "Fade ratio", detail: "Recent plays ÷ peak plays. 0 is silent; 1 is still at its peak."),
                    HelpDefinition(term: "Rediscovery score", detail: "Peak plays × (1 − fade ratio). A bigger past favorite that is quieter scores higher."),
                ]),
                .paragraph("A track qualifies when its peak is at least the **Minimum peak** (5 plays unless you change it) and its fade ratio is 25% or lower. The tool uses a 90-day window and the real current time. The **Overview card** is different: it uses your selected date range, snapped to the nearest allowed window, measures “now” as the end of that range, and ignores plays after it. The card shows 3 random picks from the qualifying tracks each time it loads."),
                .paragraph("Sorts: **Biggest peak**, **Steepest fade**, **Rediscovery score** (the card orders by score, then peak, then older last play)."),
            ]
        ),
        HelpArticle(
            id: "metrics-patterns",
            title: "Listening patterns",
            summary: "What Steady, Peaked and faded, In rotation and the other song labels mean.",
            blocks: [
                .paragraph("A listening pattern says how a song’s plays are spread over the time you have known it. It is worked out from **every play in your history**, so the page’s or query’s period doesn’t change it. It is shown on a [track’s page](help://screen-detail-pages), is a [Query field](help://fields-engagement) and has cards of its own for the [Overview](help://screen-overview)."),
                .paragraph("The **peak** is the song’s busiest 90 days. It counts as one from 8 plays. It **stands out** when the average 90 days outside it have at most 18% as many plays."),
                .table(headers: ["Label", "When"], rows: [
                    ["**Current obsession**", "At least 8 plays in the last 90 days, and at least half as many as at its peak. A song you’ve known for a year or more also needs a peak that stands out."],
                    ["**New favorite**", "First played in the last year, with a peak, but no longer a current obsession."],
                    ["**Peaked and faded**", "The peak stands out, ended at least 180 days ago, and the last year averaged at most 15% of it per 90 days."],
                    ["**Rediscovered**", "The peak stands out and began a year or more after the first play, and it hasn’t faded."],
                    ["**Steady**", "20 plays or more, with a play in at least half of the three-month stretches since the first one."],
                    ["**In rotation**", "5 to 19 plays that keep coming back: in at least 60% of the three-month stretches that many plays could have reached, the last of them within a year."],
                ]),
                .paragraph("The first row that fits is used. A song known for less than a year without a peak, one with fewer than 5 plays, or one that fits no row has no label."),
                .paragraph("**On Overview** there is a card with the number of songs in each pattern, and a card for each one that shows three of its songs; switch them on with **Customize**. The songs are drawn at random from the top of the group (half of it, but at least 30 songs and at most 150): those most played in the last 90 days for Current obsession, the newest finds for New favorite, the latest comebacks for Rediscovered, the biggest peaks for Peaked and faded, and the **most overdue** for Steady and In rotation. Overdue is the time since the last play measured against the song’s average gap between plays. Songs nearer the top come up more often, up to three times as likely, and the ones a card showed last sit out the next draw."),
                .callout(.note, "Your history starts with your first scrobble. A song you already loved by then can look as if it peaked in those first months."),
                .paragraph("The fields **Steadiness**, **Busiest 90 days’ share** and **Usual level** give the numbers to sort or filter by. “In rotation” is not the [Loyalty chart](help://metrics-distribution)’s Background group, which compares songs with each other within a period."),
            ]
        ),
        HelpArticle(
            id: "metrics-velocity",
            title: "Most Recent, Most Often",
            summary: "New discoveries that you play a lot.",
            blocks: [
                .paragraph("Tracks you first played within a window (30, 60, 90, 180 or 365 days; the Overview card uses 90) and have already played at least a minimum number of times (1, 3, 5, 10 or 20; the card uses 5)."),
                .paragraph("**Velocity** = plays ÷ days since the first play, with a minimum of one day so a track discovered today doesn’t divide by zero. Sort by Velocity or by Plays."),
            ]
        ),
        HelpArticle(
            id: "metrics-milestones",
            title: "Milestones",
            summary: "Play-count thresholds, the ETA and the Almost there list.",
            blocks: [
                .paragraph("A milestone is a play-count threshold for an artist, album, track, or your whole library: **100, 250, 500, 1,000, 2,500, 5,000, 10,000, 25,000, 50,000, 100,000**, then every 100,000."),
                .bullets([
                    "A count exactly on a threshold has reached it; the next milestone is the following threshold.",
                    "An achieved milestone is dated by the play that crossed it.",
                    "**ETA** = remaining plays × 30 ÷ plays in the last 30 days, rounded up. No ETA if you haven’t played it in the last 30 days.",
                    "The Milestones page lists Upcoming (up to 60 per category) and Achieved. It covers all of your history and ignores the date range.",
                    "**Almost there** on Overview lists items exactly one play from a milestone. The Overview Milestones card shows 3 random upcoming ones.",
                    "After each sync that adds plays, new milestones are found by comparing before and after; they appear as dismissible banners on Overview (up to 12 per sync).",
                ]),
                .paragraph("Albums and artists count by name as scrobbled (artist plus album, album-less scrobbles skipped), so edition variants are separate here."),
            ]
        ),
        HelpArticle(
            id: "metrics-streaks-heatmap",
            title: "Streaks, heatmaps and On This Day",
            summary: "The Overview listening strips and the date-based cards.",
            blocks: [
                .definitions([
                    HelpDefinition(term: "Current streak", detail: "Consecutive local calendar days with at least one scrobble, counted back from today — or from yesterday if you haven’t played anything yet today (today only breaks the streak when it ends). **Longest** is the longest run in your history. Both ignore the date range."),
                    HelpDefinition(term: "Last 24 hours", detail: "24 hourly cells over a rolling window ending now (not calendar aligned), each showing scrobbles in that hour. Independent of the date range."),
                    HelpDefinition(term: "Heatmap shading", detail: "168 cells (weekday × hour) in local time. Colour intensity has 8 levels spaced logarithmically between the smallest and largest non-zero counts; orange for hours 6 AM to 6 PM, blue otherwise."),
                    HelpDefinition(term: "On This Day", detail: "Tracks you played on today’s calendar date (same month and day) in previous years only, grouped by track, with the years listed. Ordered by plays, then number of years. The card shows 3 random picks; the Time Machine tool offers day, week and month versions and other filters. Plays from today are not shown as a year, but are still counted in the plays figure."),
                ]),
            ]
        ),
        HelpArticle(
            id: "metrics-turnover",
            title: "Album Turnover",
            summary: "What a completed cycle is, and how albums are matched to a tracklist.",
            blocks: [
                .paragraph("A **turnover cycle** is one full listen-through of an album: every track on its tracklist has been scrobbled at least once since the previous completion. The **rate** is the median number of days a cycle took; **N tracks to go** is how many tracks are unheard in the current cycle."),
                .heading("Full listens"),
                .paragraph("A turnover can build up over weeks. A **full listen** is the album played from start to finish in one sitting. It counts when:"),
                .bullets([
                    "every track on the album’s tracklist was played (a title listed twice, twice). The order doesn’t matter, and repeats are fine;",
                    "no pause between its tracks was longer than 30 minutes;",
                    "**nothing else was played in between**, not even one song. A bonus track, or a track from another edition of the same album, is part of the album and doesn’t interrupt it.",
                ]),
                .paragraph("Playing the album twice in a row is two full listens. Every full listen is also a turnover, so there are never more of them than full cycles. Albums with no real tracklist, or with fewer than four differently named tracks, have none. The same count shows in [Album Turnovers](help://tool-album-turnovers), on the album’s page, as a day’s **Whole album** mark on the [Timeline](help://screen-timeline) calendar, in [Query](help://query-basics) as **Full listens** and **Last full listen**, and as a ranking of albums in [Top Charts](help://screen-top-charts)."),
                .heading("Which tracklist is used"),
                .steps([
                    "A decision you saved with **Fix album match…** always wins (a Last.fm alternate, an Apple Music edition, a pasted list, or “use the tracks I’ve played”).",
                    "An edition you set apart with **Count this edition on its own** has its own decision, and with none it asks Last.fm for its exact title (edition words kept) instead of the plain release, so a 64-track anniversary edition is compared with its own 64-track list.",
                    "Otherwise the Last.fm tracklist for the album is looked up (and cached) and judged. It is **ambiguous** if the tracklist is more than twice or under 70% the length of the distinct tracks you’ve played, if you have scrobbled under 60% of its titles, or if either list is empty. Otherwise it is a confident match.",
                    "An ambiguous list is still used when it is the album asked for (same artist and album name, edition words aside) and **every track you have played is on it**, even after a single play. So a new album shows its whole tracklist at once, and a cycle means hearing all of it. Such a match counts as **Auto-matched**; its album page says it was matched automatically and offers **Confirm** and **Fix album match…**, because it could still be another edition than the one you play.",
                    "With no usable match (or a played track missing from an ambiguous list) the tracks you have actually played are used.",
                    "If Last.fm has **no tracklist** for an album (common just after a release), the app asks again once 3 days have passed, for as long as you have played the album within the last 30. It asks when you open the album’s page, and when turnover is worked out, such as after a sync. Any other saved tracklist is not asked about again.",
                ]),
                .heading("Details"),
                .bullets([
                    "A release with only **one song** has no turnover: no figures on its page, no place on Overview or in the tool, and nothing announced. That includes a single whose second track is a version of the same title that matching ignores, such as its instrumental.",
                    "Editions of one album are grouped (unless you count one on its own): names are normalized (bracketed edition, region and year words removed) and clustered when equal, when one is a whole-word part of the other that adds only edition words, or when they are very similar (about 72% by edit distance).",
                    "Duplicate titles on a tracklist count by occurrence. A deep cut you have never played stalls the cycle.",
                    "The tool evaluates the top 50, 100, 150, 200 or 250 albums by plays, or all. Compilations (Various Artists, Soundtrack…) are excluded unless you include them.",
                    "On Overview, “N turned over” counts albums whose most recent completion falls in the selected range.",
                ]),
            ]
        ),
        HelpArticle(
            id: "metrics-similar",
            title: "Similar Sounds and Reverb",
            summary: "How match scores are worked out and how the Overview card chooses.",
            blocks: [
                .heading("Match score"),
                .bullets([
                    "Seeds are artists, albums or tracks you choose (up to 10 in the tool). Track seeds ask Last.fm for similar tracks; artist and album seeds ask for similar artists, and every track of yours by a similar artist inherits that artist’s match. An album seed uses its artist, because Last.fm has no album-level similarity.",
                    "Only music already in your library is kept, matched by artist and title.",
                    "The **match score** is 0–100 (Last.fm’s match × 100, rounded); when several seeds surface a track, the best score wins, and it is attributed to that seed (“Because you like…”).",
                    "The seed track itself is left out. Results sort by score, then plays.",
                    "With **Include new music**, the tracks Last.fm names that you have never played are scored the same way (an artist seed’s best-known tracks count 15% less than their artist’s match) and placed among the results by that score.",
                ]),
                .heading("The Overview Similar Sounds card (Reverb)"),
                .steps([
                    "Seeds: up to 15 artists, the ones you played most in the last 14 days.",
                    "Candidates: library tracks Last.fm rates as similar, minus anything you played in those 14 days (if that leaves a list empty, the unfiltered list is used).",
                    "Weight: match × (1 + days since last played, up to 365, ÷ 365) × (1 + 0.25 × log₂(plays + 1)). Artist and album rows add up their tracks’ weights.",
                    "Each list keeps its top 10; the card draws one of them at random, weighted. The pool is computed once per sync, so reloading gives a different pick but not new data.",
                ]),
                .paragraph("[Rabbit Hole](help://tool-rabbit-hole) uses Last.fm’s similar tracks too, but adds more sources (similar artists, shared tags, what you play next) and picks three at each step."),
            ]
        ),
        HelpArticle(
            id: "metrics-distribution",
            title: "Long Tail, Loyalty and Discovery",
            summary: "The Trends and Overview charts about how your listening is spread.",
            blocks: [
                .heading("Long tail"),
                .paragraph("A histogram of how plays (or time, days since last played, or track length) are distributed across everything played, with bars on a log scale. **Concentration** is the share of total plays that your top N% of items account for (5, 10, 20, 25 or 50; default 10, rounding the count up). It also shows the mean, median, maximum and (in Trends) mode. The Overview card ranks artists only (using Top Charts grouping); in Trends the chart can also rank albums and tracks, using Query’s exact artist and album names."),
                .heading("Loyalty"),
                .paragraph("Each dot is an item: horizontal position is its plays in the period (log scale), vertical position is how spread out those plays were — first-to-last span, or active days, weeks or months. Only items with at least the **Minimum plays** (default 3) are shown. Dashed median lines split the chart into four groups:"),
                .table(headers: ["Group", "Plays", "Spread"], rows: [
                    ["**Lifers**", "At or above the median", "At or above the median"],
                    ["**Obsessions**", "At or above the median", "Below the median"],
                    ["**Background**", "Below the median", "At or above the median"],
                    ["**Passing interest**", "Below the median", "Below the median"],
                ]),
                .paragraph("With active days, weeks or months as the spread, “Background” is always empty, because those counts can’t exceed plays."),
                .heading("Discovery"),
                .paragraph("A track’s very first play in your whole history is “new”; every other play is a “repeat”. Counts are bucketed by time (days for ranges up to about 3 months, weeks up to about 2 years, otherwise months) and weighted by the Metric. Compare buckets are matched by position."),
            ]
        ),
        HelpArticle(
            id: "metrics-trends-other",
            title: "Rankings, Flow, Eras, Taste and Origins",
            summary: "How the remaining Trends charts are built.",
            blocks: [
                .heading("Rankings (bump chart)"),
                .paragraph("The period’s top 5 or 10 are ranked afresh inside each time bucket (weeks for ranges up to about 80 days, months up to about 4 years, otherwise years). An item outside that bucket’s top N, or unplayed, leaves a gap. Each line starts with the item’s picture in a circle ringed in the line’s colour (an artist’s picture, an album’s cover, a track’s own picture or else its artist’s), at the first period it appears in; the other points are plain dots, and so is every point of an item with no picture saved yet."),
                .heading("Listening flow"),
                .paragraph("A **session** is a run of plays where no gap exceeds the **Session gap** (3, 5, 15, 30, 60, 120 or 360 minutes; default 30). A **hand-off** is two consecutive plays of different artists (or different genres) inside one session; the same artist twice in a row isn’t counted. In genre mode a genre is the artist’s first community tag, and an untagged play breaks the chain. **Minimum hand-offs** hides rare pairs. In comparison mode, edges are shared, new or dropped."),
                .heading("Eras (decade river)"),
                .paragraph("Each play adds its weight to the band of its album’s (or track’s) release year: 1960s & earlier, then each decade through the 2020s. Plays whose release date is still being looked up are counted as pending and plays with no date as “no date”."),
                .heading("Where your music is from (origin map)"),
                .paragraph("Each artist you played in the period is placed by where [Artist origin](help://artist-origin) says they were born or formed, and their plays (or time listened, with the **Time listened** switch) are added to that place and to its country. **Countries** are shaded in five steps by their share of what you played, divided so one big country does not leave every other one the same pale colour. **Dots** are cities, sized by the square root of their plays so a place with four times the plays is twice as wide; two artists from one city are one dot. A dot big enough carries the picture of its **top artist** (the one you played most from that place), saved on this Mac or, when online, fetched like other artwork; a smaller dot, or an artist with no picture, stays a plain dot. A **dashed dot** stands at the middle of a state, region or country because the artist’s city is not in the map’s list of about 70,000 cities. Hover for the place, its plays and artists and its top three artists, each with their picture; click a dot or a country to open exactly those artists in Query, with their plays in the period. Under the map, the share of what you played that is **not on it** is split by reason (artists not looked up yet, artists MusicBrainz does not know, a place with no country), and with the dots it always adds up to everything you played. The **Show** menu keeps the map to your **top 10, 25, 50 or 100 artists** of the period (the most played, or most listened to with the Time listened switch; a tie goes to the name that sorts first) instead of all of them; the percentages and the not-on-the-map share are then of those artists’ listening, and a click on a dot still opens everyone from that place. Pinching zooms about the pointer, so what is under it stays under it; the plus and minus buttons zoom about the middle. You can zoom in far enough to pull apart dots that sit on top of each other in a big city, and past about 4× the dots get smaller again, so places that are close together pull apart as you go in. Where places overlap, the smaller one is drawn on top of the bigger one, and when you are zoomed in far every place on screen is named. The map and the lists ignore the comparison period. All the drawing uses data inside the app, so nothing is sent anywhere; credits are in [Where artists are from](help://artist-origin)."),
                .heading("Close to home"),
                .paragraph("Each play in the period is sorted by where its artist is from compared with **home**: the place you choose with the house button on the card (a city, a state or region and a country, typed by you; names only), or, until you choose one, the home place from Settings › Weather (a place saved there without a country gets its country, and its state or region when one is near, worked out from its coordinates on your Mac; if home has no country at all the chart asks for one rather than counting everything as elsewhere). **Your city** is the home city (in the same country, and the same region when both name one), **Rest of your region** is the home region but another city, **Rest of your country** is the home country but another region, **Elsewhere** is any other country, and **Origin not known** is an artist not looked up yet or unknown to MusicBrainz. Each bar is one week, month or year (the same steps as Rankings) and its layers add up to everything you played in it; the line under the chart gives the whole period, where “from State One” includes the city. Names are compared without regard to case, accents or “St.” and “Saint”. A click on a bar opens the artists from your home country that you played in that stretch. It ignores the comparison period."),
                .heading("Countries you’ve heard (passport)"),
                .paragraph("One **stamp** for every country you have heard an artist from, over your whole history whatever period is chosen: the date of the first play of any artist from there, which artist that was, and how many artists and plays you have from it since. The chips above show the **ladder** (1, 5, 10, 15, 20, 25, 30, 40, 50, 75 and 100 countries) with the month you reached each step and the country that made it so, counting countries by the date each was first heard. The note under the stamps says how many of the artists you have played have no known origin yet, because those could add countries. **First heard** orders the stamps by that date, **Most played** by plays; a click opens the country’s artists in Query, most played first. **Share** makes a picture of the stamps."),
                .heading("Taste"),
                .paragraph("The period’s top names, each track’s weight added to every name it has. The **source** switch above the bars chooses the names: **Tags** (community tags of the item, or its artist if none, plus your own), **Apple Music genre** (the genre Music holds for the song, the copy on the album you play it under; needs the optional Apple Music library details read in Settings › Sync, and only songs found in your library count, which the line under the bars says), or **Both** (a genre that is also a tag counts once for the song). Clicking a bar opens Query on exactly what the bar counted. The coverage line shows what share of plays have tags looked up (or a genre). The Overview **Top tags** card is different: it adds each artist’s plays to that artist’s own community tags only, ignores the Metric switch, and shows the top few."),
            ]
        ),
        HelpArticle(
            id: "metrics-popularity",
            title: "Popularity",
            summary: "The diamond, the Popular flag and the popularity score.",
            blocks: [
                .paragraph("Popularity compares an item with the rest of **your own library**, using public numbers from Last.fm and Deezer."),
                .table(headers: ["Kind", "Signals used"], rows: [
                    ["Artist", "Last.fm listeners, Deezer fans"],
                    ["Album", "Last.fm listeners, Last.fm plays, Deezer fans"],
                    ["Track", "Last.fm listeners, Last.fm plays, Deezer rank"],
                ]),
                .steps([
                    "For each signal, the item’s percentile is the fraction of your library’s items of that kind with an equal or smaller value.",
                    "The **popularity score** is the average of the available signals’ percentiles (0 to 1).",
                    "**Popular** means the score is at or above the 75th-percentile score of your library — the top quarter.",
                    "**Popular for this artist** applies the same test among only that artist’s albums or tracks, and needs at least 4 scored items.",
                ]),
                .paragraph("The **diamond** is teal when the item is popular across the library and orange when it is popular only within its artist; teal wins if both apply. Hover for the percentiles and raw numbers."),
                .paragraph("A **compilation** (a Various Artists row) uses the numbers of its artists' copies of the album, the most played artist first that has been looked up, in its diamond and in Query alike. It is no one artist's album, so it can only be popular across your library: never orange, and **Popular for this artist** has no value."),
                .callout(.note, "Percentiles are relative to what has been looked up so far. While the background lookup is still filling in (a first run can take around an hour for a large library), scores and the quartile cut-off shift. Records refresh when older than 30 days."),
            ]
        ),
        HelpArticle(
            id: "metrics-loved-library",
            title: "Loved tracks and Apple Music library status",
            summary: "What “loved”, “in library”, “removed” and “uncertain” mean.",
            blocks: [
                .heading("Loved"),
                .paragraph("A track is loved if it is on your Last.fm loved list as of the last sync, matched by artist and title (album ignored). Tracks not on the list are “not loved”, never unknown. The Loved Status Audit compares that list with your Apple Music Favorites and flags **only on Last.fm**, **only on Apple Music**, and **uncertain** (a near-spelling match it can’t confirm, never counted as a difference; you can answer “same track” or “different tracks” and the audit remembers). **Loved, no scrobbles** lists loves whose exact name no scrobble uses."),
                .heading("Library Gaps statuses"),
                .definitions([
                    HelpDefinition(term: "Present", detail: "In Music’s library as of the last “Check library”."),
                    HelpDefinition(term: "Unavailable", detail: "In the library, but every copy is greyed out as no longer available."),
                    HelpDefinition(term: "Removed", detail: "Seen in the library at an earlier check, and not now."),
                    HelpDefinition(term: "Never in library", detail: "Never found in the library."),
                    HelpDefinition(term: "Uncertain", detail: "Not found under this title, but a near match exists under a different spelling or credit. If it is really a different recording, **Confirm** it in Library Gaps and it becomes Never in library (or Removed)."),
                ]),
                .paragraph("Tracks are matched by artist plus a normalized title: case and punctuation are ignored, “&” is read as “and”, and feat. credits are removed. Whether edition notes (“remaster / version / edit / mix / mono / stereo”), instrumental or acoustic versions and explicit or clean labels also count as the same song is your choice in Settings › General › Song matching; see [How songs are matched](help://metrics-song-matching). With the default, a remaster and its original count as one track, and an instrumental is its own track. The “not in your Apple Music library” badge shows for Removed, Never and Unavailable tracks. A track you accept in Library Gaps doesn’t get it; an accepted Uncertain track counts as Never in library or Removed."),
            ]
        ),
        HelpArticle(
            id: "metrics-song-matching",
            title: "How songs are matched",
            summary: "When two titles count as the same song, and the Settings that decide it.",
            blocks: [
                .paragraph("Wherever Scroblytics compares a song from one place with a song from another (your scrobbles, your Apple Music library, your loves, a playlist), it matches the artist and a **normalized title**. Case, spacing and punctuation never matter, “&” is read as “and”, and a “feat.” credit is ignored, because those are the same recording written differently."),
                .heading("Three choices in Settings"),
                .paragraph("**Settings › General › Song matching** decides whether notes in a title make a different song:"),
                .definitions([
                    HelpDefinition(term: "Remasters and other edition notes", detail: "“Song (Remastered 2011)”, “Song - Mono”, “Song (Deluxe Edition)”, “Song (Bonus Track)”. **On** (the default): matched with “Song”. **Off**: each title is its own song, so a remaster in your library and the original you scrobbled are two songs."),
                    HelpDefinition(term: "Instrumental and acoustic versions", detail: "“Song (Instrumental)”, “Song (Acoustic Version)”. **Off** (the default): different songs, because they are different recordings. **On**: matched with “Song”."),
                    HelpDefinition(term: "Explicit and clean versions", detail: "“Song [Explicit]”, “Song (Clean)”. **On** (the default): matched with “Song”, because services add these labels to the same recording. **Off**: the explicit and the clean title are different songs."),
                ]),
                .paragraph("Turning edition notes off is for you if you would rather correct a title in Music or on Last.fm than have the app guess; the places where two spellings might be the same song then show as **Uncertain**, and you decide (**Same track** or **Different tracks** in the [Loved Status Audit](help://tool-loved-audit), **Confirm** in Library Gaps). Leaving it on is fine if you do not want that work."),
                .heading("What it changes"),
                .bullets([
                    "Library Gaps, the Loved Status Audit, Apple Music playlist export, Tag Management, track lengths, New Music, Release Year Audit and the “View in Apple Music” lookup all use this match. Library Gaps rebuilds its list at the next **Check library**.",
                    "Tag Management tags a Last.fm *title*. With instrumental versions kept apart, “Song (Instrumental)” in your playlist is never matched to the scrobbled “Song”, so the tag cannot land on the vocal version.",
                    "Comparing one album’s official tracklist with the titles you scrobbled for that album (album turnover, the album page’s track table, Fix album match) **always** ignores these notes, whatever the setting. The tracklist comes from another service that may spell a title with a note you never scrobbled, and an album you played through should still count as played through.",
                    "Last.fm itself identifies a song by artist and title, not by album. A love, a tag or a play count belongs to the title on every album that carries it, so a song on two albums is one song to Last.fm. Plays shown on an album page are counted for that album.",
                ]),
            ]
        ),
        HelpArticle(
            id: "metrics-missing-data",
            title: "Missing Data",
            summary: "What counts as missing for each field, and what “not yet checked” means.",
            blocks: [
                .table(headers: ["Field", "Missing means", "Not yet checked means"], rows: [
                    ["Release date (albums, tracks)", "Looked up and none found", "Not looked up yet"],
                    ["Images (artists, albums, tracks)", "No artwork resolves", "(no pending state)"],
                    ["Duration (tracks)", "Confirmed no match", "Length still being resolved"],
                    ["Tempo (tracks)", "Neither source has one (looked up again after about three months)", "Tempo still being looked up"],
                    ["Album match (albums)", "Uncertain or no match, not fixed by you", "Tracklist not looked up yet"],
                    ["Merged editions (albums)", "An edition name counted with its album that has 3 or more played tracks not on the album’s tracklist, not yet counted on its own or kept merged", "Tracklist not looked up yet"],
                    ["Artist origin (artists)", "MusicBrainz does not know the artist, or has no place for it, and you have not entered one", "Not looked up yet"],
                    ["Origin to review (artists)", "A best guess among artists that share the name, not yet checked on the artist page (**Looks Right** removes it)", "(no pending state)"],
                ]),
                .paragraph("**Resolve now** re-looks up only the items not yet checked. Items confirmed missing need a manual edit (or, for durations, **Import from Apple Music**). **Advanced** opens the equivalent Query, which can express only “confirmed missing”, so its count can be smaller."),
            ]
        ),
    ])
}
