import Foundation
import Observation
import SwiftData

/// Compares the listening histories of two to five artists, albums or songs. Everything is worked out from the saved history; the network is
/// never used.
enum SideBySide {
    /// The tool's name, everywhere it is shown (Help included): change it here only.
    static let toolName = "Head to Head"
    static let symbol = "chart.xyaxis.line"
    static let toolId = "sidebyside"
    static let fewest = 2
    static let most = 5

    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case artist, album, track
        var id: Self { self }
        var plural: String { searchKind.pluralLabel }
        var searchKind: SearchResultKind { self == .artist ? .artist : self == .album ? .album : .track }
    }

    struct Item: Codable, Hashable, Identifiable, Sendable {
        let kind: Kind
        let artist: String
        /// The album's or song's name; for an artist, the artist's.
        let name: String
        /// Which colour it has. Kept when others are added or removed, so a line never changes colour.
        var slot = 0

        /// The same whichever way the name is capitalized or spaced.
        var id: String { "\(kind.rawValue)\u{1F}\(TextNormalization.artistIdentityKey(artist))\u{1F}\(kind == .artist ? "" : NameKeys.fold(name))" }

        init(kind: Kind, artist: String, name: String, slot: Int = 0) {
            self.kind = kind
            self.artist = artist
            self.name = name
            self.slot = slot
        }

        /// nil for what can't be compared: a play with no album name, or "Various Artists" as an artist.
        init?(_ target: ImageTarget) {
            switch target.kind {
            case .artist:
                guard !target.artist.isEmpty, !TextNormalization.isCompilationArtist(target.artist) else { return nil }
                self.init(kind: .artist, artist: target.artist, name: target.artist)
            case .album:
                guard let album = target.album, !album.isEmpty else { return nil }
                self.init(kind: .album, artist: target.artist, name: album)
            case .track:
                guard let track = target.track, !track.isEmpty else { return nil }
                self.init(kind: .track, artist: target.artist, name: track)
            }
        }

        var target: ImageTarget {
            switch kind {
            case .artist: ImageTarget(kind: .artist, artist: artist, album: nil, track: nil)
            case .album: ImageTarget(kind: .album, artist: artist, album: name, track: nil)
            case .track: ImageTarget(kind: .track, artist: artist, album: nil, track: name)
            }
        }

        init?(_ result: SearchResult) {
            switch result.kind {
            case .artist: guard let artist = result.artist else { return nil }; self.init(kind: .artist, artist: artist.name, name: artist.name)
            case .album: guard let album = result.album else { return nil }; self.init(kind: .album, artist: album.artist, name: album.name)
            case .track: guard let track = result.track else { return nil }; self.init(kind: .track, artist: track.artist, name: track.name)
            }
        }
    }

    /// `items` with `item` added in the first free colour, or unchanged when it is there already or there is no room.
    static func adding(_ item: Item, to items: [Item]) -> [Item] {
        guard items.count < most, !items.contains(where: { $0.id == item.id }), let slot = (0..<most).first(where: { slot in !items.contains { $0.slot == slot } }) else { return items }
        var item = item
        item.slot = slot
        return items + [item]
    }

    // MARK: - Histories

    struct Series: Identifiable, Sendable {
        let item: Item
        /// Every play, oldest first; never empty.
        let times: [Date]
        /// Plays in each of `Comparison.monthStarts`.
        let months: [Int]
        /// Oldest first.
        let milestones: [Milestone]
        let playsLastYear: Int
        var imageURL: String?

        var id: String { item.id }
        var first: Date { times[0] }
        var firstMonth: Int { months.firstIndex { $0 > 0 } ?? 0 }
        /// The earliest of the months with the most plays.
        var busiestMonth: Int { months.indices.max { (months[$0], $1) < (months[$1], $0) } ?? 0 }

        /// Plays up to and including `date`.
        func total(at date: Date) -> Int { SideBySide.count(in: times, through: date) }
    }

    struct Milestone: Sendable, Equatable {
        let plays: Int
        let date: Date
    }

    struct Comparison: Sendable {
        let historyStart: Date
        let now: Date
        /// The first moment of every month from the start of the history to now.
        let monthStarts: [Date]
        /// 1 when the history starts part-way through its first month, which then can't count toward an average.
        let firstWholeMonth: Int
        /// In the order chosen.
        let series: [Series]
        /// Chosen, but with no plays in the history.
        let missing: [Item]
    }

    /// `history` must be ascending with canonical names. nil when it is empty.
    static func compare(_ items: [Item], history: [ScrobbleSnapshot], now: Date, calendar: Calendar = AppCalendars.listening) -> Comparison? {
        guard let start = history.first?.playedAt, let firstMonth = calendar.dateInterval(of: .month, for: start)?.start else { return nil }
        var monthStarts = [firstMonth]
        while let next = calendar.date(byAdding: .month, value: monthStarts.count, to: firstMonth), next <= now { monthStarts.append(next) }
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: now) ?? now
        var series: [Series] = [], missing: [Item] = []
        for item in items {
            let plays = Self.plays(of: item, in: history)
            guard !plays.isEmpty else { missing.append(item); continue }
            let times = plays.map(\.playedAt)
            var months = [Int](repeating: 0, count: monthStarts.count), month = 0
            for time in times {
                while month + 1 < monthStarts.count, time >= monthStarts[month + 1] { month += 1 }
                months[month] += 1
            }
            series.append(Series(
                item: item, times: times, months: months,
                milestones: MilestonesEngine.fetchForEntity(scrobblesSortedAscending: plays, referenceDate: now).achieved.reversed().map { Milestone(plays: $0.milestone, date: $0.achievedAt) },
                playsLastYear: times.count - count(in: times, through: yearAgo)
            ))
        }
        let startsWhole = calendar.isDate(start, inSameDayAs: firstMonth)
        return Comparison(historyStart: start, now: now, monthStarts: monthStarts, firstWholeMonth: startsWhole ? 0 : 1, series: series, missing: missing)
    }

    /// The plays the item's own page counts: an album takes songs credited to its artist with a guest, a compilation takes every artist,
    /// and a song counts on every album it is on.
    static func plays(of item: Item, in history: [ScrobbleSnapshot]) -> [ScrobbleSnapshot] {
        let key = TextNormalization.artistIdentityKey(item.artist)
        // Each name is judged once, however many plays carry it.
        var artists: [String: Bool] = [:], names: [String: Bool] = [:]
        func remembered(_ value: String, in memo: inout [String: Bool], _ test: (String) -> Bool) -> Bool {
            if let known = memo[value] { return known }
            let answer = test(value)
            memo[value] = answer
            return answer
        }
        return history.filter { play in
            guard remembered(play.artistName, in: &artists, {
                item.kind == .album ? TextNormalization.trackMatchesArtistContext(trackArtist: $0, context: item.artist) : TextNormalization.artistIdentityKey($0) == key
            }) else { return false }
            switch item.kind {
            case .artist: return true
            case .album: return remembered(play.albumName, in: &names) { NameKeys.albumMatches($0, item.name, artist: item.artist) }
            case .track: return remembered(play.trackName, in: &names) { NameKeys.same($0, item.name) }
            }
        }
    }

    /// How many of `times` (ascending) are at or before `date`.
    static func count(in times: [Date], through date: Date) -> Int {
        var low = 0, high = times.count
        while low < high {
            let middle = (low + high) / 2
            if times[middle] <= date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: - Lines

    enum Smoothing: Int, Codable, CaseIterable, Identifiable, Sendable {
        case none = 1, three = 3, six = 6, twelve = 12
        var id: Self { self }
        var label: String { self == .none ? "Exact months" : "\(rawValue)-month average" }
    }

    struct MonthPoint: Sendable, Equatable {
        /// Index in `Comparison.monthStarts`.
        let month: Int
        let plays: Double
    }

    /// Plays a month from the item's first month on. With an average, each point is the mean of that month and the ones before it, and only
    /// whole months count, so a month still under way doesn't look like a drop.
    static func monthly(_ series: Series, in comparison: Comparison, smoothing: Smoothing) -> [MonthPoint] {
        let size = smoothing.rawValue
        if size == 1 { return (series.firstMonth..<series.months.count).map { MonthPoint(month: $0, plays: Double(series.months[$0])) } }
        let start = max(series.firstMonth, comparison.firstWholeMonth + size - 1), end = series.months.count - 1
        guard start < end else { return [] }
        return (start..<end).map { MonthPoint(month: $0, plays: Double(series.months[($0 - size + 1)...$0].reduce(0, +)) / Double(size)) }
    }

    // MARK: - Who passed whom

    struct LeadChange: Sendable, Equatable {
        let leader: Item
        let passed: Item
        let date: Date
    }

    /// For each pair, the last time one went past the other, newest first. A change in the opening plays says nothing, so the one passed must
    /// have had a twentieth of its plays by then (and at least 5).
    static func leadChanges(_ series: [Series]) -> [LeadChange] {
        var changes: [LeadChange] = []
        for (index, a) in series.enumerated() {
            for b in series.dropFirst(index + 1) {
                guard let change = lastChange(a, b), change.passed == a.item || change.passed == b.item else { continue }
                let passed = change.passed == a.item ? a : b
                if passed.total(at: change.date) >= max(5, passed.times.count / 20) { changes.append(change) }
            }
        }
        return changes.sorted { $0.date > $1.date }
    }

    private static func lastChange(_ a: Series, _ b: Series) -> LeadChange? {
        var i = 0, j = 0, leader = 0
        var last: LeadChange?
        while i < a.times.count || j < b.times.count {
            let date = min(i < a.times.count ? a.times[i] : .distantFuture, j < b.times.count ? b.times[j] : .distantFuture)
            while i < a.times.count, a.times[i] == date { i += 1 }
            while j < b.times.count, b.times[j] == date { j += 1 }
            let ahead = (i - j).signum()
            guard ahead != 0, ahead != leader else { continue }
            if leader != 0 { last = LeadChange(leader: ahead > 0 ? a.item : b.item, passed: ahead > 0 ? b.item : a.item, date: date) }
            leader = ahead
        }
        return last
    }

    /// Items already played in the first 30 days of the history, whose real first play may be older than it.
    static func knownFromTheStart(_ comparison: Comparison) -> [Item] {
        comparison.series.filter { $0.first < comparison.historyStart.addingTimeInterval(30 * 86400) }.map(\.item)
    }

    // MARK: - Loading

    static func load(_ items: [Item], container: ModelContainer, now: Date = Date()) async throws -> Comparison? {
        try await offMain(priority: .userInitiated) {
            let history = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            guard let made = compare(items, history: history, now: now) else { return nil }
            let context = ModelContext(container)
            let series = made.series.map { one in
                var one = one
                one.imageURL = picture(of: one.item, history: history, context: context)
                return one
            }
            return Comparison(historyStart: made.historyStart, now: made.now, monthStarts: made.monthStarts, firstWholeMonth: made.firstWholeMonth, series: series, missing: made.missing)
        }
    }

    private static func picture(of item: Item, history: [ScrobbleSnapshot], context: ModelContext) -> String? {
        // An artist's plays carry album covers, which are no picture of the artist.
        let fallback = item.kind == .artist ? nil : TextNormalization.firstNonPlaceholderImage(plays(of: item, in: history).reversed().map(\.imageURL))
        let lookup = (try? ImageResolutionEngine.imageLookup(for: item.target, context: context)) ?? [:]
        return ImageResolutionEngine.effectiveImageURL(for: item.target, lookup: lookup, fallbackURL: fallback)
    }

    /// The most played of a kind, to start from.
    static func topItems(_ kind: Kind, count: Int, container: ModelContainer) async -> [Item] {
        let found = await GlobalSearchIndex.shared.current(container: container).values(kind.searchKind).sorted { ($0.playCount, $1.title) > ($1.playCount, $0.title) }
        return found.lazy.compactMap { Item($0) }.prefix(count).reduce(into: []) { $0 = adding($1, to: $0) }
    }
}

/// Asks the window to show the comparison tool started with one item ("Compare with…" in an item's menu). Each window has its own.
@MainActor
@Observable
final class SideBySideRouter {
    struct Request: Equatable {
        let id = UUID()
        let item: SideBySide.Item
    }

    /// The latest request. It stays here once taken, so everything watching for a new one sees it arrive.
    private(set) var request: Request?
    @ObservationIgnored private var takenID: UUID?

    func show(_ item: SideBySide.Item) { request = Request(item: item) }

    /// The item asked for, once: nil when there is nothing new.
    func take() -> SideBySide.Item? {
        guard let request, request.id != takenID else { return nil }
        takenID = request.id
        return request.item
    }
}
