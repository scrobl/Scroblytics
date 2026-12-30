import Foundation
import os

/// Identity of one row in a query's universe. For an artist the `name` is the
/// artist; for an album, the album title (with its `artist`); for a track, the
/// track title (with its `artist`). Raw scrobble strings, matching how the
/// existing engines (Fading Favorites, Milestones…) already group — checked
/// against real data: raw and case-normalized grouping give the same 10,920
/// tracks.
struct QueryEntityID: Hashable, Sendable {
    let target: QueryTarget
    let artist: String
    let name: String
    /// A scrobble is one play: its time (seconds since 1970) is what tells two plays of the same track apart. 0 for every other target.
    var at: Double = 0
    /// And for plays of one track in the very same second, which one this is (`ScrobbleSnapshot.twin`).
    var twin: Int = 0
}

struct QueryEntity: Identifiable, Hashable, Sendable {
    let id: QueryEntityID
    var target: QueryTarget { id.target }
    var artist: String { id.artist }
    var name: String { id.name }
}

/// The read-only copies of background-resolved data a run reads (each built on
/// the main actor from the same stores the existing screens use). A field
/// answers `.pending` for anything its snapshot hasn't resolved yet.
/// Album groups (the fuzzy merge of an album's name variants) cost about a second to build for
/// a whole library, so they are built once per distinct scope and reused across runs. A scope
/// is a contiguous slice of one sorted library, so (count, first, last) identifies it.
final class TurnoverGroupCache: @unchecked Sendable {
    private struct Entry {
        let key: [Double]
        let separated: Set<String>
        let compilationNames: Set<String>
        /// `AlbumTrackDecisionBook.version` the groups were made with (they carry the person's "same song" decisions).
        let decisionVersion: Int
        let groups: [String: [AlbumGroup]]
    }

    private let lock = NSLock()
    /// The last two, newest first: a query over a period can also ask about the whole history (`albumDuration`).
    private var entries: [Entry] = []

    /// `separating`: the editions counted on their own (`AlbumTurnoverEngine.Snapshot.separateEditions`). `compilations`: the album names
    /// Query files under "Various Artists" (`QueryCompilationIndex.names`), whose plays are grouped there as one album, as Query's rows are.
    func groups(for scrobbles: [ScrobbleSnapshot], separating: Set<String> = [], compilations: Set<String> = []) -> [String: [AlbumGroup]] {
        lock.lock(); defer { lock.unlock() }
        let first: Double = scrobbles.first?.playedAt.timeIntervalSince1970 ?? 0
        let last: Double = scrobbles.last?.playedAt.timeIntervalSince1970 ?? 0
        let k: [Double] = [Double(scrobbles.count), first, last]
        let decisions = AlbumTrackDecisions.current.version
        if let at = entries.firstIndex(where: { $0.key == k && $0.separated == separating && $0.compilationNames == compilations && $0.decisionVersion == decisions }) {
            let hit = entries.remove(at: at)
            entries.insert(hit, at: 0)
            return hit.groups
        }
        let cached: [String: [AlbumGroup]]
        if compilations.isEmpty {
            cached = AlbumTurnoverEngine.buildGroupsByArtist(scrobbles: scrobbles, separateEditions: separating)
        } else {
            let va = TextNormalization.variousArtistsLabel
            let byArtist = Dictionary(grouping: scrobbles.filter { !$0.albumName.isEmpty }) { compilations.contains($0.albumName) ? va : $0.artistName }
            cached = byArtist.mapValues { plays in
                AlbumTurnoverEngine.buildAlbumGroups(from: plays, separateEditions: separating, filedUnder: compilations.contains(plays[0].albumName) ? va : nil)
            }
        }
        entries.insert(Entry(key: k, separated: separating, compilationNames: compilations, decisionVersion: decisions, groups: cached), at: 0)
        if entries.count > 2 { entries.removeLast() }
        return cached
    }
}

/// The albums Query shows as one row under "Various Artists": every album name the compilation rule counts as a compilation over the
/// whole history (as the album page and an artist's "Appears on" decide it, so the period never moves an album in or out). As in Top
/// Charts, every spelling and edition name of one compilation is the same row, named by its most played spelling. Kept until any play's
/// artist or album name, or the compilation choices, change (`cacheKey`).
struct QueryCompilationIndex: Sendable {
    /// Every album name (as scrobbled) that belongs to a compilation.
    var names: Set<String> = []
    /// Each of those names → the row's name (the compilation's most played spelling).
    var rowName: [String: String] = [:]
    /// Each row's name → the artists on it, most played first.
    var artists: [String: [String]] = [:]

    /// The (artist, name) of the album row a play of `album` by `artist` belongs to.
    func albumRow(artist: String, album: String) -> (artist: String, name: String) {
        guard let row = rowName[album] else { return (artist, album) }
        return (TextNormalization.variousArtistsLabel, row)
    }

    static let empty = QueryCompilationIndex()

    /// What an index is built from: every play's artist and album name (in order) and the compilation choices. The plays are
    /// fingerprinted in full, because two different lists can share a count and first and last play (the plays as scrobbled and the
    /// same plays with name corrections applied, or a sync that renames an album in the middle).
    struct CacheKey: Hashable, Sendable {
        let count: Int
        let fingerprint: Int
        let book: Int
    }

    static func cacheKey(for plays: [ScrobbleSnapshot], book: CompilationBook = Compilations.current) -> CacheKey {
        var hasher = Hasher()
        for play in plays {
            hasher.combine(play.artistName)
            hasher.combine(play.albumName)
        }
        return CacheKey(count: plays.count, fingerprint: hasher.finalize(), book: book.version)
    }

    /// The last few indexes built, newest first: screens ask for the plays as scrobbled, with corrections, and for Query's period, so
    /// one slot would keep rebuilding.
    private static let cache = OSAllocatedUnfairLock<[(key: CacheKey, index: QueryCompilationIndex)]>(initialState: [])
    static let cacheSize = 4
    #if DEBUG
    /// How many times an index was built rather than reused (for the checks).
    static let builds = OSAllocatedUnfairLock(initialState: 0)
    #endif

    static func index(for plays: [ScrobbleSnapshot]) -> QueryCompilationIndex {
        let book = Compilations.current
        let key = cacheKey(for: plays, book: book)
        let hit: QueryCompilationIndex? = cache.withLock { entries in
            guard let at = entries.firstIndex(where: { $0.key == key }) else { return nil }
            let entry = entries.remove(at: at)
            entries.insert(entry, at: 0)
            return entry.index
        }
        if let hit { return hit }
        let index = build(plays, book: book)
        #if DEBUG
        builds.withLock { $0 += 1 }
        #endif
        cache.withLock { entries in
            entries.removeAll { $0.key == key }
            entries.insert((key, index), at: 0)
            if entries.count > cacheSize { entries.removeLast(entries.count - cacheSize) }
        }
        return index
    }

    static func build(_ plays: [ScrobbleSnapshot], book: CompilationBook = Compilations.current) -> QueryCompilationIndex {
        let compilations = AlbumTurnoverEngine.compilationAlbums(in: plays, book: book)
        guard !compilations.isEmpty else { return .empty }
        var normalized: [String: String] = [:]
        var spellings: [String: [String: Int]] = [:]   // compilation → spelling → plays
        var artistPlays: [String: [String: Int]] = [:] // compilation → artist → plays
        for play in plays where !play.albumName.isEmpty {
            let norm = normalized[play.albumName] ?? {
                let n = TextNormalization.normalizeAlbumName(play.albumName)
                normalized[play.albumName] = n
                return n
            }()
            guard compilations.contains(norm) else { continue }
            spellings[norm, default: [:]][play.albumName, default: 0] += 1
            artistPlays[norm, default: [:]][play.artistName, default: 0] += 1
        }
        func ranked(_ counts: [String: Int]) -> [String] {
            counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        }
        var index = QueryCompilationIndex()
        for (norm, names) in spellings {
            let row = ranked(names)[0]
            for name in names.keys { index.names.insert(name); index.rowName[name] = row }
            index.artists[row] = ranked(artistPlays[norm] ?? [:])
        }
        return index
    }
}

struct QuerySnapshots: Sendable {
    var popularity: PopularitySnapshot = .empty
    var durations: DurationEngine.Snapshot = .empty
    var bpm: BPMEngine.Snapshot = .empty
    var releaseDates: ReleaseDateEngine.Snapshot = .empty
    var turnover: AlbumTurnoverEngine.Snapshot = .empty
    /// `lovedKey`s of every Last.fm-loved track (`LovedTracksEngine.lovedSet`).
    var lovedKeys: Set<String> = []
    /// Album-agnostic artist/track keys for every locally flagged track.
    var flaggedKeys: Set<String> = []
    var entityTags: EntityTagsSnapshot = .empty
    /// Saved Apple Music library status (Library Gaps); empty where nothing loads it.
    var libraryPresence: LibraryPresenceSnapshot = .empty
    /// What Apple Music knows about each song (date added, genre), from the saved read of the library; empty until it has been read.
    var appleMusic: AppleMusicDetailsSnapshot = .empty
    var playlists: ApplePlaylistsSnapshot = .empty
    /// Where each artist is from (looked up, and as the person corrected it); empty where nothing loads it.
    var origins: QueryOriginSnapshot = .empty
    /// The weather at each hour for the person's home place (Settings › Weather); empty while weather is off or not downloaded.
    var weather: WeatherSnapshot = .empty
    var images: ImageStatusSnapshot = .empty
    var turnoverGroups = TurnoverGroupCache()
    /// Last.fm similarity for a generated candidate pool (Similar Sounds); empty everywhere else.
    var similarity: SimilaritySnapshot = .empty

    static let empty = QuerySnapshots()
}

/// Everything one evaluation reads, plus a per-run memo so a whole-library
/// computation (fading stats at a given window, say) happens once even when a
/// condition, a sort and a column all use it.
///
/// Confined to a single evaluation on a single task, so the unchecked
/// `Sendable` is safe: the cache is never touched concurrently.
final class QueryRun: @unchecked Sendable {
    let target: QueryTarget
    /// "Now" for the run — relative fields (days since, fading windows) are
    /// evaluated at this instant, so a run is reproducible.
    let asOf: Date
    let calendar: Calendar
    /// Ascending by `playedAt` — the precondition the existing engines rely on.
    let scrobbles: [ScrobbleSnapshot]
    /// The whole library, ignoring the query's period — for fields that deliberately look past it.
    let allTimeScrobbles: [ScrobbleSnapshot]
    let snapshots: QuerySnapshots
    /// For a query that finds listening sessions: how many minutes without a play end one.
    let sessionGapMinutes: Double
    /// When set, only these entities are EVALUATED and returned — a pool a tool generated itself (Similar Sounds'
    /// candidates). Deliberately not applied to `universe`: ranks, popularity percentiles and every other
    /// whole-library field still compute against the full library, and the album/tag/image fields that walk the
    /// universe keep seeing it whole. nil = the whole universe.
    let entityScope: Set<QueryEntityID>?
    var popularity: PopularitySnapshot { snapshots.popularity }

    private var memo: [String: Any] = [:]
    private var cellCache: [String: [QueryEntityID: QueryCell]] = [:]

    init(target: QueryTarget, asOf: Date, calendar: Calendar = AppCalendars.listening,
         scrobbles: [ScrobbleSnapshot], allTimeScrobbles: [ScrobbleSnapshot]? = nil, snapshots: QuerySnapshots = .empty,
         entityScope: Set<QueryEntityID>? = nil, sessionGapMinutes: Double = 30) {
        self.target = target
        self.sessionGapMinutes = sessionGapMinutes
        self.entityScope = entityScope
        self.asOf = asOf
        self.calendar = calendar
        // A list of single plays needs each to be told from every other. The period and the play filter keep or leave out plays by their time,
        // so both lists number the plays of a shared second alike.
        self.scrobbles = target == .scrobble ? Self.numberingTwins(scrobbles) : scrobbles
        self.allTimeScrobbles = target == .scrobble ? Self.numberingTwins(allTimeScrobbles ?? scrobbles) : allTimeScrobbles ?? scrobbles
        self.snapshots = snapshots
    }

    /// A history can hold two plays of one song in the very same second (spellings that read as one here, or the same row stored twice).
    /// Each is a play of its own, so they are numbered in the order they come. `plays` is ascending, so they are next to each other; a history
    /// with none is handed back as it is, without being copied.
    private static func numberingTwins(_ plays: [ScrobbleSnapshot]) -> [ScrobbleSnapshot] {
        guard plays.count > 1 else { return plays }
        var numbered = plays
        var first = 0
        /// How many plays of each song the current second has had so far; empty while it has had just one play.
        var seen: [[String]: Int] = [:]
        for index in 1..<plays.count {
            let play = plays[index]
            guard play.playedAt == plays[first].playedAt else {
                first = index
                if !seen.isEmpty { seen = [:] }
                continue
            }
            if seen.isEmpty { seen[[plays[first].artistName, plays[first].trackName]] = 1 }
            let before = seen[[play.artistName, play.trackName], default: 0]
            if play.twin != before { numbered[index].twin = before }
            seen[[play.artistName, play.trackName]] = before + 1
        }
        return numbered
    }

    func memoized<T>(_ key: String, _ build: () -> T) -> T {
        if let hit = memo[key] as? T { return hit }
        let value = build()
        memo[key] = value
        return value
    }

    // MARK: - Compilations

    /// Built the first time an album identity is asked for (artist queries never need it).
    private lazy var compilationIndex = QueryCompilationIndex.index(for: allTimeScrobbles)

    /// The albums this run files under "Various Artists", and who is on each.
    var compilations: QueryCompilationIndex { compilationIndex }

    /// The album row a play belongs to: a compilation's one row under "Various Artists", otherwise its artist and exact album name.
    func albumEntityID(artist: String, album: String) -> QueryEntityID {
        let row = compilationIndex.albumRow(artist: artist, album: album)
        return QueryEntityID(target: .album, artist: row.artist, name: row.name)
    }

    /// The artists to ask about an album row (its release date, tags, popularity, Apple Music): a compilation's own artists, most played
    /// first; otherwise the row's artist.
    func lookupArtists(_ entity: QueryEntity) -> [String] {
        guard entity.target == .album, TextNormalization.isCompilationArtist(entity.artist) else { return [entity.artist] }
        return compilationIndex.artists[entity.name] ?? [entity.artist]
    }

    // MARK: - Universe

    /// Which entity of the run's target a scrobble belongs to (nil when it has
    /// none — an album query skips album-less scrobbles). The ONE grouping rule.
    func entityID(for s: ScrobbleSnapshot) -> QueryEntityID? {
        switch target {
        case .artist: QueryEntityID(target: .artist, artist: s.artistName, name: s.artistName)
        case .album: s.albumName.isEmpty ? nil : albumEntityID(artist: s.artistName, album: s.albumName)
        case .track: QueryEntityID(target: .track, artist: s.artistName, name: s.trackName)
        case .scrobble: entityID(forPlay: s)
        case .session: nil   // a session is found from the history as a whole, not from one play (see `universe`)
        }
    }

    /// Each entity's own in-scope scrobbles (ascending), for fields that wrap an
    /// engine which takes a scrobble list. Built once per run.
    var scrobblesByEntity: [QueryEntityID: [ScrobbleSnapshot]] {
        memoized("scrobblesByEntity") {
            var groups: [QueryEntityID: [ScrobbleSnapshot]] = [:]
            for s in scrobbles { if let id = entityID(for: s) { groups[id, default: []].append(s) } }
            return groups
        }
    }

    /// Every entity of the run's target that has at least one play in scope,
    /// plus the per-entity aggregates every core field reads. Built in ONE pass
    /// over the scrobbles and memoized.
    ///
    /// Grouping keys are the raw scrobble strings — the same grouping the
    /// existing engines use, so a field that wraps one (Fading Favorites) lines
    /// up entity-for-entity with the universe.
    struct Universe: Sendable {
        struct Aggregate: Sendable {
            var plays = 0
            var first: Date
            var last: Date
            /// First real (non-placeholder) artwork URL seen on any of its scrobbles.
            var imageURL: String?
            /// Tracks only: the album it was most often scrobbled under
            /// (alphabetically-first on a tie, so it never depends on iteration order).
            var album: String?
            /// Sessions only: a line saying what the session was (its plays, length, artists), and the artist it is shown with (its most played).
            var summary: String?
            var artist: String?
        }
        /// Sorted by (name, artist) so every run enumerates identically.
        let entities: [QueryEntity]
        let aggregates: [QueryEntityID: Aggregate]
    }

    var universe: Universe {
        memoized("universe") {
            let aggregates = buildAggregates(scrobbles)
            if target == .session { return sessionUniverse() }
            if target == .scrobble {
                // One entity per play, newest first: the order a list of plays is read in, and no name sort over every play.
                let ordered = scrobbles.reversed().compactMap { entityID(for: $0) }.map(QueryEntity.init(id:))
                return Universe(entities: ordered, aggregates: aggregates)
            }
            let entities = aggregates.keys
                .sorted { a, b in
                    let byName = a.name.localizedStandardCompare(b.name)
                    return byName != .orderedSame ? byName == .orderedAscending : a.artist.localizedStandardCompare(b.artist) == .orderedAscending
                }
                .map(QueryEntity.init(id:))
            return Universe(entities: entities, aggregates: aggregates)
        }
    }

    /// For a query that finds sessions: the sessions of the whole history (found with the query's gap) that began among the plays the query
    /// counts, newest first, so a period or a play filter picks sessions by when and where they started.
    private func sessionUniverse() -> Universe {
        let counted = Set(scrobbles.map { entityID(forPlay: $0) })
        let plays = allTimeScrobbles
        var entities: [QueryEntity] = []
        var aggregates: [QueryEntityID: Universe.Aggregate] = [:]
        for session in QueryFieldRegistry.sessionList(self, gapMinutes: sessionGapMinutes).reversed() {
            guard counted.contains(entityID(forPlay: plays[session.first])) else { continue }
            let id = QueryEntityID(target: .session, artist: "", name: "", at: session.start)
            let image = plays[session.first...session.last].first { $0.artistName == session.topArtist && $0.imageURL.map { !TextNormalization.isLastfmPlaceholderImage($0) } == true }?.imageURL
            aggregates[id] = Universe.Aggregate(
                plays: session.last - session.first + 1, first: Date(timeIntervalSince1970: session.start), last: Date(timeIntervalSince1970: session.end),
                imageURL: image, album: nil, summary: QueryFieldRegistry.sessionSummary(session), artist: session.topArtist
            )
            entities.append(QueryEntity(id: id))
        }
        return Universe(entities: entities, aggregates: aggregates)
    }

    /// A play as an entity of a run that finds single plays, whatever this run's own target is.
    func entityID(forPlay s: ScrobbleSnapshot) -> QueryEntityID {
        QueryEntityID(target: .scrobble, artist: s.artistName, name: s.trackName, at: s.playedAt.timeIntervalSince1970, twin: s.twin)
    }

    /// The entities a query is evaluated over: the whole universe, or just `entityScope`'s members of it.
    var evaluationEntities: [QueryEntity] {
        guard let entityScope else { return universe.entities }
        return memoized("evaluationEntities") { universe.entities.filter { entityScope.contains($0.id) } }
    }

    /// Per-entity aggregates over any set of scrobbles — the query's period (the universe) or a
    /// field's own scope. ONE pass, one rule.
    private func buildAggregates<S: Sequence>(_ source: S) -> [QueryEntityID: Universe.Aggregate] where S.Element == ScrobbleSnapshot {
        var aggregates: [QueryEntityID: Universe.Aggregate] = [:]
        if target == .scrobble {
            // One play per entity: its own time, picture and album, with none of the per-album tallying the other targets need (that
            // would allocate a dictionary for every play of a library of a hundred thousand).
            for s in source {
                guard let id = entityID(for: s) else { continue }
                let image = s.imageURL.flatMap { TextNormalization.isLastfmPlaceholderImage($0) ? nil : $0 }
                aggregates[id] = Universe.Aggregate(plays: 1, first: s.playedAt, last: s.playedAt, imageURL: image, album: s.albumName.isEmpty ? nil : s.albumName, summary: nil, artist: nil)
            }
            return aggregates
        }
        var albumCounts: [QueryEntityID: [String: Int]] = [:]
        for s in source {
            guard let id = entityID(for: s) else { continue }
            let image = s.imageURL.flatMap { TextNormalization.isLastfmPlaceholderImage($0) ? nil : $0 }
            if var a = aggregates[id] {
                a.plays += 1
                if s.playedAt < a.first { a.first = s.playedAt }
                if s.playedAt > a.last { a.last = s.playedAt }
                if a.imageURL == nil { a.imageURL = image }
                aggregates[id] = a
            } else {
                aggregates[id] = Universe.Aggregate(plays: 1, first: s.playedAt, last: s.playedAt, imageURL: image, album: nil, summary: nil, artist: nil)
            }
            if target == .track || target == .scrobble, !s.albumName.isEmpty { albumCounts[id, default: [:]][s.albumName, default: 0] += 1 }
        }
        for (id, counts) in albumCounts {
            aggregates[id]?.album = counts.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key
        }
        return aggregates
    }

    // MARK: - Items behind single plays

    /// For a query that finds single plays: each play by its entity id, in one pass (no array per play, as `scrobblesByEntity` would make).
    var playByEntity: [QueryEntityID: ScrobbleSnapshot] {
        memoized("playByEntity") {
            var plays: [QueryEntityID: ScrobbleSnapshot] = [:]
            plays.reserveCapacity(scrobbles.count)
            for s in scrobbles { if let id = entityID(for: s) { plays[id] = s } }
            return plays
        }
    }

    /// The artist, album or track a play (an entity of a single-play run) is of, as the entity of an ordinary run of that kind. nil for an
    /// album-less play at the album level.
    func itemID(_ level: QueryTarget, ofPlay play: QueryEntityID) -> QueryEntityID? {
        guard let s = playByEntity[play] else { return nil }
        switch level {
        case .artist: return QueryEntityID(target: .artist, artist: s.artistName, name: s.artistName)
        case .album: return s.albumName.isEmpty ? nil : albumEntityID(artist: s.artistName, album: s.albumName)
        case .track: return QueryEntityID(target: .track, artist: s.artistName, name: s.trackName)
        case .scrobble: return play
        case .session: return nil
        }
    }

    /// An ordinary run of `level` over the same plays, library and snapshots: what a play's inherited fields are computed on.
    func itemRun(_ level: QueryTarget) -> QueryRun {
        memoized("itemRun.\(level.rawValue)") {
            QueryRun(target: level, asOf: asOf, calendar: calendar, scrobbles: scrobbles, allTimeScrobbles: allTimeScrobbles, snapshots: snapshots)
        }
    }

    // MARK: - Scopes

    /// The dates a scope means for THIS run ("now" = `asOf`). A scope reaching here was validated with
    /// its field, so an invalid one is a programming error, not user input.
    func resolve(_ scope: QueryScope) -> ResolvedScope {
        memoized("scope.\(scope.cacheKey)") {
            guard let range = try? scope.resolve(asOf: asOf, calendar: calendar) else {
                preconditionFailure("scope “\(scope.label)” reached the engine without being validated")
            }
            return range
        }
    }

    /// The library's scrobbles inside `range` (inclusive), a slice of the sorted whole — found by
    /// binary search, so any number of scopes cost almost nothing to cut.
    func scrobbles(in range: ResolvedScope) -> ArraySlice<ScrobbleSnapshot> {
        let all = allTimeScrobbles
        func firstIndex(where predicate: (ScrobbleSnapshot) -> Bool) -> Int {
            var lo = 0, hi = all.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if predicate(all[mid]) { hi = mid } else { lo = mid + 1 }
            }
            return lo
        }
        let start = range.from.map { from in firstIndex { $0.playedAt >= from } } ?? 0
        let end = range.to.map { to in firstIndex { $0.playedAt > to } } ?? all.count
        return all[start..<max(start, end)]
    }

    /// The scrobbles a field with this scope reads: the query's period when nil, else the scope's
    /// range of the whole library.
    func scopedScrobbles(_ scope: QueryScope?) -> ArraySlice<ScrobbleSnapshot> {
        guard let scope else { return scrobbles[...] }
        return scrobbles(in: resolve(scope))
    }

    /// What an ENGINE-backed field (fading, climbing, milestones, turnover) sees under a scope: the
    /// library inside the scope's range, with "now" moved to the range's end — so "Up to a year
    /// ago" runs the engine exactly as it would have run on that day. nil = the query's period at
    /// the run's own "now".
    struct EngineView: Sendable {
        let scrobbles: [ScrobbleSnapshot]
        let asOf: Date
    }

    func engineView(_ scope: QueryScope?) -> EngineView {
        guard let scope else { return EngineView(scrobbles: scrobbles, asOf: asOf) }
        return memoized("engineView.\(scope.cacheKey)") {
            let range = resolve(scope)
            return EngineView(scrobbles: Array(scrobbles(in: range)), asOf: range.to ?? asOf)
        }
    }

    /// Per-entity aggregates over a scope. nil = the query's period (the universe's own).
    func scopedAggregates(_ scope: QueryScope?) -> [QueryEntityID: Universe.Aggregate] {
        guard let scope else { return universe.aggregates }
        return memoized("aggregates.\(scope.cacheKey)") { buildAggregates(scopedScrobbles(scope)) }
    }

    func scopedScrobblesByEntity(_ scope: QueryScope?) -> [QueryEntityID: [ScrobbleSnapshot]] {
        guard let scope else { return scrobblesByEntity }
        return memoized("byEntity.\(scope.cacheKey)") {
            var groups: [QueryEntityID: [ScrobbleSnapshot]] = [:]
            for s in scopedScrobbles(scope) { if let id = entityID(for: s) { groups[id, default: []].append(s) } }
            return groups
        }
    }

    // MARK: - Field cells

    /// Computes a field for any entities not already cached, and returns its
    /// cells for the requested ones. Each (field, parameters) is computed once
    /// per run no matter how many conditions, sorts and columns read it.
    func cells(for resolved: ResolvedField, entities: [QueryEntity]) -> [QueryEntityID: QueryCell] {
        var cache = cellCache[resolved.cacheKey] ?? [:]
        let missing = entities.filter { cache[$0.id] == nil }
        if !missing.isEmpty {
            let computed: [QueryEntityID: QueryCell]
            if let compared = resolved.field.comparedCompute, let baseline = resolved.baseline {
                computed = compared(self, resolved.parameters, resolved.scope, baseline, missing)
            } else if let scoped = resolved.field.scopedCompute {
                computed = scoped(self, resolved.parameters, resolved.scope, missing)
            } else {
                computed = resolved.field.compute(self, resolved.parameters, missing)
            }
            for entity in missing {
                if let cell = computed[entity.id] {
                    cache[entity.id] = cell
                } else {
                    // A field must answer for every entity it was asked about.
                    assertionFailure("Field “\(resolved.field.id)” returned no cell for \(entity.id)")
                    cache[entity.id] = .missing
                }
            }
            cellCache[resolved.cacheKey] = cache
        }
        return cache
    }
}
