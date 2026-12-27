import Foundation
import SwiftData

/// What the Overview's cards about your library (as against your latest listening) show. Only the cards on the page are worked out, from
/// what is already saved on this Mac: nothing is looked up and nothing is sent.
struct OverviewLibraryCards: Sendable {
    /// "Where Your Music Is From": the same working as the map in Trends, for the page's period and Metric.
    var originMap: OriginMapResult?
    var passport: CountryPassportResult?
    /// The few of this week's anniversaries the card shows, drawn at random each time the page is computed.
    var anniversaries: [ReleaseAnniversary] = []
    /// How many there are this week in all.
    var anniversaryCount = 0
    var newInLibrary: [NewLibraryAlbum] = []
    /// When the Apple Music library was read; nil when it never has been.
    var libraryReadAt: Date?
    var patterns = OverviewPatternCards()

    static func wanted(_ needs: OverviewNeeds) -> Bool {
        needs.card(.whereFrom) || needs.card(.passport) || needs.card(.releaseAnniversaries) || needs.card(.newInLibrary)
            || OverviewPatternCards.wanted(needs)
    }

    /// `scrobbles` carry canonical artist names and are sorted by time.
    static func compute(
        needs: OverviewNeeds, container: ModelContainer, scrobbles: [ScrobbleSnapshot], range: DateRange, metric: TopChartsMetric,
        imageLookup: [String: String], lastPatternPicks: [String: [String]] = [:], now: Date = Date()
    ) -> OverviewLibraryCards {
        var cards = OverviewLibraryCards()
        guard wanted(needs) else { return cards }
        if OverviewPatternCards.wanted(needs) {
            cards.patterns = OverviewPatternCards.compute(needs: needs, scrobbles: scrobbles, imageLookup: imageLookup, lastShown: lastPatternPicks, now: now)
        }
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
            let thisWeek = ReleaseAnniversaryEngine.compute(scrobbles: scrobbles, releaseDates: ReleaseDateEngine.loadSnapshot(context: context), now: now)
            cards.anniversaryCount = thisWeek.count
            cards.anniversaries = OverviewArtwork.filling(ReleaseAnniversaryEngine.sample(thisWeek), scrobbles: scrobbles, lookup: imageLookup)
        }
        if needs.card(.newInLibrary), let file = AppleMusicDetailsStorage.load() {
            cards.libraryReadAt = file.readAt
            cards.newInLibrary = OverviewArtwork.filling(
                NewInLibraryEngine.compute(rows: file.rows, scrobbles: scrobbles, now: now), scrobbles: scrobbles, lookup: imageLookup
            )
        }
        return cards
    }
}

/// An entry that is about one album and can carry its picture.
protocol AlbumPictured {
    /// The names the picture is filed under.
    var pictureArtist: String { get }
    var pictureAlbum: String { get }
    var imageURL: String? { get set }
}

extension ReleaseAnniversary: AlbumPictured {
    var pictureArtist: String { pictureCredit ?? artist }
    var pictureAlbum: String { album }
}

extension NewLibraryAlbum: AlbumPictured {
    var pictureArtist: String { played?.artist ?? artist }
    var pictureAlbum: String { played?.album ?? album }
}

enum OverviewArtwork {
    /// Each entry with its album's picture as other screens choose it, falling back to the one its latest play carries.
    static func filling<Entry: AlbumPictured>(_ entries: [Entry], scrobbles: [ScrobbleSnapshot], lookup: [String: String]) -> [Entry] {
        guard !entries.isEmpty else { return [] }
        func key(_ artist: String, _ album: String) -> String { artist + "\u{0}" + album }
        let wanted = Set(entries.map { key($0.pictureArtist, $0.pictureAlbum) })
        var fallbacks: [String: String] = [:]
        // One pass over the history, oldest first, so the latest play's picture is the one left.
        for play in scrobbles {
            guard let url = play.imageURL, !url.isEmpty else { continue }
            let found = key(play.artistName, play.albumName)
            if wanted.contains(found) { fallbacks[found] = url }
        }
        return entries.map { entry in
            var entry = entry
            entry.imageURL = ImageResolutionEngine.effectiveImageURL(
                for: ImageTarget(kind: .album, artist: entry.pictureArtist, album: entry.pictureAlbum, track: nil),
                lookup: lookup, fallbackURL: fallbacks[key(entry.pictureArtist, entry.pictureAlbum)]
            )
            return entry
        }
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
    /// The release date as known, "1996-03-02".
    var released: String = ""
    /// For a various-artists album, the artist whose copy the picture is taken from (the most played).
    var pictureCredit: String?
    var id: String { "\(artist)\u{241F}\(album)\u{241F}\(released)" }
}

/// The stretch of the calendar the Release Anniversaries tool looks at.
enum ReleaseAnniversarySpan: String, CaseIterable, Codable, Identifiable, Sendable {
    case week, month
    var id: String { rawValue }
    var label: String { self == .week ? "Week" : "Month" }
    var component: Calendar.Component { self == .week ? .weekOfYear : .month }
}

/// How the Release Anniversaries tool orders its list.
enum ReleaseAnniversarySort: String, CaseIterable, Codable, Identifiable, Sendable {
    case plays, years, day
    var id: String { rawValue }
    var label: String {
        switch self {
        case .plays: "Most played"
        case .years: "Oldest"
        case .day: "By day"
        }
    }
}

enum ReleaseAnniversaryEngine {
    /// An album counts once you have played it this many times, so a single stray play doesn't make the list.
    static let minimumPlays = 3

    /// Three of `entries` drawn at random, kept in the order they came in (the card draws again each time Overview is computed).
    static func sample(_ entries: [ReleaseAnniversary]) -> [ReleaseAnniversary] {
        OverviewRandomSample.pickThree(from: Array(entries.indices)).sorted().map { entries[$0] }
    }

    static func sorted(_ entries: [ReleaseAnniversary], by sort: ReleaseAnniversarySort) -> [ReleaseAnniversary] {
        // The list arrives most played first, which breaks the ties of the other two orders.
        entries.enumerated().sorted { a, b in
            switch sort {
            case .plays: (b.element.plays, a.offset) < (a.element.plays, b.offset)
            case .years: (b.element.years, a.offset) < (a.element.years, b.offset)
            case .day: (a.element.day, a.offset) < (b.element.day, b.offset)
            }
        }.map(\.element)
    }

    /// The albums played at least `minimumPlays` times that came out in the week (as the app counts it) or the month of an earlier year, most
    /// played first. Only a date known to the day counts, and 1 January doesn't: sources often use it when only the year is known.
    /// Editions of one album count as one, shown as the spelling you play most, and an album played under several artists is one entry (see
    /// `combined`).
    /// `now` picks the week or month; `today` is the day marked as today (the same unless another one is being looked at).
    static func compute(
        scrobbles: [ScrobbleSnapshot], releaseDates: ReleaseDateEngine.Snapshot, now: Date, calendar: Calendar = AppCalendars.listening,
        minimumPlays: Int = minimumPlays, today: Date? = nil, span: ReleaseAnniversarySpan = .week
    ) -> [ReleaseAnniversary] {
        // "MM-DD" → the day of this week or month it is celebrated on.
        var days: [String: Date] = [:]
        guard let interval = calendar.dateInterval(of: span.component, for: now) else { return [] }
        var day = interval.start
        while day < interval.end {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            if let month = parts.month, let dayOfMonth = parts.day, let year = parts.year {
                days[String(format: "%02d-%02d", month, dayOfMonth)] = day
                // Outside leap years, an album of 29 February is celebrated on the 28th.
                if month == 2, dayOfMonth == 28, !isLeap(year) { days["02-29"] = day }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        var results: [ReleaseAnniversary] = []
        let compilations = QueryCompilationIndex.index(for: scrobbles)
        for album in combined(AlbumPlays.group(scrobbles), releaseDates: releaseDates, compilations: compilations, minimumPlays: minimumPlays) {
            guard !album.date.hasSuffix("-01-01"), let released = Int(album.date.prefix(4)),
                  let celebrated = days[String(album.date.suffix(5))] else { continue }
            let years = calendar.component(.year, from: celebrated) - released
            guard years > 0 else { continue }
            results.append(ReleaseAnniversary(
                artist: album.artist, album: album.album, years: years, day: celebrated,
                isToday: calendar.isDate(celebrated, inSameDayAs: today ?? now), plays: album.plays, released: album.date,
                pictureCredit: album.pictureCredit
            ))
        }
        return results.sorted { ($0.plays, $1.artist, $1.album) > ($1.plays, $0.artist, $0.album) }
    }

    /// The artists of a various-artists album may be given release dates a few days apart; further apart than this, they are taken for
    /// different albums that happen to share a name.
    static let compilationDateSpreadDays = 14

    private struct DatedAlbum {
        var artist: String
        var album: String
        var plays: Int
        /// Known to the day, "1996-03-02".
        var date: String
        var pictureCredit: String?
    }

    /// The albums with a release date known to the day and at least `minimumPlays` plays, an album played under several artists as one entry
    /// with their plays added up (under the spelling and date most played). Which artists belong together goes by Top Charts' rule for an
    /// album name: three or more unrelated artists make it a various-artists album, whose dates may differ by a few days; otherwise (two
    /// artists, or one artist and its featured credits) they must carry the very same date, and featured credits are filed under the main
    /// artist rather than as "Various Artists".
    private static func combined(
        _ groups: [AlbumPlays.Group], releaseDates: ReleaseDateEngine.Snapshot, compilations: QueryCompilationIndex, minimumPlays: Int
    ) -> [DatedAlbum] {
        let merges = TextNormalization.detectAlbumMerges(counted: groups.lazy.map { (artist: $0.artist, album: $0.album, plays: $0.plays) })
        func date(of group: AlbumPlays.Group) -> String? {
            guard let date = releaseDates.albumResolution(artist: group.artist, album: group.album, compilations: compilations).date, date.count == 10 else { return nil }
            return date
        }
        // By album name; a name the rule above can't compare (nothing left once normalized) is nobody else's.
        var byName: [String: [AlbumPlays.Group]] = [:]
        var results: [DatedAlbum] = []
        func addAlone(_ album: DatedAlbum) { if album.plays >= minimumPlays { results.append(album) } }
        for group in groups {
            let name = TextNormalization.normalizeAlbumName(group.album)
            if !name.isEmpty {
                byName[name, default: []].append(group)
            } else if group.plays >= minimumPlays, let date = date(of: group) {
                addAlone(DatedAlbum(artist: group.artist, album: group.album, plays: group.plays, date: date))
            }
        }
        var shared: [String: [DatedAlbum]] = [:]
        for (name, members) in byName {
            // An album only one artist has, short of the minimum, needs no date looked up.
            if members.count == 1, members[0].plays < minimumPlays { continue }
            let dated = members.compactMap { group in date(of: group).map { DatedAlbum(artist: group.artist, album: group.album, plays: group.plays, date: $0) } }
            if members.count == 1 { dated.forEach(addAlone) } else { shared[name] = dated }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func day(_ date: String) -> Date? {
            let parts = date.split(separator: "-").compactMap { Int($0) }
            return parts.count == 3 ? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) : nil
        }
        for (name, members) in shared {
            let spread = merges[name] == .compilation ? compilationDateSpreadDays : 0
            // Runs of dates, each starting at its earliest.
            var runs: [[DatedAlbum]] = []
            for member in members.sorted(by: { ($0.date, $0.artist) < ($1.date, $1.artist) }) {
                if let start = runs.last?.first.flatMap({ day($0.date) }), let this = day(member.date),
                   (calendar.dateComponents([.day], from: start, to: this).day ?? .max) <= spread {
                    runs[runs.count - 1].append(member)
                } else {
                    runs.append([member])
                }
            }
            for run in runs {
                guard run.count > 1, let top = run.max(by: { ($0.plays, $1.artist) < ($1.plays, $0.artist) }) else {
                    run.forEach(addAlone)
                    continue
                }
                var playsByDate: [String: Int] = [:]
                for member in run { playsByDate[member.date, default: 0] += member.plays }
                let date = playsByDate.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? top.date
                var artist = TextNormalization.variousArtistsLabel
                if case .primaryArtist(let main)? = merges[name] { artist = main }
                addAlone(DatedAlbum(artist: artist, album: top.album, plays: run.reduce(0) { $0 + $1.plays }, date: date, pictureCredit: top.artist))
            }
        }
        return results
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
    /// The artist and album as your scrobbles spell them most (the library may add an edition note, or file it under an album artist);
    /// nil while it has never been played.
    var played: ScrobbledAlbum?
    var id: String { "\(artist)\u{241F}\(album)" }

    struct ScrobbledAlbum: Equatable, Sendable {
        let artist: String
        let album: String
    }
}

/// How far through a newly added album you are, from the plays its row counts.
enum NewAlbumListening: Equatable, Sendable {
    /// `heard` of `total` tracks since the last full cycle (or ever, with no full cycle yet).
    case cycles(completed: Int, rateDays: Double?, heard: Int, total: Int)
    /// A tracklist was found on Last.fm, but not surely enough to count against.
    case uncertainMatch
    /// No tracklist to count against.
    case noTracklist
    /// The tracklist hasn't been looked up yet.
    case notLookedUp

    var text: String {
        switch self {
        case .cycles(0, _, let heard, let total): "\(heard) of \(total) tracks heard · no full cycle yet"
        case .cycles(let completed, let rate, let heard, let total):
            "\(completed) full \(completed == 1 ? "cycle" : "cycles") · \(AlbumTurnoverEngine.formatTurnoverRate(rate)) · \(heard) of \(total) this cycle"
        case .uncertainMatch: "Uncertain album match"
        case .noTracklist: "No tracklist to count against"
        case .notLookedUp: "Tracklist not looked up yet"
        }
    }
}

/// The counts above the New in Your Library list.
struct NewLibraryListeningSummary: Equatable, Sendable {
    var completed = 0
    var partly = 0
    var unplayed = 0

    init(_ albums: [NewLibraryAlbum], listening: [String: NewAlbumListening]) {
        for album in albums {
            if album.plays == 0 {
                unplayed += 1
            } else if case .cycles(let cycles, _, let heard, _)? = listening[album.id] {
                if cycles > 0 { completed += 1 } else if heard > 0 { partly += 1 }
            }
        }
    }

    var text: String { "\(completed.formatted()) heard all the way through · \(partly.formatted()) partly heard · \(unplayed.formatted()) not played" }
}

/// How the New in Your Library tool orders its list.
enum NewLibrarySort: String, CaseIterable, Codable, Identifiable, Sendable {
    case newest, artist, plays
    var id: String { rawValue }
    var label: String {
        switch self {
        case .newest: "Newest"
        case .artist: "Artist"
        case .plays: "Least played"
        }
    }
}

enum NewInLibraryEngine {
    static let days = 90
    static let maximumPlays = 2
    /// Fewer songs than this is a single or a stray song rather than an album.
    static let minimumSongs = 3

    static func sorted(_ albums: [NewLibraryAlbum], by sort: NewLibrarySort) -> [NewLibraryAlbum] {
        // The list arrives newest first, which breaks the ties of the other two orders.
        albums.enumerated().sorted { a, b in
            switch sort {
            case .newest: return a.offset < b.offset
            case .artist:
                let order = a.element.artist.localizedStandardCompare(b.element.artist)
                return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
            case .plays: return (a.element.plays, a.offset) < (b.element.plays, b.offset)
            }
        }.map(\.element)
    }

    /// Turnover for each played album, by `NewLibraryAlbum.id`, from saved tracklists only (nothing is asked of Last.fm). The tracklist
    /// is the one the album's page counts against; the plays are only those the row counts, so another edition's don't fill it in. An
    /// album filed under Various Artists, or one with fewer than two songs, has none.
    static func listening(
        _ found: [(album: NewLibraryAlbum, plays: [ScrobbleSnapshot])], history: [ScrobbleSnapshot], turnover: AlbumTurnoverEngine.Snapshot
    ) -> [String: NewAlbumListening] {
        let wanted = Set(found.compactMap { entry in TextNormalization.isCompilationArtist(entry.album.artist) ? nil : entry.album.played?.artist })
        guard !wanted.isEmpty else { return [:] }
        let byArtist = Dictionary(grouping: history.filter { !$0.albumName.isEmpty && wanted.contains($0.artistName) }, by: \.artistName)
        var groups: [String: [AlbumGroup]] = [:]
        var results: [String: NewAlbumListening] = [:]
        for (album, plays) in found {
            guard !TextNormalization.isCompilationArtist(album.artist), let played = album.played else { continue }
            let artistGroups = groups[played.artist]
                ?? AlbumTurnoverEngine.buildAlbumGroups(from: byArtist[played.artist] ?? [], separateEditions: turnover.separateEditions)
            groups[played.artist] = artistGroups
            guard let group = AlbumTurnoverEngine.findAlbumGroup(artistGroups, album: played.album) else { continue }
            let resolution = turnover.resolution(for: group)
            let lookup = turnover.cachedLookup(for: group)
            if lookup == nil, AlbumTurnoverEngine.tracklistRequest(group: group, resolution: resolution) != nil {
                results[album.id] = .notLookedUp
                continue
            }
            let match = AlbumTurnoverEngine.matchResult(group: group, resolution: resolution, lookup: lookup)
            // Counting against the tracks played would call two songs of ten a full cycle, so that needs the person's own choice.
            if case .observed? = resolution {} else if match.basis == .observed {
                results[album.id] = match.ambiguous ? .uncertainMatch : .noTracklist
                continue
            }
            guard match.applicable else { continue }
            let cycles = AlbumTurnoverEngine.computeCycles(
                scrobbles: group.counted(plays.filter { $0.artistName == played.artist }, on: match.denominatorTitles), canonicalTitles: match.denominatorTitles
            )
            let durations = cycles.cycleDurationsDays
            results[album.id] = .cycles(
                completed: durations.count, rateDays: durations.isEmpty ? nil : AlbumTurnoverEngine.median(durations),
                heard: cycles.inProgressHeard, total: cycles.inProgressTotal
            )
        }
        return results
    }

    /// Albums first added within the last `days` days, with at least `minimumSongs` songs in the library and at most `maximumPlays` plays,
    /// newest first. An album is its album artist and name, and **each edition counts on its own**: one newly added is new even when
    /// another edition has been there for years. A play counts for the edition spelled as it was scrobbled (under the album artist or any
    /// of its songs' artists). Scrobbles that spell the name some other way count only when the library holds a single edition of that
    /// album, and only from the day it was added: earlier ones were of something else.
    static func compute(
        rows: [AppleMusicDetailRow], scrobbles: [ScrobbleSnapshot], now: Date, calendar: Calendar = AppCalendars.listening,
        days: Int = days, maximumPlays: Int = maximumPlays
    ) -> [NewLibraryAlbum] {
        computeWithPlays(rows: rows, scrobbles: scrobbles, now: now, calendar: calendar, days: days, maximumPlays: maximumPlays).map(\.album)
    }

    /// `compute`, each album with the plays it counts, in the order of `scrobbles`.
    static func computeWithPlays(
        rows: [AppleMusicDetailRow], scrobbles: [ScrobbleSnapshot], now: Date, calendar: Calendar = AppCalendars.listening,
        days: Int = days, maximumPlays: Int = maximumPlays
    ) -> [(album: NewLibraryAlbum, plays: [ScrobbleSnapshot])] {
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
            let key = AppleMusicDetailsIndex.plain(artist) + "\u{241F}" + AppleMusicDetailsIndex.plain(row.album)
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

        // Which editions an artist has under a spelling, and under an album name whatever its edition.
        var spelled: [String: [String]] = [:]
        var editions: [String: [String]] = [:]
        for (key, album) in albums {
            for owner in album.owners {
                spelled[owner + "\u{241F}" + AppleMusicDetailsIndex.plain(album.title), default: []].append(key)
                editions[owner + "\u{241F}" + AppleMusicDetailsIndex.albumKey(album.title), default: []].append(key)
            }
        }

        struct Match {
            var keys: [String]
            /// For another spelling of the only edition: plays before this don't count.
            var since: Date?
        }
        var matches: [String: Match] = [:]
        var counts: [String: [String: (artist: String, album: String, plays: Int)]] = [:]
        var counted: [String: [ScrobbleSnapshot]] = [:]
        for play in scrobbles where !play.albumName.isEmpty {
            let spelling = play.artistName + "\u{0}" + play.albumName
            let match: Match
            if let known = matches[spelling] {
                match = known
            } else {
                let artist = AppleMusicDetailsIndex.plain(play.artistName)
                if let same = spelled[artist + "\u{241F}" + AppleMusicDetailsIndex.plain(play.albumName)] {
                    match = Match(keys: same.filter { recent[$0] != nil }, since: nil)
                } else if let only = editions[artist + "\u{241F}" + AppleMusicDetailsIndex.albumKey(play.albumName)], only.count == 1,
                          let added = recent[only[0]]?.added {
                    match = Match(keys: only, since: calendar.startOfDay(for: added))
                } else {
                    match = Match(keys: [], since: nil)
                }
                matches[spelling] = match
            }
            if let since = match.since, play.playedAt < since { continue }
            for key in match.keys {
                counts[key, default: [:]][spelling, default: (play.artistName, play.albumName, 0)].plays += 1
                counted[key, default: []].append(play)
            }
        }

        var results: [(album: NewLibraryAlbum, plays: [ScrobbleSnapshot])] = []
        for (key, album) in recent {
            guard let added = album.added else { continue }
            let found = counts[key].map { Array($0.values) } ?? []
            let plays = found.reduce(0) { $0 + $1.plays }
            guard plays <= maximumPlays else { continue }
            let top = found.max { ($0.plays, $1.artist, $1.album) < ($1.plays, $0.artist, $0.album) }
            results.append((NewLibraryAlbum(
                artist: album.artist, album: album.title, added: added, songs: album.songs.count, plays: plays,
                played: top.map { NewLibraryAlbum.ScrobbledAlbum(artist: $0.artist, album: $0.album) }
            ), counted[key] ?? []))
        }
        return results.sorted { ($0.album.added, $1.album.artist, $1.album.album) > ($1.album.added, $0.album.artist, $0.album.album) }
    }
}
