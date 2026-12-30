import Foundation

extension HelpContent {
    static let fieldsSection = HelpSection(id: "fields", title: "Field reference", articles: [
        HelpArticle(
            id: "fields-overview",
            title: "How to read the field reference",
            summary: "What “period”, “date scope”, “now”, “no value” and “pending” mean in every field definition.",
            blocks: [
                .paragraph("Fields are the things you can show as a column, filter on or sort by in [Query](help://query-basics), ask for in [Ask](help://ask), and that the Tools are built from. Each entry below gives what it applies to, its type, and exactly how its value is worked out."),
                .definitions([
                    HelpDefinition(term: "Applies to", detail: "Artist, Album, Track or Scrobble (a single play). A field is offered only for the kinds it makes sense for."),
                    HelpDefinition(term: "Period", detail: "The query’s own date range (“Only count plays in a period”). With none set, every play counts. Most volume and recency fields count only plays inside it."),
                    HelpDefinition(term: "Date scope", detail: "A date range one column carries for itself (for example “plays this month” next to “plays last month”). It ignores the query’s period and its “certain days or hours” filter, and reads the whole library inside its own range."),
                    HelpDefinition(term: "Baseline", detail: "The second range a comparison field measures its scope against. The default is the last 30 days against the same 30 days a year earlier."),
                    HelpDefinition(term: "Now", detail: "The query’s “as of” moment, normally the moment you run it. “Days since…” and “last N days” are measured from it."),
                    HelpDefinition(term: "No value / pending", detail: "See [Missing and pending](help://concepts-missing-pending). A field that is “filled in by a background lookup” can be pending."),
                    HelpDefinition(term: "Settings", detail: "Some fields have a setting that changes what they compute (for example the window length for Peak plays). Different settings are different values."),
                ]),
                .callout(.note, "Percentage-style fields (Fade ratio, Popularity, the loved ratios) are shown as percentages but their values are fractions from 0 to 1: type 0.25 for 25%. Duration and Album duration are typed in minutes and Time listened in hours."),
            ]
        ),
        HelpArticle(id: "fields-name", title: "Name", summary: "The names that identify an item.",
                    blocks: [.fieldGroup(.identity)]),
        HelpArticle(id: "fields-scrobble", title: "Scrobble", summary: "The time, place and sequence of a single play, for a query that finds scrobbles.",
                    blocks: [
                        .paragraph("These fields describe one play: when it happened, where you were, how long after the play before it, which time you have played the track, and the listening session it belongs to (a run of plays each started within a set number of minutes of the one before; the gap is a setting on each session field, 30 minutes to begin with). A query that finds **Scrobbles** also offers the fields of the track, album and artist the play is of, in their own groups under the names **Track · …**, **Album · …** and **Artist · …**. Each is that item’s own field (see its definition in the group it belongs to), computed over the same plays and handed to every play of the item."),
                        .fieldGroup(.scrobble),
                    ]),
        HelpArticle(id: "fields-session", title: "Session", summary: "What a listening session was: its length, plays, artists, when and where it began.",
                    blocks: [
                        .paragraph("These fields describe a whole listening session, for a query that finds **Sessions** (each row is one session). A session is a run of plays each started within the query’s gap of the one before (30 minutes to begin with, set under Scope & limit). A period or a play filter picks sessions by where they started: a session counts when its first play is among the plays the query keeps, and is then measured whole."),
                        .fieldGroup(.session),
                    ]),
        HelpArticle(id: "fields-flags", title: "Flags", summary: "Yes/no facts: loved, popular, flagged, in your Apple Music library, missing artwork…",
                    blocks: [.fieldGroup(.flags)]),
        HelpArticle(id: "fields-tags", title: "Tags", summary: "Last.fm community tags and your own tags.",
                    blocks: [.fieldGroup(.tags)]),
        HelpArticle(id: "fields-volume", title: "Volume", summary: "Play counts, active days/weeks/months and milestones.",
                    blocks: [.fieldGroup(.volume)]),
        HelpArticle(id: "fields-rank", title: "Rank & momentum", summary: "Rank by plays, change against another period, and climbing.",
                    blocks: [.fieldGroup(.ranking)]),
        HelpArticle(id: "fields-engagement", title: "Engagement pattern", summary: "How a song’s plays are spread over time, and how completely you cycle through an album.",
                    blocks: [.fieldGroup(.engagement)]),
        HelpArticle(id: "fields-recency", title: "Recency", summary: "When you first and last played something, and how far apart.",
                    blocks: [.fieldGroup(.recency)]),
        HelpArticle(id: "fields-sentiment", title: "Sentiment", summary: "Fading favorites and loved ratios.",
                    blocks: [.fieldGroup(.sentiment)]),
        HelpArticle(id: "fields-dates", title: "Dates", summary: "First/last played and release dates.",
                    blocks: [.fieldGroup(.dates)]),
        HelpArticle(id: "fields-context", title: "Context", summary: "When in the day and week an item is played; size of an artist’s catalog.",
                    blocks: [.fieldGroup(.context)]),
        HelpArticle(id: "fields-duration", title: "Duration", summary: "Track length, album length and time listened.",
                    blocks: [.fieldGroup(.duration)]),
        HelpArticle(id: "fields-tempo", title: "Tempo", summary: "Beats per minute, tempo range, source, time signature and key.",
                    blocks: [.fieldGroup(.tempo)]),
        HelpArticle(id: "fields-album", title: "Album metadata", summary: "How an album matched Last.fm.",
                    blocks: [.fieldGroup(.metadata)]),
        HelpArticle(id: "fields-apple-music", title: "Apple Music", summary: "When a song was added to your library, and its genre.",
                    blocks: [
                        .paragraph("These fields come from the saved read of your Music library, so they work while Music is closed, and have no value until it has been read. See [Apple Music library details](help://apple-music-details). Tempo from the same read appears in the [Tempo](help://fields-tempo) fields."),
                        .fieldGroup(.appleMusic),
                    ]),
        HelpArticle(id: "fields-origin", title: "Origin", summary: "Where an artist is from: city, state or region and country.",
                    blocks: [
                        .paragraph("These fields say where the artist was born (a person) or formed (a group), from MusicBrainz or as you corrected it on the artist page. An album or track takes its artist’s place. They answer from what has been looked up on this Mac and are empty for an artist that has not been looked up yet; in Query, **Resolve** asks for the artists your results are waiting on."),
                        .fieldGroup(.origin),
                    ]),
        HelpArticle(id: "fields-similar", title: "Similar sounds", summary: "Match score fields, available only for Similar Sounds results.",
                    blocks: [
                        .paragraph("These two fields only mean something for a generated pool of similar music, so they appear in the [Similar Sounds](help://tool-similar-sounds) refinement conditions and not in the Query tab’s pickers."),
                        .fieldGroup(.similarity),
                    ]),
    ])
}
