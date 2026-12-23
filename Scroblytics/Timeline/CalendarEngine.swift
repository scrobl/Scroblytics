import Foundation

/// What makes a day stand out on the calendar. The order is the order a day lists them in.
enum CalendarHighlightKind: Int, CaseIterable, Comparable, Hashable, Sendable {
    case record, milestone, streak, wholeAlbum, longSession, newCountry, firstArtist, firstAlbum

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .record: "Record day"
        case .milestone: "Milestone"
        case .streak: "Streak record"
        case .wholeAlbum: "Whole album"
        case .longSession: "Longest session"
        case .newCountry: "New country"
        case .firstArtist: "First play of an artist"
        case .firstAlbum: "First play of an album"
        }
    }
}

/// One reason a day stands out, with the words that say why.
struct CalendarHighlight: Hashable, Sendable {
    let kind: CalendarHighlightKind
    /// When it happened (the play that made it so).
    let at: Date
    let title: String
    let detail: String
    /// What it is about, for opening its page: the artist (and the album or track name, for those).
    let entity: TopChartsEntity?
    let artist: String?
    let name: String?
}

/// The longest run of plays in a day with no gap longer than the session gap: from its first play's start to its last play's start.
struct CalendarSession: Hashable, Sendable {
    let start: Date
    let end: Date
    let plays: Int
    var seconds: Int { Int(end.timeIntervalSince(start)) }
}

/// One local calendar day with plays.
struct CalendarDay: Identifiable, Hashable, Sendable {
    /// Local start of the day.
    let dayStart: Date
    let plays: Int
    /// Plays, or seconds listened, as the metric says.
    let value: Int
    let artists: Int
    let albums: Int
    let tracks: Int
    let firstPlay: Date
    let lastPlay: Date
    /// The day's most played, best first (at most `CalendarEngine.topCount` each), ranked as Timeline ranks a week or month.
    let topArtists: [TimelineTopItem]
    let topAlbums: [TimelineTopItem]
    let topTracks: [TimelineTopItem]
    /// The same ranking over only what had more than one play that day: what the panel, the hover card and the Share card call "top"
    /// (empty when everything was played once, when a "top" one would only be the first of many tied).
    let repeatedArtists: [TimelineTopItem]
    let repeatedAlbums: [TimelineTopItem]
    let repeatedTracks: [TimelineTopItem]
    let longestSession: CalendarSession?
    /// In `CalendarHighlightKind` order, then by time.
    let highlights: [CalendarHighlight]
    /// The day's value (plays, or seconds listened) in each local hour, midnight first: 24 entries.
    var hourly: [Int] = []
    /// The covers of the day's albums, most played first (at most `CalendarEngine.coverCount`, only albums with a real picture).
    var covers: [String] = []
    var id: Date { dayStart }
}

struct CalendarMonthResult: Sendable {
    /// Local start of the month.
    let monthStart: Date
    /// The days of the month that have plays, oldest first.
    let days: [CalendarDay]
    /// The biggest day value in the month's year, for shading: a day's shade is its value against this.
    let yearMaxValue: Int
    let metric: TopChartsMetric
}

/// The whole history, prepared once for the calendar: the plays with artist spellings merged (as Timeline merges them), where each day's
/// plays are, and every highlight. A month is then cut from it quickly (`CalendarEngine.month`). Pure computation over a `Sendable`
/// snapshot; safe off the main actor. Nothing here asks the network: tracklists and origins are only what is already saved.
struct CalendarIndex: Sendable {
    /// Ascending, with each artist in one spelling.
    let plays: [ScrobbleSnapshot]
    let compilations: QueryCompilationIndex
    /// Local start of day → the indices of that day's plays.
    let dayRanges: [Date: Range<Int>]
    /// Every day with plays, oldest first.
    let days: [Date]
    let highlights: [Date: [CalendarHighlight]]
    let sessionGap: TimeInterval

    static let empty = CalendarIndex(plays: [], compilations: .empty, dayRanges: [:], days: [], highlights: [:], sessionGap: 30 * 60)

    var firstDay: Date? { days.first }
    var lastDay: Date? { days.last }
}

enum CalendarEngine {
    /// How many artists, albums and tracks a day keeps for its panel.
    static let topCount = 3
    /// How many album covers a day keeps for its Share card.
    static let coverCount = 12
    /// A first play is a highlight only for an artist or album played at least this often in the end, so one-off plays don't crowd the badges.
    static let firstPlayMinimum = 10
    /// A streak is a highlight when it becomes the longest yet and is at least this many days long (early on every streak is a record).
    static let streakRecordMinimum = 7
    /// An album played whole in one sitting counts only with at least this many tracks.
    static let wholeAlbumMinimumTracks = 4

    // MARK: - The index

    /// - Parameters:
    ///   - rawSorted: the plays as screens show them (name corrections applied, spellings not merged), ascending.
    ///   - origins: where artists are from, for the first artist from each country; empty leaves that highlight out.
    ///   - turnover: the saved tracklists and album decisions, for albums played whole; empty leaves that highlight out.
    ///   - sessionGapMinutes: the longest pause inside one sitting (Query's session setting).
    static func buildIndex(
        scrobbles rawSorted: [ScrobbleSnapshot], origins: QueryOriginSnapshot = .empty, turnover: AlbumTurnoverEngine.Snapshot = .empty,
        sessionGapMinutes: Int = QuerySpec.defaultSessionGapMinutes, calendar: Calendar = AppCalendars.listening
    ) -> CalendarIndex {
        guard !rawSorted.isEmpty else { return .empty }
        // Artist spellings merged over the whole library, exactly as Timeline does.
        let canonicalNames = TextNormalization.canonicalArtistNames(rawSorted.map(\.artistName))
        let plays = rawSorted.map { s in
            ScrobbleSnapshot(
                artistName: canonicalNames[TextNormalization.artistIdentityKey(s.artistName)] ?? s.artistName.trimmingCharacters(in: .whitespacesAndNewlines),
                albumName: s.albumName, trackName: s.trackName, imageURL: s.imageURL, playedAt: s.playedAt
            )
        }
        let compilations = QueryCompilationIndex.index(for: plays)
        let gap = TimeInterval(max(1, sessionGapMinutes) * 60)

        // Where each day's plays are: one pass, asking the calendar for a day's bounds once per day.
        var dayRanges: [Date: Range<Int>] = [:]
        var days: [Date] = []
        var windowStart = Date.distantFuture, windowEnd = Date.distantPast, first = 0
        for (index, play) in plays.enumerated() {
            if play.playedAt >= windowStart && play.playedAt < windowEnd { continue }
            if index > 0 { dayRanges[windowStart] = first..<index }
            windowStart = calendar.startOfDay(for: play.playedAt)
            windowEnd = calendar.date(byAdding: .day, value: 1, to: windowStart) ?? play.playedAt.addingTimeInterval(86_400)
            first = index
            days.append(windowStart)
        }
        dayRanges[windowStart] = first..<plays.count
        func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }

        var byDay: [Date: [CalendarHighlight]] = [:]
        func add(_ highlight: CalendarHighlight) { byDay[day(highlight.at), default: []].append(highlight) }

        // Milestones: the same list Timeline marks on its months.
        for m in TimelineEngine.allMilestones(scrobbles: plays) {
            add(milestoneHighlight(m))
        }

        // Record days: the busiest day ever, and the busiest of each year (the earlier day wins a tie).
        var best: (day: Date, plays: Int)?
        var bestOfYear: [Int: (day: Date, plays: Int)] = [:]
        for d in days {
            let count = dayRanges[d]?.count ?? 0
            if best == nil || count > best!.plays { best = (d, count) }
            let year = calendar.component(.year, from: d)
            if bestOfYear[year] == nil || count > bestOfYear[year]!.plays { bestOfYear[year] = (d, count) }
        }
        if let best {
            add(CalendarHighlight(kind: .record, at: best.day, title: "Your busiest day ever", detail: "\(best.plays.formatted()) plays", entity: nil, artist: nil, name: nil))
        }
        for (year, top) in bestOfYear.sorted(by: { $0.key < $1.key }) where top.day != best?.day {
            add(CalendarHighlight(kind: .record, at: top.day, title: "Busiest day of \(year)", detail: "\(top.plays.formatted()) plays", entity: nil, artist: nil, name: nil))
        }

        // The longest sitting of each year, measured within one day.
        var longestOfYear: [Int: CalendarSession] = [:]
        for d in days {
            guard let range = dayRanges[d], let session = longestSession(plays[range], gap: gap) else { continue }
            let year = calendar.component(.year, from: d)
            if let held = longestOfYear[year], held.seconds >= session.seconds { continue }
            longestOfYear[year] = session
        }
        for (year, session) in longestOfYear where session.plays > 1 {
            add(CalendarHighlight(kind: .longSession, at: session.start, title: "Longest session of \(year)",
                                  detail: "\(durationText(session.seconds)), \(session.plays.formatted()) plays", entity: nil, artist: nil, name: nil))
        }

        // Streaks: a run of days that ends up the longest yet (and at least a week), marked on the day it passed the old record.
        var record = 0
        var runStart = 0
        func closeRun(endingBefore end: Int) {
            let length = end - runStart
            if length > record, length >= streakRecordMinimum {
                let passed = days[runStart + record]
                let detail = record > 0
                    ? "Passed your old record of \(dayCount(record)); this streak went on to \(dayCount(length))."
                    : "This streak went on to \(dayCount(length))."
                add(CalendarHighlight(kind: .streak, at: passed, title: "New longest streak", detail: detail, entity: nil, artist: nil, name: nil))
            }
            record = max(record, length)
        }
        for i in days.indices.dropFirst() where calendar.date(byAdding: .day, value: 1, to: days[i - 1]) != days[i] {
            closeRun(endingBefore: i)
            runStart = i
        }
        closeRun(endingBefore: days.count)

        // First plays of the artists and albums you went on to play often.
        var firstArtist: [String: (at: Date, plays: Int)] = [:]
        var firstAlbum: [String: (at: Date, plays: Int, artist: String, name: String)] = [:]
        for play in plays {
            if let held = firstArtist[play.artistName] { firstArtist[play.artistName] = (held.at, held.plays + 1) } else { firstArtist[play.artistName] = (play.playedAt, 1) }
            guard !play.albumName.isEmpty else { continue }
            let row = compilations.albumRow(artist: play.artistName, album: play.albumName)
            let key = "\(row.artist)\u{0}\(row.name)"
            if let held = firstAlbum[key] { firstAlbum[key] = (held.at, held.plays + 1, held.artist, held.name) } else { firstAlbum[key] = (play.playedAt, 1, row.artist, row.name) }
        }
        for (artist, info) in firstArtist where info.plays >= firstPlayMinimum {
            add(CalendarHighlight(kind: .firstArtist, at: info.at, title: "First play of \(artist)", detail: "Played \(info.plays.formatted()) times since",
                                  entity: .artist, artist: artist, name: nil))
        }
        for (_, info) in firstAlbum where info.plays >= firstPlayMinimum {
            add(CalendarHighlight(kind: .firstAlbum, at: info.at, title: "First play of \(info.name)", detail: "By \(info.artist), played \(info.plays.formatted()) times since",
                                  entity: .album, artist: info.artist, name: info.name))
        }

        // The first artist from each country (the passport's own count, so the two always agree).
        if !origins.entries.isEmpty || !origins.edits.isEmpty {
            for (index, stamp) in CountryPassportEngine.compute(scrobbles: plays, origins: origins).stamps.enumerated() {
                add(CalendarHighlight(kind: .newCountry, at: stamp.firstHeard, title: "First artist from \(stamp.name)",
                                      detail: "\(stamp.firstArtist), country number \(index + 1)", entity: .artist, artist: stamp.firstArtist, name: nil))
            }
        }

        // Albums played whole in one sitting.
        for sitting in wholeAlbumSittings(plays: plays, turnover: turnover, gap: gap) {
            add(CalendarHighlight(kind: .wholeAlbum, at: sitting.at, title: "\(sitting.album), start to finish",
                                  detail: "By \(sitting.artist): all \(sitting.tracks) tracks in one sitting", entity: .album, artist: sitting.artist, name: sitting.album))
        }

        let highlights = byDay.mapValues { $0.sorted { ($0.kind, $0.at, $0.title) < ($1.kind, $1.at, $1.title) } }
        return CalendarIndex(plays: plays, compilations: compilations, dayRanges: dayRanges, days: days, highlights: highlights, sessionGap: gap)
    }

    static func milestoneHighlight(_ m: TimelineMilestone) -> CalendarHighlight {
        let count = m.milestone.formatted()
        switch m.kind {
        case .total:
            return CalendarHighlight(kind: .milestone, at: m.achievedAt, title: "\(count) scrobbles", detail: "Your library reached \(count) scrobbles",
                                     entity: nil, artist: nil, name: nil)
        case .artist:
            return CalendarHighlight(kind: .milestone, at: m.achievedAt, title: "\(m.name) reached \(count) plays", detail: "Artist milestone",
                                     entity: .artist, artist: m.name, name: nil)
        case .album:
            return CalendarHighlight(kind: .milestone, at: m.achievedAt, title: "\(m.name) reached \(count) plays", detail: "Album by \(m.artist ?? "")",
                                     entity: .album, artist: m.artist, name: m.name)
        case .track:
            return CalendarHighlight(kind: .milestone, at: m.achievedAt, title: "\u{201C}\(m.name)\u{201D} reached \(count) plays", detail: "Track by \(m.artist ?? "")",
                                     entity: .track, artist: m.artist, name: m.name)
        }
    }

    struct WholeAlbumSitting: Hashable, Sendable {
        let at: Date
        let artist: String
        let album: String
        let tracks: Int
    }

    /// Each time every track of an album's saved tracklist was played within one sitting (no pause between the album's plays longer than
    /// `gap`), at the play that completed it. Only albums whose tracklist is already saved count; order doesn't matter, repeats are fine.
    static func wholeAlbumSittings(plays: [ScrobbleSnapshot], turnover: AlbumTurnoverEngine.Snapshot, gap: TimeInterval) -> [WholeAlbumSitting] {
        guard !turnover.tracklists.isEmpty || !turnover.resolutions.isEmpty || !turnover.editionResolutions.isEmpty else { return [] }
        var found: [WholeAlbumSitting] = []
        // One artist at a time, as Album Turnovers groups them (comparing every album name with every other would take minutes).
        let groups = AlbumTurnoverEngine.filedByArtist(plays).flatMap { artist, artistPlays in
            AlbumTurnoverEngine.buildAlbumGroups(from: artistPlays, separateEditions: turnover.separateEditions,
                                                 filedUnder: TextNormalization.isCompilationArtist(artist) ? artist : nil)
        }
        // Each title is tidied once (a large library repeats the same titles hundreds of thousands of times).
        var folded: [String: String] = [:]
        func fold(_ title: String) -> String {
            if let known = folded[title] { return known }
            let made = TextNormalization.normalizeTrackTitleFolded(title)
            folded[title] = made
            return made
        }
        for group in groups {
            // The match only asks which titles were played, so one play of each gives the same answer with far less work.
            var titlesSeen: Set<String> = []
            let onePerTitle = group.scrobbles.filter { titlesSeen.insert($0.trackName).inserted }
            guard Set(onePerTitle.map { fold($0.trackName) }).count >= wholeAlbumMinimumTracks else { continue }
            let probe = AlbumGroup(artist: group.artist, displayName: group.displayName, normalizedName: group.normalizedName,
                                   variants: group.variants, scrobbles: onePerTitle, editionKey: group.editionKey, sameSongs: group.sameSongs)
            guard case .titles(let listed) = turnover.tracklist(for: probe) else { continue }
            let required = Set(listed.map(fold).filter { !$0.isEmpty })
            guard required.count >= wholeAlbumMinimumTracks else { continue }
            var seen: Set<String> = []
            var last: Date?
            var done = false
            for play in group.scrobbles {
                if let last, play.playedAt.timeIntervalSince(last) > gap { seen = []; done = false }
                last = play.playedAt
                guard !done else { continue }
                let title = fold(group.title(play.trackName, on: required))
                guard required.contains(title) else { continue }
                seen.insert(title)
                if seen.count == required.count {
                    found.append(WholeAlbumSitting(at: play.playedAt, artist: group.artist, album: group.displayName, tracks: required.count))
                    done = true
                }
            }
        }
        return found
    }

    /// The longest run of these plays with no pause longer than `gap` (nil for none).
    static func longestSession<C: Collection>(_ plays: C, gap: TimeInterval) -> CalendarSession? where C.Element == ScrobbleSnapshot {
        var best: CalendarSession?
        var start: Date?, last: Date?, count = 0
        func close() {
            guard let start, let last else { return }
            let session = CalendarSession(start: start, end: last, plays: count)
            if best == nil || session.seconds > best!.seconds || (session.seconds == best!.seconds && session.plays > best!.plays) { best = session }
        }
        for play in plays {
            if let l = last, play.playedAt.timeIntervalSince(l) <= gap {
                count += 1
            } else {
                close()
                start = play.playedAt
                count = 1
            }
            last = play.playedAt
        }
        close()
        return best
    }

    // MARK: - A month

    /// The days of the month that starts at `monthStart` (any instant inside the month works), with their totals, top items and highlights.
    static func month(
        _ monthStart: Date, index: CalendarIndex, metric: TopChartsMetric,
        durationLookup: [String: Int] = [:], lovedSet: Set<String> = [], imageLookup: [String: String] = [:],
        calendar: Calendar = AppCalendars.listening
    ) -> CalendarMonthResult {
        let start = calendar.dateInterval(of: .month, for: monthStart)?.start ?? calendar.startOfDay(for: monthStart)
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        func value(_ play: ScrobbleSnapshot) -> Int {
            metric == .scrobbles ? 1 : durationLookup[TextNormalization.lovedKey(artist: play.artistName, track: play.trackName)] ?? 0
        }
        var days: [CalendarDay] = []
        for d in index.days where d >= start && d < end {
            guard let range = index.dayRanges[d] else { continue }
            days.append(day(d, plays: index.plays[range], index: index, metric: metric, value: value, lovedSet: lovedSet, imageLookup: imageLookup, calendar: calendar))
        }
        // The shading scale: the biggest day of the month's year.
        let year = calendar.component(.year, from: start)
        var yearMax = 0
        for d in index.days where calendar.component(.year, from: d) == year {
            guard let range = index.dayRanges[d] else { continue }
            yearMax = max(yearMax, metric == .scrobbles ? range.count : index.plays[range].reduce(0) { $0 + value($1) })
        }
        return CalendarMonthResult(monthStart: start, days: days, yearMaxValue: yearMax, metric: metric)
    }

    private struct Group {
        let sampleIndex: Int
        let firstAt: Date
        var count = 0
        var value = 0
        var image: String?
        var placeholderImage: String?
    }

    private static func day(
        _ dayStart: Date, plays: ArraySlice<ScrobbleSnapshot>, index: CalendarIndex, metric: TopChartsMetric,
        value: (ScrobbleSnapshot) -> Int, lovedSet: Set<String>, imageLookup: [String: String], calendar: Calendar = AppCalendars.listening
    ) -> CalendarDay {
        var hourly = Array(repeating: 0, count: 24)
        var artists: [String: Group] = [:], albums: [String: Group] = [:], tracks: [String: Group] = [:]
        var albumRows: [String: (artist: String, name: String)] = [:]
        var total = 0
        func add(_ s: ScrobbleSnapshot, at i: Int, value v: Int, to groups: inout [String: Group], key: String) {
            var group = groups[key] ?? Group(sampleIndex: i, firstAt: s.playedAt)
            group.count += 1
            group.value += v
            if group.image == nil, let img = s.imageURL, !img.isEmpty {
                if TextNormalization.isLastfmPlaceholderImage(img) {
                    if group.placeholderImage == nil { group.placeholderImage = img }
                } else {
                    group.image = img
                }
            }
            groups[key] = group
        }
        for i in plays.indices {
            let s = plays[i]
            let v = value(s)
            total += v
            let hour = calendar.component(.hour, from: s.playedAt)
            if hourly.indices.contains(hour) { hourly[hour] += v }
            add(s, at: i, value: v, to: &artists, key: s.artistName)
            if !s.albumName.isEmpty {
                let row = index.compilations.albumRow(artist: s.artistName, album: s.albumName)
                let key = "\(row.artist)\u{0}\(row.name)"
                if albumRows[key] == nil { albumRows[key] = row }
                add(s, at: i, value: v, to: &albums, key: key)
            }
            add(s, at: i, value: v, to: &tracks, key: "\(s.artistName)\u{0}\(s.trackName)")
        }

        // Timeline's order: value, then the earlier first play, then the artist's name.
        func top(_ groups: [String: Group], entity: TopChartsEntity, count: Int = topCount) -> [TimelineTopItem] {
            let ranked = groups.sorted { a, b in
                if a.value.value != b.value.value { return a.value.value > b.value.value }
                if a.value.firstAt != b.value.firstAt { return a.value.firstAt < b.value.firstAt }
                return index.plays[a.value.sampleIndex].artistName.localizedCompare(index.plays[b.value.sampleIndex].artistName) == .orderedAscending
            }
            return ranked.prefix(count).map { key, group in
                var sample = index.plays[group.sampleIndex]
                if entity == .album, let row = albumRows[key] {
                    sample = ScrobbleSnapshot(artistName: row.artist, albumName: row.name, trackName: sample.trackName, imageURL: sample.imageURL, playedAt: sample.playedAt)
                }
                let name: String
                switch entity {
                case .artist: name = sample.artistName
                case .album: name = sample.albumName
                case .track: name = sample.trackName
                }
                let album: String? = entity == .track && !sample.albumName.isEmpty ? sample.albumName : nil
                let target = ImageTarget(kind: entity == .artist ? .artist : (entity == .album ? .album : .track), artist: sample.artistName,
                                         album: entity == .album ? name : album, track: entity == .track ? name : nil)
                return TimelineTopItem(
                    entity: entity, name: name, artist: entity == .artist ? nil : sample.artistName, album: album,
                    playcount: group.count, timeListenedSeconds: metric == .timeListened ? group.value : nil,
                    imageURL: ImageResolutionEngine.effectiveImageURL(for: target, lookup: imageLookup, fallbackURL: group.image ?? group.placeholderImage),
                    loved: entity == .track && lovedSet.contains(TextNormalization.lovedKey(artist: sample.artistName, track: sample.trackName))
                )
            }
        }

        return CalendarDay(
            dayStart: dayStart, plays: plays.count, value: total,
            artists: artists.count, albums: albums.count, tracks: tracks.count,
            firstPlay: plays.first?.playedAt ?? dayStart, lastPlay: plays.last?.playedAt ?? dayStart,
            topArtists: top(artists, entity: .artist), topAlbums: top(albums, entity: .album), topTracks: top(tracks, entity: .track),
            repeatedArtists: top(artists.filter { $0.value.count > 1 }, entity: .artist),
            repeatedAlbums: top(albums.filter { $0.value.count > 1 }, entity: .album),
            repeatedTracks: top(tracks.filter { $0.value.count > 1 }, entity: .track),
            longestSession: longestSession(plays, gap: index.sessionGap),
            highlights: index.highlights[dayStart] ?? [],
            hourly: hourly,
            // Covers for the Share card: the albums in play order of rank, only those with a real picture, each once.
            covers: {
                var seen: Set<String> = []
                return top(albums, entity: .album, count: coverCount * 2)
                    .compactMap(\.imageURL)
                    .filter { !TextNormalization.isLastfmPlaceholderImage($0) && seen.insert($0).inserted }
                    .prefix(coverCount).map { $0 }
            }()
        )
    }

    // MARK: - Words

    static func durationText(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func dayCount(_ days: Int) -> String { days == 1 ? "1 day" : "\(days.formatted()) days" }
}
