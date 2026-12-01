import Foundation
import SwiftData

/// What the Overview's cards about your library (as against your latest listening) show. Only the cards on the page are worked out, from
/// what is already saved on this Mac: nothing is looked up and nothing is sent.
struct OverviewLibraryCards: Sendable {
    /// "Where Your Music Is From": the same working as the map in Trends, for the page's period and Metric.
    var originMap: OriginMapResult?
    var passport: CountryPassportResult?
    var anniversaries: [ReleaseAnniversary] = []
    var newInLibrary: [NewLibraryAlbum] = []
    /// When the Apple Music library was read; nil when it never has been.
    var libraryReadAt: Date?

    static func wanted(_ needs: OverviewNeeds) -> Bool {
        needs.card(.whereFrom) || needs.card(.passport) || needs.card(.releaseAnniversaries) || needs.card(.newInLibrary)
    }

    /// `scrobbles` carry canonical artist names and are sorted by time.
    static func compute(
        needs: OverviewNeeds, container: ModelContainer, scrobbles: [ScrobbleSnapshot], range: DateRange, metric: TopChartsMetric,
        imageLookup: [String: String], now: Date = Date()
    ) -> OverviewLibraryCards {
        var cards = OverviewLibraryCards()
        guard wanted(needs) else { return cards }
        let context = ModelContext(container)
        if needs.card(.whereFrom) || needs.card(.passport) {
            let origins = QueryOriginSnapshot.load(context: context)
            if needs.card(.whereFrom) {
                cards.originMap = OriginMapEngine.compute(
                    scrobbles: scrobbles, origins: origins, durations: metric == .timeListened ? DurationEngine.loadSnapshot(context: context) : .empty,
                    range: range, metric: metric == .timeListened ? .timeListened : .plays, places: .bundled
                )
            }
            if needs.card(.passport) { cards.passport = CountryPassportEngine.compute(scrobbles: scrobbles, origins: origins) }
        }
        if needs.card(.releaseAnniversaries) {
            cards.anniversaries = ReleaseAnniversaryEngine.compute(scrobbles: scrobbles, releaseDates: ReleaseDateEngine.loadSnapshot(context: context), now: now)
                .map { entry in
                    var entry = entry
                    entry.imageURL = artwork(artist: entry.artist, album: entry.album, scrobbles: scrobbles, lookup: imageLookup)
                    return entry
                }
        }
        if needs.card(.newInLibrary), let file = AppleMusicDetailsStorage.load() {
            cards.libraryReadAt = file.readAt
            cards.newInLibrary = NewInLibraryEngine.compute(rows: file.rows, scrobbles: scrobbles, now: now)
                .map { entry in
                    var entry = entry
                    entry.imageURL = artwork(artist: entry.artist, album: entry.album, scrobbles: scrobbles, lookup: imageLookup)
                    return entry
                }
        }
        return cards
    }

    /// The album's picture as other screens choose it, falling back to the one its latest play carries.
    private static func artwork(artist: String, album: String, scrobbles: [ScrobbleSnapshot], lookup: [String: String]) -> String? {
        let fallback = scrobbles.last { $0.albumName == album && $0.artistName == artist && $0.imageURL?.isEmpty == false }?.imageURL
        return ImageResolutionEngine.effectiveImageURL(
            for: ImageTarget(kind: .album, artist: artist, album: album, track: nil), lookup: lookup, fallbackURL: fallback
        )
    }
}

/// An album you play whose release date falls in the current week.
struct ReleaseAnniversary: Identifiable, Equatable, Sendable {
    let artist: String
    let album: String
    /// Whole years since it came out, on that day of this week.
    let years: Int
    /// The day of this week it falls on.
    let day: Date
    let isToday: Bool
    let plays: Int
    var imageURL: String?
    var id: String { "\(artist)\u{241F}\(album)" }
}

enum ReleaseAnniversaryEngine {
    /// An album counts once you have played it this many times, so a single stray play doesn't make the list.
    static let minimumPlays = 3

    /// The albums played at least `minimumPlays` times that came out in this week (the week as the app counts it) of an earlier year, most
    /// played first. Only a date known to the day counts, and 1 January doesn't: sources often use it when only the year is known.
    /// Editions of one album count as one, shown as the spelling you play most.
    static func compute(
        scrobbles: [ScrobbleSnapshot], releaseDates: ReleaseDateEngine.Snapshot, now: Date, calendar: Calendar = AppCalendars.listening,
        minimumPlays: Int = minimumPlays
    ) -> [ReleaseAnniversary] {
        // "MM-DD" → the day of this week it is celebrated on.
        var week: [String: Date] = [:]
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        var day = interval.start
        while day < interval.end {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            if let month = parts.month, let dayOfMonth = parts.day, let year = parts.year {
                week[String(format: "%02d-%02d", month, dayOfMonth)] = day
                // Outside leap years, an album of 29 February is celebrated on the 28th.
                if month == 2, dayOfMonth == 28, !isLeap(year) { week["02-29"] = day }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        var results: [ReleaseAnniversary] = []
        for group in AlbumPlays.group(scrobbles) where group.plays >= minimumPlays {
            guard let date = releaseDates.albumResolution(artist: group.artist, album: group.album).date,
                  date.count == 10, !date.hasSuffix("-01-01"), let released = Int(date.prefix(4)),
                  let celebrated = week[String(date.suffix(5))] else { continue }
            let years = calendar.component(.year, from: celebrated) - released
            guard years > 0 else { continue }
            results.append(ReleaseAnniversary(
                artist: group.artist, album: group.album, years: years, day: celebrated,
                isToday: calendar.isDate(celebrated, inSameDayAs: now), plays: group.plays
            ))
        }
        return results.sorted { ($0.plays, $1.artist, $1.album) > ($1.plays, $0.artist, $0.album) }
    }

    private static func isLeap(_ year: Int) -> Bool { year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) }
}

/// Plays per album over the history, editions of one album together under the spelling played most.
private enum AlbumPlays {
    struct Group {
        var artist: String
        var album: String
        var plays: Int
    }

    static func group(_ scrobbles: [ScrobbleSnapshot]) -> [Group] {
        // Each distinct pair first, so a name is normalized once and not once per play.
        var spellings: [String: Group] = [:]
        for play in scrobbles where !play.albumName.isEmpty && !play.artistName.isEmpty {
            let key = play.artistName + "\u{0}" + play.albumName
            if spellings[key] == nil { spellings[key] = Group(artist: play.artistName, album: play.albumName, plays: 0) }
            spellings[key]?.plays += 1
        }
        var albums: [String: (total: Int, top: Group)] = [:]
        for spelling in spellings.values {
            let key = TextNormalization.artistIdentityKey(spelling.artist) + "\u{241F}" + AppleMusicDetailsIndex.albumKey(spelling.album)
            guard var found = albums[key] else {
                albums[key] = (spelling.plays, spelling)
                continue
            }
            found.total += spelling.plays
            if (spelling.plays, found.top.album) > (found.top.plays, spelling.album) { found.top = spelling }
            albums[key] = found
        }
        return albums.values.map { Group(artist: $0.top.artist, album: $0.top.album, plays: $0.total) }
    }
}

/// An album lately added to the Apple Music library that has hardly been played.
struct NewLibraryAlbum: Identifiable, Equatable, Sendable {
    let artist: String
    let album: String
    /// When the first of its songs was added.
    let added: Date
    let songs: Int
    let plays: Int
    var imageURL: String?
    var id: String { "\(artist)\u{241F}\(album)" }
}

enum NewInLibraryEngine {
    static let days = 90
    static let maximumPlays = 2
    /// Fewer songs than this is a single or a stray song rather than an album.
    static let minimumSongs = 3

    /// Albums first added within the last `days` days, with at least `minimumSongs` songs in the library and at most `maximumPlays` plays in
    /// the whole history, newest first. An album is its album artist and name; plays under the album artist or any of its songs' artists count.
    static func compute(rows: [AppleMusicDetailRow], scrobbles: [ScrobbleSnapshot], now: Date, calendar: Calendar = AppCalendars.listening) -> [NewLibraryAlbum] {
        guard let cutoff = calendar.date(byAdding: .day, value: -days, to: now) else { return [] }

        struct Album {
            var artist: String
            var title: String
            var added: Date?
            var songs: Set<String> = []
            var owners: Set<String> = []
        }
        var albums: [String: Album] = [:]
        for row in rows where !row.album.isEmpty && !row.title.isEmpty {
            let artist = row.albumArtist.isEmpty ? row.artist : row.albumArtist
            let albumKey = AppleMusicDetailsIndex.albumKey(row.album)
            let key = AppleMusicDetailsIndex.plain(artist) + "\u{241F}" + albumKey
            var album = albums[key] ?? Album(artist: artist, title: row.album)
            if let added = row.dateAdded { album.added = min(added, album.added ?? added) }
            album.songs.insert(AppleMusicDetailsIndex.plain(row.title))
            album.owners.formUnion([AppleMusicDetailsIndex.plain(artist), AppleMusicDetailsIndex.plain(row.artist)])
            albums[key] = album
        }
        let recent = albums.filter { _, album in
            guard let added = album.added else { return false }
            return added >= cutoff && added <= now && album.songs.count >= minimumSongs
        }
        guard !recent.isEmpty else { return [] }

        var spellings: [String: (artist: String, album: String, plays: Int)] = [:]
        for play in scrobbles where !play.albumName.isEmpty {
            let key = play.artistName + "\u{0}" + play.albumName
            if spellings[key] == nil { spellings[key] = (play.artistName, play.albumName, 0) }
            spellings[key]?.plays += 1
        }
        var played: [String: Int] = [:]
        for spelling in spellings.values {
            played[AppleMusicDetailsIndex.plain(spelling.artist) + "\u{241F}" + AppleMusicDetailsIndex.albumKey(spelling.album), default: 0] += spelling.plays
        }

        var results: [NewLibraryAlbum] = []
        for (key, album) in recent {
            guard let added = album.added, let separator = key.firstIndex(of: "\u{241F}") else { continue }
            let albumKey = String(key[key.index(after: separator)...])
            let plays = album.owners.reduce(0) { $0 + (played[$1 + "\u{241F}" + albumKey] ?? 0) }
            guard plays <= maximumPlays else { continue }
            results.append(NewLibraryAlbum(artist: album.artist, album: album.title, added: added, songs: album.songs.count, plays: plays))
        }
        return results.sorted { ($0.added, $1.artist, $1.album) > ($1.added, $0.artist, $0.album) }
    }
}
