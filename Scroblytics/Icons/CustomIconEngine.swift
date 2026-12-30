import Foundation
import SwiftData

/// How a row finds its icons: one key per song, album or artist, ignoring case and surrounding spaces (as loved tracks and flags do).
enum CustomIconKey {
    private static let separator = "\u{1F}"

    static func fold(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    static func track(artist: String, title: String) -> String { fold(artist) + separator + fold(title) }
    static func album(artist: String, album: String) -> String { fold(artist) + separator + fold(album) }
    static func artist(_ name: String) -> String { fold(name) }

    static func make(_ target: QueryTarget, artist: String, name: String) -> String {
        switch target {
        case .artist: Self.artist(artist)
        case .album: Self.album(artist: artist, album: name)
        case .track, .scrobble, .session: Self.track(artist: artist, title: name)
        }
    }
}

/// Which items match each icon's rule.
struct CustomIconMarks: Codable, Equatable, Sendable {
    /// Icon id → `CustomIconKey`s of the matching items.
    var matches: [UUID: Set<String>] = [:]
    /// Every spelling of a compilation's name (folded) → the key of its one row under "Various Artists", as Query files it. Lists show a
    /// compilation under any of its spellings, and an artist's page lists it under that artist ("Appears on"); both find its icons
    /// through this. nil when no album icon is on, or nothing is a compilation.
    var compilationKeys: [String: String]?

    /// The key an album row's icons are filed under: a compilation's own row, whoever it is listed under, else the artist's album.
    func albumKey(artist: String, album: String) -> String {
        compilationKeys?[CustomIconKey.fold(album)] ?? CustomIconKey.album(artist: artist, album: album)
    }

    func count(_ id: UUID) -> Int { matches[id]?.count ?? 0 }

    /// The icons on one item, in the order they are listed. Icons that are off, or apply to something else, are left out.
    func icons(for target: QueryTarget, key: String, in definitions: [CustomIconDefinition]) -> [CustomIconDefinition] {
        definitions.filter { $0.isEnabled && $0.rule?.target == target && matches[$0.id]?.contains(key) == true }
    }
}

/// The saved data a rule needs besides the plays themselves. Loading only this keeps icons cheap (tags alone load in a fraction of the
/// time everything does). A field that isn't listed here loads everything, so a new Query field can't silently match nothing.
struct CustomIconInputs: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let loved = CustomIconInputs(rawValue: 1 << 0)
    static let flags = CustomIconInputs(rawValue: 1 << 1)
    static let tags = CustomIconInputs(rawValue: 1 << 2)
    static let releaseDates = CustomIconInputs(rawValue: 1 << 3)
    static let durations = CustomIconInputs(rawValue: 1 << 4)
    static let bpm = CustomIconInputs(rawValue: 1 << 5)
    static let turnover = CustomIconInputs(rawValue: 1 << 6)
    static let images = CustomIconInputs(rawValue: 1 << 7)
    static let origins = CustomIconInputs(rawValue: 1 << 8)
    static let libraryPresence = CustomIconInputs(rawValue: 1 << 9)
    static let appleMusic = CustomIconInputs(rawValue: 1 << 10)
    static let weather = CustomIconInputs(rawValue: 1 << 11)
    static let popularity = CustomIconInputs(rawValue: 1 << 12)
    static let playlists = CustomIconInputs(rawValue: 1 << 13)

    static let all = CustomIconInputs(rawValue: (1 << 14) - 1)

    private static let byField: [String: CustomIconInputs] = {
        var map: [String: CustomIconInputs] = [:]
        func add(_ inputs: CustomIconInputs, _ ids: [String]) { for id in ids { map[id] = inputs } }
        add([], [
            "name", "artist", "trackAlbum", "artistDiscographySize", "plays", "allTimePlays", "playsInLast", "playRank", "playsChange",
            "playsChangePercent", "rankMovement", "artistPlayRank", "albumPlays", "albumPlayRank", "daysSinceLastPlayed",
            "daysSinceFirstPlayed", "firstPlayed", "lastPlayed", "peakSeason", "playSpanDays", "peakTimeOfDay", "dayOfWeek",
            "weekdayOrWeekend",
        ])
        add(.loved, ["loved", "artistLovedRatio"])
        add([.loved, .turnover], ["albumLovedRatio"])
        add(.flags, ["flagged"])
        add(.tags, ["tags", "myTags"])
        add(.releaseDates, ["releaseYear", "releaseDate"])
        add(.durations, ["duration"])
        add([.durations, .turnover], ["albumDuration"])
        add(.appleMusic, ["musicDateAdded", "musicGenre"])
        add(.playlists, ["inPlaylist"])
        add(.origins, ["originCity", "originRegion", "originCountry", "originPlace", "originNeedsReview"])
        add(.libraryPresence, ["inAppleLibrary", "removedFromAppleLibrary"])
        add(.images, ["missingImage", "customImage"])
        return map
    }()

    static func needed(forField id: String) -> CustomIconInputs { byField[id] ?? .all }

    static func needed(for definitions: [CustomIconDefinition]) -> CustomIconInputs {
        var inputs: CustomIconInputs = []
        for definition in definitions where definition.isEnabled {
            for condition in (definition.rule?.groups ?? []).flatMap({ $0 }) { inputs.formUnion(needed(forField: condition.field.id)) }
        }
        return inputs
    }
}

/// Works out the matches with the Query engine itself, so a rule means exactly what the same conditions mean on the Query screen.
enum CustomIconEngine {
    struct Result: Sendable, Equatable {
        var marks = CustomIconMarks()
        /// Icons whose rule can't be run (written by a newer version, or naming something that no longer applies).
        var broken: Set<UUID> = []
    }

    /// Pure: the same plays and data give the same answer. Icons that are off are not run, and a rule with no conditions matches nothing.
    static func compute(
        _ definitions: [CustomIconDefinition], history: [ScrobbleSnapshot], snapshots: QuerySnapshots, asOf: Date = Date()
    ) -> Result {
        var result = Result()
        var runs: [QueryTarget: QueryRun] = [:]
        for definition in definitions where definition.isEnabled {
            guard let rule = definition.rule else { result.broken.insert(definition.id); continue }
            let target = rule.target
            let spec = CustomIconDefinition.rule(target: target, groups: rule.groups)
            guard target == .track || target == .album || target == .artist, let validated = try? spec.validate(against: .standard) else {
                result.broken.insert(definition.id)
                continue
            }
            guard !spec.groups.isEmpty else { result.marks.matches[definition.id] = []; continue }
            // One run per kind of item: every rule of that kind shares what it works out about the plays.
            let run = runs[target] ?? QueryRun(target: target, asOf: asOf, scrobbles: history, allTimeScrobbles: history, snapshots: snapshots)
            runs[target] = run
            result.marks.matches[definition.id] = Set(QueryEngine.matching(validated, run: run).map {
                CustomIconKey.make(target, artist: $0.id.artist, name: $0.id.name)
            })
        }
        if definitions.contains(where: { $0.isEnabled && $0.rule?.target == .album }) {
            let index = runs[.album]?.compilations ?? QueryCompilationIndex.index(for: history)
            if !index.rowName.isEmpty {
                result.marks.compilationKeys = Dictionary(index.rowName.map {
                    (CustomIconKey.fold($0.key), CustomIconKey.album(artist: TextNormalization.variousArtistsLabel, album: $0.value))
                }, uniquingKeysWith: { first, _ in first })
            }
        }
        return result
    }

    /// The Query fields a rule can use, less the ones that only mean something inside Similar Sounds.
    static let registry = QueryFieldRegistry(fields: QueryFieldRegistry.standard.fields.filter { !$0.id.hasPrefix("similar") })

    /// A rule's conditions as they carry over to another kind of item: those whose field it doesn't have are left out, and counted.
    static func conditions(_ groups: [[QueryCondition]], for target: QueryTarget) -> (groups: [[QueryCondition]], leftOut: Int) {
        let kept = groups.map { group in group.filter { (try? registry.resolve($0.field, target: target)) != nil } }
        return (kept.filter { !$0.isEmpty }, groups.joined().count - kept.joined().count)
    }

    /// What a rule being written marks: how many, and the most-played few by name.
    struct Preview: Sendable, Equatable {
        var count: Int
        var examples: [String]
        /// Items that couldn't be judged yet, in words; nil when everything could.
        var pending: String?
    }

    static func preview(_ rule: QuerySpec, container: ModelContainer, popularity: PopularitySnapshot) async throws -> Preview {
        var spec = CustomIconDefinition.rule(target: rule.target, groups: rule.groups)
        spec.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
        spec.limit = 3
        let validated = try spec.validate(against: .standard)
        let inputs = CustomIconInputs.needed(for: [CustomIconDefinition(name: "", symbol: "", colorHex: "", rule: spec)])
        let history = try await offMain { try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) }
        var snapshots = await QuerySnapshotReader.load(inputs, container: container)
        if inputs.contains(.popularity) { snapshots.popularity = popularity }
        let loaded = snapshots
        return await Task.detached(priority: .userInitiated) {
            let run = QueryRun(target: spec.target, asOf: Date(), scrobbles: history, allTimeScrobbles: history, snapshots: loaded)
            let result = QueryEngine.evaluate(validated, run: run)
            let unknown = result.pending.map(\.count).max() ?? 0
            return Preview(
                count: result.matchedCount,
                examples: result.rows.map { spec.target == .artist ? $0.entity.name : "\($0.entity.name) (\($0.entity.artist))" },
                pending: unknown > 0 ? "\(unknown.formatted()) still being looked up" : nil
            )
        }.value
    }

    /// Loads what the rules need and computes, off the main actor.
    static func evaluate(
        _ definitions: [CustomIconDefinition], container: ModelContainer, popularity: PopularitySnapshot
    ) async throws -> Result {
        guard definitions.contains(where: \.isEnabled) else { return Result() }
        let inputs = CustomIconInputs.needed(for: definitions)
        let history = try await offMain { try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) }
        var snapshots = await QuerySnapshotReader.load(inputs, container: container)
        if inputs.contains(.popularity) { snapshots.popularity = popularity }
        let loaded = snapshots
        return await Task.detached(priority: .utility) { compute(definitions, history: history, snapshots: loaded) }.value
    }
}
