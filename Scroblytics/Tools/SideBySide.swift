import Foundation
import Observation
import SwiftData

/// Compares the listening histories of two to five artists, albums or songs. Everything is worked out from the saved history. Only `Closest`
/// asks Last.fm anything, and only when it is chosen.
enum SideBySide {
    /// The tool's name, everywhere it is shown (Help included): change it here only.
    static let toolName = "Head to Head"
    static let symbol = "chart.xyaxis.line"
    static let toolId = "sidebyside"
    static let fewest = 2
    /// What the line of every play is called.
    static let libraryName = "Full library"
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
        var series: [Series]
        /// Chosen, but with no plays in the history.
        let missing: [Item]
        /// Every play in the history, to compare them against. It is not one of the items: it leads nobody and swaps with nobody.
        var library: Series?
        /// The days each pair was played on, for every pair.
        var shared: [Shared] = []
    }

    /// `history` must be ascending with canonical names. nil when it is empty. `findsShared` is off where the days two share aren't needed.
    static func compare(_ items: [Item], history: [ScrobbleSnapshot], now: Date, findsShared: Bool = true, calendar: Calendar = AppCalendars.listening) -> Comparison? {
        guard let start = history.first?.playedAt, let firstMonth = calendar.dateInterval(of: .month, for: start)?.start else { return nil }
        var monthStarts = [firstMonth]
        while let next = calendar.date(byAdding: .month, value: monthStarts.count, to: firstMonth), next <= now { monthStarts.append(next) }
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: now) ?? now
        var series: [Series] = [], missing: [Item] = []
        func made(_ item: Item, _ plays: [ScrobbleSnapshot]) -> Series {
            let times = plays.map(\.playedAt)
            var months = [Int](repeating: 0, count: monthStarts.count), month = 0
            for time in times {
                while month + 1 < monthStarts.count, time >= monthStarts[month + 1] { month += 1 }
                months[month] += 1
            }
            return Series(
                item: item, times: times, months: months,
                milestones: MilestonesEngine.fetchForEntity(scrobblesSortedAscending: plays, referenceDate: now).achieved.reversed().map { Milestone(plays: $0.milestone, date: $0.achievedAt) },
                playsLastYear: times.count - count(in: times, through: yearAgo)
            )
        }
        var positions: [(item: Item, positions: [Int])] = []
        for item in items {
            let found = Self.positions(of: item, in: history)
            if found.isEmpty { missing.append(item); continue }
            series.append(made(item, found.map { history[$0] }))
            positions.append((item, found))
        }
        let library = made(Item(kind: .artist, artist: "", name: libraryName), history)
        let startsWhole = calendar.isDate(start, inSameDayAs: firstMonth)
        return Comparison(historyStart: start, now: now, monthStarts: monthStarts, firstWholeMonth: startsWhole ? 0 : 1, series: series, missing: missing, library: library,
                          shared: findsShared ? shared(positions, history: history, calendar: calendar) : [])
    }

    /// The plays the item's own page counts: an album takes songs credited to its artist with a guest, a compilation takes every artist,
    /// and a song counts on every album it is on.
    static func plays(of item: Item, in history: [ScrobbleSnapshot]) -> [ScrobbleSnapshot] { positions(of: item, in: history).map { history[$0] } }

    /// The same plays, as indices in `history`.
    static func positions(of item: Item, in history: [ScrobbleSnapshot]) -> [Int] {
        let key = TextNormalization.artistIdentityKey(item.artist)
        // Each name is judged once, however many plays carry it.
        var artists: [String: Bool] = [:], names: [String: Bool] = [:]
        func remembered(_ value: String, in memo: inout [String: Bool], _ test: (String) -> Bool) -> Bool {
            if let known = memo[value] { return known }
            let answer = test(value)
            memo[value] = answer
            return answer
        }
        return history.indices.filter { index in
            let play = history[index]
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

    // MARK: - Pace

    struct Pace: Sendable, Equatable {
        /// Plays a month over the last three whole months.
        let now: Double
        /// The same over the three before them; nil when the history doesn't hold them all.
        let before: Double?

        var nowText: String { SideBySide.rateText(now) }
        /// Compares the figures as they are shown, so it never says "up from" the same number.
        var changeText: String? {
            guard let before else { return nil }
            let text = SideBySide.rateText(before)
            return text == nowText ? "same as before" : "\(now > before ? "up" : "down") from \(text)"
        }
    }

    static let paceMonths = 3

    /// Plays a month over `months` whole months, leaving out the month under way and the `skipping` before it. nil when the history is shorter.
    static func rate(_ series: Series, in comparison: Comparison, months: Int, skipping: Int = 0) -> Double? {
        let end = series.months.count - 1 - skipping
        guard end - months >= comparison.firstWholeMonth else { return nil }
        return Double(series.months[(end - months)..<end].reduce(0, +)) / Double(months)
    }

    static func pace(_ series: Series, in comparison: Comparison) -> Pace? {
        rate(series, in: comparison, months: paceMonths).map { Pace(now: $0, before: rate(series, in: comparison, months: paceMonths, skipping: paceMonths)) }
    }

    /// "42", or "1.3" for a slow pace, where a whole number would hide the difference.
    static func rateText(_ rate: Double) -> String { rate.formatted(.number.precision(.fractionLength(0...(rate < 9.95 ? 1 : 0)))) }

    struct CatchUp: Sendable, Equatable {
        let chaser: Item
        let leader: Item
        let behind: Int
        /// How many more plays a month the one behind gets.
        let gain: Double
        let date: Date
    }

    /// Who would pass whom within a year if both kept up their pace, soonest first. A few busy weeks foretell little, so the one behind must
    /// have been gaining over the last 3 and the last 12 whole months, and the slower of the two gains counts. Tried on past months of a
    /// real history, that came true clearly more often than the last 3 months alone.
    static func catchUps(_ comparison: Comparison) -> [CatchUp] {
        var found: [CatchUp] = []
        for leader in comparison.series {
            for chaser in comparison.series where chaser.id != leader.id {
                let behind = leader.times.count - chaser.times.count
                guard behind > 0,
                      let lately = rate(chaser, in: comparison, months: paceMonths), let leaderLately = rate(leader, in: comparison, months: paceMonths),
                      let year = rate(chaser, in: comparison, months: 12), let leaderYear = rate(leader, in: comparison, months: 12) else { continue }
                let gain = min(lately - leaderLately, year - leaderYear)
                // Fewer than three plays gained in the three months is no trend.
                guard gain * Double(paceMonths) > 2.99 else { continue }
                let months = Double(behind + 1) / gain
                guard months <= 12 else { continue }
                found.append(CatchUp(chaser: chaser.item, leader: leader.item, behind: behind, gain: gain, date: comparison.now.addingTimeInterval(months * 30.44 * 86400)))
            }
        }
        return found.sorted { $0.date < $1.date }
    }

    // MARK: - Swaps

    /// A stretch of months in which one item was clearly rising while another was clearly falling.
    struct Swap: Sendable, Equatable {
        /// Indices in `Comparison.monthStarts`: the change runs from the first to the last.
        let from: Int
        let through: Int
        let riser: Item
        let faller: Item
        /// Plays a month at each end, averaged over that month and the two before it.
        let rose: ClosedRange<Double>
        let fell: ClosedRange<Double>

        var size: Double { rose.upperBound - rose.lowerBound + fell.upperBound - fell.lowerBound }
    }

    struct SwapPair: Sendable, Equatable {
        let a: Item
        let b: Item
        /// Oldest first.
        let swaps: [Swap]

        var biggest: Swap? { swaps.max { $0.size < $1.size } }
        var ids: Set<String> { [a.id, b.id] }
    }

    /// The pair that swapped most often (then most strongly), of those with `focus` in them when one is given. nil when none ever did.
    static func mostSwaps(_ comparison: Comparison, focus: String? = nil) -> SwapPair? {
        let trends = comparison.series.map { (series: $0, trend: trend($0, in: comparison)) }
        var best: SwapPair?, bestSize = 0.0
        for (index, a) in trends.enumerated() {
            for b in trends.dropFirst(index + 1) where focus == nil || focus == a.series.id || focus == b.series.id {
                let found = swaps(a.series.item, a.trend, b.series.item, b.trend), size = found.reduce(0) { $0 + $1.size }
                guard !found.isEmpty, (found.count, size) > (best?.swaps.count ?? 0, bestSize) else { continue }
                best = SwapPair(a: a.series.item, b: b.series.item, swaps: found)
                bestSize = size
            }
        }
        return best
    }

    private struct Trend {
        /// For each month, the average of it and the two before it; nil where those aren't all whole months.
        let averages: [Double?]
        /// Which way the average was going from the month before to this one: 1, -1, or 0 when steady.
        var direction: [Int]
        /// The least change that counts, in plays a month: a track is played far less than an artist, and a wobble in a much played one
        /// can be larger than all there is to another.
        let least: Double

        /// Whether going from one average to another is a clear change: enough plays, and at least a quarter.
        func isClear(from before: Double, to now: Double) -> Bool { abs(now - before) >= least && abs(now - before) >= 0.25 * max(now, before) }
    }

    private static func trend(_ series: Series, in comparison: Comparison) -> Trend {
        let count = series.months.count, span = paceMonths
        let averages = (0..<count).map { month -> Double? in
            guard month - span + 1 >= comparison.firstWholeMonth, month < count - 1 else { return nil }
            return Double(series.months[(month - span + 1)...month].reduce(0, +)) / Double(span)
        }
        let peak = averages.compactMap(\.self).max() ?? 0, fewest: Double = series.item.kind == .artist ? 4 : series.item.kind == .album ? 2 : 1
        var trend = Trend(averages: averages, direction: [], least: max(fewest, 0.15 * peak))
        // Against the three months before, which share no plays with these. Small wobbles are left out.
        let turns = averages.indices.map { month -> Int in
            guard month >= span, let now = averages[month], let before = averages[month - span] else { return 0 }
            return trend.isClear(from: before, to: now) ? (now > before ? 1 : -1) : 0
        }
        var direction = [Int](repeating: 0, count: count), painted = 0, month = 0
        while month < count {
            guard turns[month] != 0 else { month += 1; continue }
            var last = month
            while last + 1 < count, turns[last + 1] == turns[month] { last += 1 }
            // A change over three months began three months earlier, but never before the turn that came first.
            for step in max(month - span + 1, painted + 1)...last { direction[step] = turns[month] }
            painted = last
            month = last + 1
        }
        trend.direction = direction
        return trend
    }

    private static func swaps(_ a: Item, _ first: Trend, _ b: Item, _ second: Trend) -> [Swap] {
        var found: [Swap] = [], month = 1
        let count = first.direction.count
        while month < count {
            guard first.direction[month] * second.direction[month] == -1 else { month += 1; continue }
            var last = month
            while last + 1 < count, first.direction[last + 1] == first.direction[month], second.direction[last + 1] == second.direction[month] { last += 1 }
            let aRises = first.direction[month] > 0, (up, down) = aRises ? (first, second) : (second, first)
            // The two stretches rarely match exactly. Of what they share, take the part with the most change, the shortest if several have it,
            // which leaves off months at either end when nothing moved. Within it both must have clearly changed: two turns that only
            // brush past each other are no swap.
            var most: Swap?
            for start in (month - 1)..<last {
                for end in (start + 1)...last {
                    guard let low = up.averages[start], let high = up.averages[end], let top = down.averages[start], let bottom = down.averages[end],
                          high > low, top > bottom, up.isClear(from: low, to: high), down.isClear(from: top, to: bottom) else { continue }
                    let swap = Swap(from: start, through: end, riser: aRises ? a : b, faller: aRises ? b : a, rose: low...high, fell: bottom...top)
                    let gain = swap.size - (most?.size ?? 0)
                    if gain > 1e-9 || (gain > -1e-9 && end - start < most.map { $0.through - $0.from } ?? .max) { most = swap }
                }
            }
            if let most { found.append(most) }
            month = last + 1
        }
        return found
    }

    /// Items already played in the first 30 days of the history, whose real first play may be older than it.
    static func knownFromTheStart(_ comparison: Comparison) -> [Item] {
        comparison.series.filter { $0.first < comparison.historyStart.addingTimeInterval(30 * 86400) }.map(\.item)
    }

    // MARK: - Loading

    static func load(_ items: [Item], container: ModelContainer, now: Date = Date()) async throws -> Comparison? {
        try await offMain(priority: .userInitiated) {
            let history = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            guard var made = compare(items, history: history, now: now) else { return nil }
            let context = ModelContext(container)
            made.series = made.series.map { one in
                var one = one
                one.imageURL = picture(of: one.item, history: history, context: context)
                return one
            }
            return made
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

    /// How many items the ways to get started choose.
    static let starters = 3
    /// Fewer plays than this make hardly a line at all, so the app chooses such an item itself only when there is nothing better.
    static let enoughPlays = 10

    /// Any few of a kind that have been played enough.
    static func randomItems(_ kind: Kind, count: Int, container: ModelContainer) async -> [Item] {
        var random = SystemRandomNumberGenerator()
        return randomItems(from: await GlobalSearchIndex.shared.current(container: container).values(kind.searchKind), count: count, using: &random)
    }

    static func randomItems(from found: [SearchResult], count: Int, using random: inout some RandomNumberGenerator) -> [Item] {
        let shuffled = found.shuffled(using: &random)
        return (shuffled.filter { $0.playCount >= enoughPlays } + shuffled.filter { $0.playCount < enoughPlays })
            .lazy.compactMap { Item($0) }.prefix(count).reduce(into: []) { $0 = adding($1, to: $0) }
    }
}

// MARK: - Closest matches

extension SideBySide {
    /// What in the library is most like one item, by Last.fm's similar artists and tracks. Last.fm has no similar albums, so an album is
    /// matched with the most played album of each similar artist.
    struct Closest: Sendable {
        /// Last.fm's answers. The real ones are remembered for a month; checks use stand-ins. A failure is thrown, never an empty answer.
        let similarArtists: @Sendable (String) async throws -> [SimilarArtist]
        let similarTracks: @Sendable (_ artist: String, _ track: String) async throws -> [SimilarTrack]

        struct NoAccount: LocalizedError {
            var errorDescription: String? { "Connect Last.fm in Settings to look up similar artists." }
        }

        init(similarArtists: @escaping @Sendable (String) async throws -> [SimilarArtist], similarTracks: @escaping @Sendable (String, String) async throws -> [SimilarTrack]) {
            self.similarArtists = similarArtists
            self.similarTracks = similarTracks
        }

        /// Shares the Artist Map's saved answers, so an artist that is on the map needs no lookup.
        init(container: ModelContainer) {
            let store = SimilarityCacheStore(modelContainer: container)
            let provider = LastfmCredentialsStore.load().map { LastfmSimilarityProvider(client: LastfmAPIClient(apiKey: $0.apiKey, username: $0.username), store: store) }
            self.init(
                similarArtists: { artist in
                    try await Self.answer(for: artist, from: provider ?? ArtistMapSavedProvider(store: store))
                },
                similarTracks: { artist, track in
                    guard let provider else { throw NoAccount() }
                    return try await provider.similarTracks(artist: artist, track: track)
                }
            )
        }

        /// The saved answer, else a new one, else (when that fails) one that is out of date.
        static func answer(for artist: String, from provider: any ArtistMapNeighborProviding) async throws -> [SimilarArtist] {
            if let saved = await provider.savedNeighbors(of: artist) { return saved }
            do {
                return try await provider.fetchNeighbors(of: artist)
            } catch {
                if let stale = await provider.staleNeighbors(of: artist) { return stale }
                throw error is ArtistMapSavedProvider.NoAccount ? NoAccount() : error
            }
        }

        /// Up to `count` items of `seed`'s kind, closest first. Empty when nothing similar is in the library.
        func items(to seed: Item, count: Int, library: GlobalSearchEngine.Candidates) async throws -> [Item] {
            guard !TextNormalization.isCompilationArtist(seed.artist) else { return [] }
            var tracks: [Item] = [], trackFailure: Error?
            if seed.kind == .track {
                do { tracks = SideBySide.closestTracks(to: seed, similar: try await similarTracks(seed.artist, seed.name), in: library.tracks, count: count) } catch { trackFailure = error }
                if tracks.count == count { return tracks }
            }
            // Last.fm knows few similar tracks for many songs: similar artists make up the rest.
            do {
                let more = SideBySide.closestByArtist(to: seed, similar: try await similarArtists(seed.artist), in: library.values(seed.kind.searchKind), count: count)
                if more.isEmpty, tracks.isEmpty, let trackFailure { throw trackFailure }
                return Array((tracks + more.filter { one in !tracks.contains { $0.id == one.id } }).prefix(count))
            } catch {
                if tracks.isEmpty { throw error }
                return tracks
            }
        }
    }

    private static func closestFirst<T>(_ similar: [T], match: (T) -> Double) -> [T] {
        similar.enumerated().sorted { (match($0.element), $1.offset) > (match($1.element), $0.offset) }.map(\.element)
    }

    /// Those played enough, and then, only to make up the number, the rest.
    private static func firstChoices(_ ranked: [SearchResult], count: Int) -> [Item] {
        (ranked.filter { $0.playCount >= enoughPlays } + ranked.filter { $0.playCount < enoughPlays }).lazy.compactMap { Item($0) }.prefix(count).map { $0 }
    }

    /// Each similar artist, or its most played album or track, closest first.
    static func closestByArtist(to seed: Item, similar: [SimilarArtist], in found: [SearchResult], count: Int) -> [Item] {
        let wanted = Set(similar.map { ArtistMapNames.key($0.name) }).subtracting([ArtistMapNames.key(seed.artist), ""])
        var best: [String: SearchResult] = [:]
        for one in found {
            guard let item = Item(one) else { continue }
            let key = ArtistMapNames.key(item.artist)
            guard wanted.contains(key) else { continue }
            if let known = best[key], (known.playCount, one.title) >= (one.playCount, known.title) { continue }
            best[key] = one
        }
        return firstChoices(closestFirst(similar, match: \.match).compactMap { best.removeValue(forKey: ArtistMapNames.key($0.name)) }, count: count)
    }

    static func closestTracks(to seed: Item, similar: [SimilarTrack], in found: [SearchResult], count: Int) -> [Item] {
        func key(_ artist: String, _ track: String) -> String { ArtistMapNames.key(artist) + "\u{1F}" + TextNormalization.normalizeTrackTitle(track) }
        let wanted = Set(similar.map { key($0.artist, $0.name) }).subtracting([key(seed.artist, seed.name)])
        var best: [String: SearchResult] = [:]
        for one in found {
            guard let track = one.track else { continue }
            let key = key(track.artist, track.name)
            guard wanted.contains(key) else { continue }
            if let known = best[key], (known.playCount, one.title) >= (one.playCount, known.title) { continue }
            best[key] = one
        }
        return firstChoices(closestFirst(similar, match: \.match).compactMap { best.removeValue(forKey: key($0.artist, $0.name)) }, count: count)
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
