import SwiftUI
import SwiftData

// MARK: - Model

/// What the Artist Map screen shows and does: your top artists for a period, Last.fm's saved answers about who is similar to whom, the
/// lookups for the artists that have none, and the picture those make. The engine itself is in `ArtistMap.swift`.
@MainActor
@Observable
final class ArtistMapModel {
    struct Options: Codable, Equatable {
        enum Mode: String, Codable, CaseIterable, Identifiable {
            case top, seed
            var id: String { rawValue }
            var title: String { self == .top ? "Top artists" : "From a seed" }
        }

        var mode: Mode = .top
        var count = 100
        /// The same choices and default as the Overview's period (`DateRangePresets`): "last30" is Last 30 days.
        var periodId = "last30"
        var minMatchPercent = 40
        var showGhosts = false
        var showArtwork = true
        /// What the dots' colors mean: the group an artist is in, or the country it is from.
        enum ColorBy: String, Codable, CaseIterable, Identifiable {
            case group, country
            var id: String { rawValue }
            var title: String { self == .group ? "Group" : "Country" }
        }
        var colorBy = ColorBy.group
        /// From a seed: the artist the map is drawn from, and how many steps out it reaches (1 or 2).
        var seedArtist: String?
        var reach = 1
        /// From a seed: the seed is whoever is playing, and moves to the next artist when the track changes. Picking any other seed,
        /// or leaving the seed map, ends it.
        var followsNowPlaying = false
        /// Whether the panel on the right (the selected artist and its closest links) is shown beside the map.
        var showPanel = true
        /// A soft wash of color behind the map, taken from the artists' pictures.
        var colorWash = true

        init() {}

        private enum CodingKeys: String, CodingKey { case mode, count, periodId, minMatchPercent, showGhosts, showArtwork, colorBy, seedArtist, reach, followsNowPlaying, showPanel, colorWash }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            mode = try values.decodeIfPresent(Mode.self, forKey: .mode) ?? .top
            count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 100
            // An earlier version saved a different, shorter list of periods under another name; it is not carried over.
            periodId = try values.decodeIfPresent(String.self, forKey: .periodId) ?? "last30"
            minMatchPercent = try values.decodeIfPresent(Int.self, forKey: .minMatchPercent) ?? 40
            showGhosts = try values.decodeIfPresent(Bool.self, forKey: .showGhosts) ?? false
            showArtwork = try values.decodeIfPresent(Bool.self, forKey: .showArtwork) ?? true
            colorBy = try values.decodeIfPresent(ColorBy.self, forKey: .colorBy) ?? .group
            seedArtist = try values.decodeIfPresent(String.self, forKey: .seedArtist)
            reach = min(2, max(1, try values.decodeIfPresent(Int.self, forKey: .reach) ?? 1))
            followsNowPlaying = try values.decodeIfPresent(Bool.self, forKey: .followsNowPlaying) ?? false
            showPanel = try values.decodeIfPresent(Bool.self, forKey: .showPanel) ?? true
            colorWash = try values.decodeIfPresent(Bool.self, forKey: .colorWash) ?? true
        }
    }

    static let countChoices = [10, 25, 50, 100, 200]
    static let minMatchRange = 30...90

    /// One line of the side panel's "closest links".
    struct Link: Identifiable {
        let key: String
        let name: String
        let isGhost: Bool
        /// How strongly the selected artist's answer lists this one, and this one's answer lists the selected artist (0 = not listed).
        let outgoing: Double
        let incoming: Double
        /// The group of this artist (-1 for none, and for a never-played artist).
        let group: Int
        var id: String { key }
        var weight: Double { max(outgoing, incoming) }
    }

    struct Selection {
        let node: ArtistMapGraph.Node
        let group: Int
        /// The group's busiest member, which gives it its name.
        let groupName: String?
        let groupSize: Int
        /// The group's biggest members other than this artist, busiest first.
        let groupMembers: [String]
        let links: [Link]
        /// Where this artist is from, when that is known.
        let origin: ArtistOriginDisplay?
        /// What the group's known origins say ("Mostly from the United Kingdom: 7 of 9 with a known origin"), when they say anything.
        let groupOrigin: String?
    }

    /// What a group's members' countries say about it: nothing unless two or more are known and more than half share one country.
    static func originSummary(countries: [String?]) -> String? {
        let known = countries.compactMap { $0 }
        guard known.count >= 2 else { return nil }
        let counts = Dictionary(grouping: known, by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value * 2 > known.count else { return nil }
        let name = CountryNames.phrase(forCode: top.key)
        return top.value == known.count ? "All \(known.count) with a known origin are from \(name)" : "Mostly from \(name): \(top.value) of \(known.count) with a known origin"
    }

    /// One of the commonest countries on the map, as the legend lists it.
    struct CountryLegend: Identifiable {
        let code: String
        let name: String
        let artists: Int
        let color: Color
        var id: String { code }
    }

    /// What the panel says about an artist's group. The group is named after its busiest member, so this says who is in it rather than
    /// reading as the artist's own name.
    static func groupDescription(selected: String, leader: String?, size: Int) -> String {
        guard let leader, size > 0 else { return "Not in a group" }
        if leader == selected { return "The busiest of a group of \(size)" }
        let others = max(size - 2, 0)
        switch others {
        case 0: return "In a group with \(leader)"
        case 1: return "In a group with \(leader) and 1 other"
        default: return "In a group with \(leader) and \(others) others"
        }
    }

    var options = Options()
    var selectedKey: String?
    var hoveredKey: String?

    /// How far the map has opened out from the middle: 0 puts every dot at the center, 1 has them in place. It runs from 0 to 1 when a
    /// new map is drawn (the first one, or another count, period, mode or seed), and stays at 1 while the same map is refined.
    private(set) var expansion: CGFloat = 1
    @ObservationIgnored private var expansionTask: Task<Void, Never>?
    /// The next map to be laid out opens out from the middle.
    @ObservationIgnored private var expandNextLayout = false

    /// What the tooltip over each dot says, by node key; made when first asked for and dropped whenever the map or what it says changes.
    @ObservationIgnored private var tooltipCache: [String: String] = [:]

    private(set) var shown = ArtistMapGraph() { didSet { tooltipCache.removeAll() } }
    /// Where each artist is from (the saved lookups and your corrections), read when the map opens and whenever they change.
    private(set) var origins = QueryOriginSnapshot.empty { didSet { tooltipCache.removeAll() } }
    /// The country (ISO code) of each artist on the map whose origin is known, by node key.
    private(set) var countryOfNode: [String: String] = [:]
    /// The commonest countries on the map, each with its own color; the rest share one.
    private(set) var countryLegend: [CountryLegend] = []
    private(set) var groups = ArtistMapGroups() { didSet { tooltipCache.removeAll() } }
    private(set) var positions: [CGPoint] = []
    /// Where the layout put each dot (0 to 1), before anything was dragged; dragged dots and the ones they tug are measured from here.
    private(set) var basePositions: [CGPoint] = []
    /// The dots that were dragged and stay where they were put, by node key.
    private(set) var pinned: [String: CGPoint] = [:]
    /// True while the dots are moving after a drag.
    private(set) var isSimulating = false
    @ObservationIgnored private var simulation: ArtistMapSimulation?
    @ObservationIgnored private var simulationTask: Task<Void, Never>?
    @ObservationIgnored private var grabbedIndex: Int?
    @ObservationIgnored private var simulationRun = 0
    /// Counts the layouts made, so the full-screen enlargement is worked out once per layout and window size.
    @ObservationIgnored private var layoutVersion = 0
    @ObservationIgnored private var fillCache: (version: Int, size: CGSize, factor: CGFloat)?
    private(set) var isLoadingHistory = true
    private(set) var hasHistory = true
    private(set) var scopeCount = 0
    private(set) var answeredCount = 0
    private(set) var isLookingUp = false
    private(set) var lookupDone = 0
    private(set) var lookupTotal = 0
    private(set) var lookupMessage: String?
    /// The period choices (as on Overview), bounded by your first scrobble once the history is read.
    private(set) var rangeOptions = DateRangePresets.build(oldestScrobbleDate: nil)
    /// Artist pictures drawn on the dots, cut square and small, by artist key.
    private(set) var artwork: [String: NSImage] = [:]

    let container: ModelContainer
    private var snapshots: [ScrobbleSnapshot] = []
    private var scope: [ArtistMapEntry] = []
    private var libraryKeys = Set<String>()
    private var answers: [String: [SimilarArtist]] = [:]
    private var positionsByKey: [String: CGPoint] = [:]
    private var generation = 0
    private var rebuildTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    private var throttlePending = false
    /// Every artist you have played, by key, which a seed's neighbors are taken from.
    private var library: [String: ArtistMapEntry] = [:]
    /// The artists whose answer is still missing and would add to the map.
    private(set) var lookupTargets: [String] = []
    private var lookupAfterRescope = false
    /// Artists whose saved answer is older than 30 days: still drawn, and offered for a refresh.
    private var staleKeys = Set<String>()
    private(set) var hasAnswers = false
    private var imageLookup: [String: String]?
    private var artworkTried = Set<String>()
    private var artworkTask: Task<Void, Never>?
    /// The drawing area (the canvas less its margin), which the layout is worked out for.
    private(set) var canvasSize = ArtistMapLayout.defaultCanvas
    static let canvasPadding: CGFloat = 36
    /// Set by the offscreen snapshots, which show made-up data and must not read the history.
    private(set) var isSnapshotSample = false

    init(container: ModelContainer) { self.container = container }

    var missingCount: Int { lookupTargets.count }
    /// Everything waiting is an old answer to refresh, rather than an artist with no answer yet.
    var lookupIsRefresh: Bool { !lookupTargets.isEmpty && lookupTargets.allSatisfy { staleKeys.contains(ArtistMapNames.key($0)) } }
    var staleCount: Int { scope.filter { staleKeys.contains(ArtistMapNames.key($0.name)) }.count }
    /// The seed's key when the map is drawn from one.
    var seedKey: String? { options.mode == .seed ? options.seedArtist.map(ArtistMapNames.key) : nil }
    var maxPlays: Int { shown.nodes.map(\.plays).max() ?? 1 }

    /// The drawing area changed size: lay the map out again for the new shape (a small change is ignored).
    func canvasChanged(_ size: CGSize) {
        let usable = CGSize(width: size.width - Self.canvasPadding * 2, height: size.height - Self.canvasPadding * 2)
        guard usable.width > 150, usable.height > 150 else { return }
        let moved = abs(usable.width - canvasSize.width) / canvasSize.width > 0.08 || abs(usable.height - canvasSize.height) / canvasSize.height > 0.08
        guard moved else { return }
        canvasSize = usable
        if !shown.nodes.isEmpty { scheduleRebuild(delay: .milliseconds(250)) }
    }

    var statusText: String {
        guard scopeCount > 0 else { return "" }
        let shownArtists = shown.nodes.filter { !$0.isGhost }.count
        let ghosts = shown.nodes.count - shownArtists
        var parts = ["\(shownArtists) artists", "\(shown.edges.count) links"]
        if ghosts > 0 { parts.append("\(ghosts) you haven't played") }
        if options.mode == .seed {
            parts.append(options.reach == 1 ? "one step out" : "two steps out")
            if missingCount > 0 { parts.append("\(missingCount) \(missingCount == 1 ? "lookup" : "lookups") waiting") }
        } else {
            parts.append(missingCount == 0 ? "saved answers for all \(scopeCount)" : "saved answers for \(answeredCount) of \(scopeCount)")
        }
        if staleCount > 0 { parts.append("\(staleCount) older than 30 days") }
        return parts.joined(separator: " · ")
    }

    /// The dates the chosen period covers; Last 30 days if the saved choice no longer exists (a year before your first scrobble, say).
    func selectedRange() -> (from: Date?, to: Date?) {
        let option = rangeOptions.first { $0.id == options.periodId } ?? rangeOptions.first { $0.id == "last30" }
        guard let range = option?.range() else { return (nil, nil) }
        return (range.from, range.to)
    }

    // MARK: Loading

    func start() async {
        isLoadingHistory = true
        snapshots = (try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)) ?? []
        rangeOptions = DateRangePresets.build(oldestScrobbleDate: snapshots.first?.playedAt)
        hasHistory = !snapshots.isEmpty
        origins = QueryOriginSnapshot.load(context: container.mainContext)
        isLoadingHistory = false
        await rescope()
    }

    /// The artists on the map changed (another count, period, mode or seed): choose them again and read what is saved about them.
    func rescope() async {
        lookupTask?.cancel()
        clearDraggedDots()
        expandNextLayout = true
        imageLookup = nil
        let snaps = snapshots
        if options.mode == .seed {
            await rescopeSeed(snaps)
        } else {
            let count = options.count, range = selectedRange()
            let top = await Task.detached(priority: .userInitiated) {
                ArtistMapScope.top(snapshots: snaps, count: count, from: range.from, to: range.to)
            }.value
            scope = top.entries
            libraryKeys = top.libraryKeys
            scopeCount = scope.count
            let provider = ArtistMapSavedProvider(store: SimilarityCacheStore(modelContainer: container))
            let saved = await ArtistMapLoader.load(artists: scope.map(\.name), provider: provider, fetchMissing: false, isOffline: { false }, onUpdate: { _ in })
            answers = saved.neighbors
            staleKeys = saved.summary.staleKeys
            updateAnswered()
        }
        await rebuild()
        if lookupAfterRescope {
            lookupAfterRescope = false
            lookUpMissing()
        }
    }

    /// A map from one seed: its neighbors in your library, and (two steps) theirs. What is saved is read in two rounds, since the
    /// neighbors are only known once the seed's own answer is.
    private func rescopeSeed(_ snaps: [ScrobbleSnapshot]) async {
        let range = selectedRange()
        let everyone = await Task.detached(priority: .userInitiated) { ArtistMapScope.top(snapshots: snaps, count: Int.max, from: range.from, to: range.to) }.value
        libraryKeys = everyone.libraryKeys
        library = Dictionary(everyone.entries.map { (ArtistMapNames.key($0.name), $0) }, uniquingKeysWith: { first, _ in first })
        answers = [:]
        staleKeys = []
        if let key = seedKey { selectedKey = key }
        guard options.seedArtist != nil else { updateAnswered(); return }
        let provider = ArtistMapSavedProvider(store: SimilarityCacheStore(modelContainer: container))
        for _ in 0..<2 {
            updateAnswered()
            let saved = await ArtistMapLoader.load(artists: scope.map(\.name), provider: provider, fetchMissing: false, isOffline: { false }, onUpdate: { _ in })
            answers.merge(saved.neighbors) { _, new in new }
            staleKeys.formUnion(saved.summary.staleKeys)
        }
        updateAnswered()
    }

    /// Picks `name` as the seed (the person's own choice, which ends following what is playing), switches to the seed map and, once it is
    /// drawn from what is saved, looks up what is missing (choosing a seed is the request to ask Last.fm about it).
    func chooseSeed(_ name: String) {
        options.followsNowPlaying = false
        seed(name)
    }

    private func seed(_ name: String) {
        lookupAfterRescope = true
        let before = options
        options.mode = .seed
        // As you have it spelled, when you have played them.
        options.seedArtist = library[ArtistMapNames.key(name)]?.name ?? name
        if options == before { Task { await rescope() } }
    }

    /// Draws the map from an artist asked for elsewhere in the app. A period in which they weren't played would leave them alone in
    /// the middle, so it widens to All time then.
    func showFromElsewhere(_ name: String) {
        options.followsNowPlaying = false
        widenIfNotPlayed(name)
        seed(name)
    }

    /// Seeds the map from `artist`, who is playing, and keeps doing so as the playing artist changes.
    func followNowPlaying(_ artist: String) {
        widenIfNotPlayed(artist)
        options.followsNowPlaying = true
        seed(artist)
    }

    func stopFollowingNowPlaying() { options.followsNowPlaying = false }

    /// The track playing changed (or the map has just opened): while following, the map moves to the artist now playing. Nothing
    /// playing leaves the map as it is. Returns whether the map moved.
    @discardableResult
    func nowPlayingChanged(artist: String?) -> Bool {
        guard options.followsNowPlaying, options.mode == .seed, !isSnapshotSample,
              let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty,
              ArtistMapNames.key(artist) != seedKey else { return false }
        widenIfNotPlayed(artist)
        seed(artist)
        return true
    }

    private func widenIfNotPlayed(_ name: String) {
        if !wasPlayedInPeriod(name) { options.periodId = "alltime" }
    }

    private func wasPlayedInPeriod(_ name: String) -> Bool {
        let key = ArtistMapNames.key(name)
        let range = selectedRange()
        var seen = Set<String>()
        return snapshots.contains { play in
            if let from = range.from, play.playedAt < from { return false }
            if let to = range.to, play.playedAt > to { return false }
            return seen.insert(play.artistName).inserted && ArtistMapNames.key(play.artistName) == key
        }
    }

    func optionsChanged(from old: Options) {
        // Following what is playing only means something on the seed map.
        if old.mode == .seed, options.mode != .seed, options.followsNowPlaying { options.followsNowPlaying = false }
        if old.count != options.count || old.periodId != options.periodId || old.mode != options.mode
            || old.seedArtist != options.seedArtist || old.reach != options.reach {
            Task { await rescope() }
        } else {
            // Only the colors changed: the layout stays as it is and the canvas just draws again.
            var recoloured = old
            recoloured.colorBy = options.colorBy
            recoloured.followsNowPlaying = options.followsNowPlaying
            // Showing or hiding the panel changes the map's width, which the canvas reports on its own.
            recoloured.showPanel = options.showPanel
            // The wash is drawn from the pictures that are already loaded (and any still missing are fetched here).
            if recoloured.colorWash != options.colorWash { recoloured.colorWash = options.colorWash; refreshArtwork() }
            if recoloured == options { return }
            scheduleRebuild()
        }
    }

    /// What the answers so far say is on the map and still to look up.
    private func updateAnswered() {
        if options.mode == .seed {
            guard let seed = options.seedArtist else {
                scope = []; lookupTargets = []; scopeCount = 0; answeredCount = 0
                return
            }
            let result = ArtistMapSeedScope.build(seed: seed, library: library, answers: answers, steps: options.reach, stale: staleKeys)
            scope = result.scope
            lookupTargets = result.lookups
            scopeCount = scope.count
        } else {
            lookupTargets = scope.filter {
                let key = ArtistMapNames.key($0.name)
                return answers[key] == nil || staleKeys.contains(key)
            }.map(\.name)
        }
        hasAnswers = scope.contains { answers[ArtistMapNames.key($0.name)] != nil }
        answeredCount = scope.filter {
            let key = ArtistMapNames.key($0.name)
            return answers[key] != nil && !staleKeys.contains(key)
        }.count
    }

    // MARK: Drawing

    private func scheduleRebuild(delay: Duration = .milliseconds(150)) {
        rebuildTask?.cancel()
        rebuildTask = Task {
            try? await Task.sleep(for: delay)
            if Task.isCancelled { return }
            await rebuild()
        }
    }

    /// While lookups arrive the picture is redrawn at most once a second.
    private func scheduleThrottled() {
        guard !throttlePending else { return }
        throttlePending = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            throttlePending = false
            await rebuild()
        }
    }

    func rebuild() async {
        generation += 1
        let mine = generation
        let graph = ArtistMapGraph.build(scope: scope, libraryKeys: libraryKeys, neighbors: answers)
        let seed = seedKey
        let filtered = graph.filtered(minMatch: Double(options.minMatchPercent) / 100, showGhosts: options.showGhosts, alwaysKeep: seed, dropUnlinked: seed != nil)
        let found = ArtistMapGroups.find(in: filtered)
        // Round a seed, the members of a group sit together.
        let ringOrder = filtered.nodes.indices.sorted { a, b in
            let ga = found.groupOfNode[a] < 0 ? Int.max : found.groupOfNode[a], gb = found.groupOfNode[b] < 0 ? Int.max : found.groupOfNode[b]
            return ga != gb ? ga < gb : a < b
        }
        let previous = positionsByKey
        let canvas = canvasSize
        let top = filtered.nodes.map(\.plays).max() ?? 1
        let dotScale = Self.dotScale(for: canvas)
        let radii = filtered.nodes.map { Double(Self.radius(of: $0, maxPlays: top, scale: dotScale)) }
        let laidOut = await Task.detached(priority: .userInitiated) {
            if let seed { return ArtistMapLayout.radial(graph: filtered, seedKey: seed, canvas: canvas, radii: radii, order: ringOrder) }
            return ArtistMapLayout.force(graph: filtered, previous: previous, canvas: canvas, radii: radii)
        }.value
        guard mine == generation else { return }
        shown = filtered
        groups = found
        stopSimulation()
        basePositions = laidOut
        layoutVersion += 1
        // Dots that were dragged stay where they were put; the rest of the new layout is as the layout worked it out.
        pinned = pinned.filter { entry in filtered.nodes.contains { $0.key == entry.key } }
        var placed = laidOut
        for (index, node) in filtered.nodes.enumerated() { if let spot = pinned[node.key] { placed[index] = spot } }
        positions = placed
        if expandNextLayout, !filtered.nodes.isEmpty {
            expandNextLayout = false
            startExpansion()
        }
        for (index, node) in filtered.nodes.enumerated() { positionsByKey[node.key] = laidOut[index] }
        if !pinned.isEmpty { startSimulation() }
        if let key = selectedKey, !filtered.nodes.contains(where: { $0.key == key }) { selectedKey = nil }
        refreshCountries()
        refreshArtwork()
    }

    /// How much a map that fills the window is enlarged (about its middle) so its dots use the room the window has, with every dot and
    /// the name under it still inside the edges. Worked out from where the layout put the dots.
    func fillFactor(for size: CGSize) -> CGFloat {
        if let cache = fillCache, cache.version == layoutVersion, cache.size == size { return cache.factor }
        guard basePositions.count == shown.nodes.count, !shown.nodes.isEmpty else { return 1 }
        let top = maxPlays, scale = dotScale
        let busiest = Set(shown.nodes.indices.sorted { shown.nodes[$0].plays != shown.nodes[$1].plays ? shown.nodes[$0].plays > shown.nodes[$1].plays : $0 < $1 }.prefix(ArtistMapLayout.alwaysLabelled))
        let radii = shown.nodes.map { Self.radius(of: $0, maxPlays: top, scale: scale) }
        let halves: [CGFloat] = shown.nodes.indices.map { index in
            let node = shown.nodes[index]
            guard busiest.contains(index) || node.key == seedKey, !node.isGhost else { return 0 }
            return CGFloat(ArtistMapLayout.estimatedLabelWidth(ArtistMapLayout.shortName(node.name)) + 6) / 2
        }
        let factor = ArtistMapPicture.fillFactor(positions: basePositions, radii: radii, labelHalfWidths: halves, size: size, padding: Self.canvasPadding)
        fillCache = (layoutVersion, size, factor)
        return factor
    }

    // MARK: Dragging dots

    private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The dots as the physics sees them: the layout's places as the resting state, the dots' radii in points.
    private func makeSimulation() -> ArtistMapSimulation {
        let top = maxPlays
        let scale = dotScale
        var simulation = ArtistMapSimulation(
            graph: shown, base: basePositions, current: positions,
            radii: shown.nodes.map { Double(Self.radius(of: $0, maxPlays: top, scale: scale)) }, canvas: canvasSize
        )
        for (index, node) in shown.nodes.enumerated() { if let spot = pinned[node.key] { simulation.pin(index, to: spot) } }
        return simulation
    }

    /// Takes hold of dot `index`: it follows `drag(to:)` and the dots joined to it follow it.
    func grabDot(index: Int) {
        guard index >= 0, index < shown.nodes.count, positions.count == shown.nodes.count, basePositions.count == shown.nodes.count, expansion >= 1 else { return }
        grabbedIndex = index
        hoveredKey = nil
        guard !reducesMotion else { return }
        if simulation?.count != shown.nodes.count { simulation = makeSimulation() }
        simulation?.pin(index, to: positions[index])
        startSimulation()
    }

    /// Moves the dot being held to `unit` (0 to 1 across the usable area).
    func drag(to unit: CGPoint) {
        guard let index = grabbedIndex, index < positions.count else { return }
        let spot = CGPoint(x: min(max(unit.x, 0), 1), y: min(max(unit.y, 0), 1))
        positions[index] = spot
        if !reducesMotion { simulation?.pin(index, to: spot) }
    }

    /// Lets go: the dot stays where it was put, and the others settle round it.
    func releaseDot() {
        guard let index = grabbedIndex, index < shown.nodes.count else { grabbedIndex = nil; return }
        grabbedIndex = nil
        pinned[shown.nodes[index].key] = positions[index]
        if reducesMotion { return }
        startSimulation()
    }

    /// Puts one dragged dot back where the layout put it; the dots it tugged settle back too.
    func unpinDot(index: Int) {
        guard index >= 0, index < shown.nodes.count, pinned[shown.nodes[index].key] != nil else { return }
        pinned[shown.nodes[index].key] = nil
        if reducesMotion, index < basePositions.count, index < positions.count { positions[index] = basePositions[index]; return }
        if simulation?.count != shown.nodes.count { simulation = makeSimulation() }
        simulation?.unpin(index)
        startSimulation()
    }

    /// Puts every dragged dot back where the layout put it.
    func resetDraggedDots() {
        guard !pinned.isEmpty else { return }
        pinned = [:]
        if reducesMotion { positions = basePositions; return }
        if simulation?.count != shown.nodes.count { simulation = makeSimulation() }
        simulation?.unpinAll()
        startSimulation()
    }

    /// Forgets dragged dots without moving anything (a different map is coming).
    private func clearDraggedDots() {
        pinned = [:]
        grabbedIndex = nil
        stopSimulation()
    }

    private func stopSimulation() {
        simulationRun += 1
        simulationTask?.cancel()
        simulationTask = nil
        simulation = nil
        isSimulating = false
    }

    private func startSimulation() {
        if simulation?.count != shown.nodes.count { simulation = makeSimulation() }
        guard simulationTask == nil, simulation != nil else { return }
        isSimulating = true
        simulationRun += 1
        let run = simulationRun
        simulationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.advanceSimulation() else { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
            // A newer run may have taken over since this one was stopped.
            if let self, self.simulationRun == run {
                self.simulationTask = nil
                self.isSimulating = false
            }
        }
    }

    /// One step of the physics. False once the dots have come to rest and nobody is holding one.
    @discardableResult
    func advanceSimulation() -> Bool {
        guard simulation != nil else { return false }
        simulation?.step()
        guard let simulation else { return false }
        positions = simulation.unitPositions
        return !(simulation.isAtRest && grabbedIndex == nil)
    }

    #if DEBUG
    /// For checks and offscreen pictures: runs the physics to rest (or `limit` steps) without waiting for the clock.
    func settleForTesting(limit: Int = 2000) {
        if simulation?.count != shown.nodes.count { simulation = makeSimulation() }
        var steps = 0
        while advanceSimulation(), steps < limit { steps += 1 }
        stopSimulation()
    }
    #endif

    /// Opens the map out from the middle over a moment. Skipped when the Mac is set to reduce motion.
    #if DEBUG
    /// For the offscreen pictures: the map part way through opening out.
    func setExpansionForSnapshot(_ value: CGFloat) { expansion = value }
    #endif

    private func startExpansion() {
        expansionTask?.cancel()
        guard !isSnapshotSample, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { expansion = 1; return }
        expansion = 0
        let began = Date()
        let duration = 1.1
        expansionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, !Task.isCancelled else { return }
                let t = min(1, Date().timeIntervalSince(began) / duration)
                // Fast at first, settling into place.
                expansion = CGFloat(1 - pow(1 - t, 3))
                if t >= 1 { return }
            }
        }
    }

    /// The pictures the wash behind the map takes its colors from: the busiest artists that have one, and a name for that set.
    var washSource: (images: [NSImage], identity: String) {
        var images: [NSImage] = [], keys: [String] = []
        for node in shown.nodes where !node.isGhost {
            guard let image = artwork[node.key] else { continue }
            images.append(image)
            keys.append(node.key)
            if images.count == 8 { break }
        }
        return (images, keys.joined(separator: "|"))
    }

    /// Reads the origins again (they were looked up, forgotten or corrected) and recolors the map.
    func reloadOrigins() {
        origins = QueryOriginSnapshot.load(context: container.mainContext)
        refreshCountries()
    }

    /// Which country each artist on the map is from, and a color for each of the eight commonest.
    private func refreshCountries() {
        var codes: [String: String] = [:]
        var counts: [String: Int] = [:]
        for node in shown.nodes where !node.isGhost {
            let display = origins.display(artist: node.name)
            guard display.state == .known,
                  let code = display.place.countryCode.flatMap({ CountryNames.code(for: $0) }) ?? display.place.country.flatMap({ CountryNames.code(for: $0) }) else { continue }
            codes[node.key] = code
            counts[code, default: 0] += 1
        }
        countryOfNode = codes
        let ranked = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(ArtistMapPalette.countryColors.count)
        countryLegend = ranked.enumerated().map { index, entry in
            CountryLegend(code: entry.key, name: CountryNames.name(forCode: entry.key) ?? entry.key, artists: entry.value, color: ArtistMapPalette.countryColors[index])
        }
    }

    /// The color of an artist's dot, by what the map is colored by: its group, or its country (gray when it is not among the commonest
    /// countries, lighter gray when its country is not known).
    func color(forKey key: String, group: Int) -> Color {
        guard options.colorBy == .country else { return ArtistMapPalette.color(group: group) }
        guard let code = countryOfNode[key] else { return ArtistMapPalette.unknownCountry }
        return countryLegend.first { $0.code == code }?.color ?? ArtistMapPalette.otherCountry
    }

    // MARK: Artwork

    /// Loads the pictures for the artists now on the map that have one saved (or reachable, when online). The map draws at once with
    /// colored dots and the pictures come in as they load; an artist with no picture keeps its colored dot, and is not asked for again.
    func refreshArtwork() {
        guard options.showArtwork || options.colorWash else { return }
        let wanted = shown.nodes.filter { !$0.isGhost && artwork[$0.key] == nil && !artworkTried.contains($0.key) }
        guard !wanted.isEmpty else { return }
        artworkTask?.cancel()
        let container = self.container
        let known = imageLookup
        artworkTask = Task { [weak self] in
            let lookup: [String: String]
            if let known { lookup = known } else {
                lookup = await Task.detached(priority: .utility) { (try? ImageResolutionEngine.imageLookup(context: ModelContext(container))) ?? [:] }.value
                self?.imageLookup = lookup
            }
            var urls: [String: String] = [:]
            for node in wanted {
                let target = ImageTarget(kind: .artist, artist: node.name, album: nil, track: nil)
                if let url = ImageResolutionEngine.effectiveImageURL(for: target, lookup: lookup) { urls[node.key] = url }
            }
            let loaded = await ShareArtwork.load(Array(urls.values))
            guard !Task.isCancelled, let self else { return }
            for node in wanted {
                artworkTried.insert(node.key)
                if let url = urls[node.key], let image = loaded[url] { artwork[node.key] = ArtistMapArtwork.thumbnail(image) }
            }
        }
    }

    // MARK: Lookups

    func lookUpMissing() {
        guard !isLookingUp, !lookupTargets.isEmpty else { return }
        guard let credentials = LastfmCredentialsStore.load() else {
            lookupMessage = "Connect Last.fm in Settings to look up similar artists."
            return
        }
        let client = LastfmAPIClient(apiKey: credentials.apiKey, username: credentials.username)
        let provider = LastfmSimilarityProvider(client: client, store: SimilarityCacheStore(modelContainer: container))
        isLookingUp = true
        lookupMessage = nil
        lookupDone = 0
        lookupTotal = lookupTargets.count
        lookupTask = Task { [weak self] in
            var combined = ArtistMapLoader.Summary()
            // A map from a seed learns its neighbors from the seed's answer, so it looks up in rounds: the seed, then its neighbors.
            for _ in 0..<3 {
                guard let self else { return }
                let names = self.lookupTargets
                if names.isEmpty { break }
                self.lookupDone = 0
                self.lookupTotal = names.count
                let (stream, continuation) = AsyncStream.makeStream(of: ArtistMapLoader.Update.self)
                let consumer = Task { @MainActor in
                    for await update in stream { self.apply(update) }
                }
                let result = await ArtistMapLoader.load(
                    artists: names, provider: provider, fetchMissing: true,
                    isOffline: { ConnectivityGate.isOffline }, onUpdate: { continuation.yield($0) }
                )
                continuation.finish()
                await consumer.value
                combined.fetched += result.summary.fetched
                combined.failed += result.summary.failed
                if let stopped = result.summary.stopped { combined.stopped = stopped; break }
                if result.summary.fetched == 0 || self.options.mode == .top { break }
            }
            await self?.finishLookup(combined)
        }
    }

    func stopLookup() { lookupTask?.cancel() }

    private func apply(_ update: ArtistMapLoader.Update) {
        answers[update.key] = update.neighbors
        if !update.fromSaved { staleKeys.remove(update.key) }
        lookupDone = update.done
        lookupTotal = update.total
        updateAnswered()
        if !update.fromSaved { scheduleThrottled() }
    }

    private func finishLookup(_ summary: ArtistMapLoader.Summary) async {
        isLookingUp = false
        updateAnswered()
        switch summary.stopped {
        case .offline: lookupMessage = "Offline mode is on, so the rest wait until you go online."
        case .tooManyFailures: lookupMessage = "Last.fm isn't answering right now. Try again in a moment."
        case .cancelled: lookupMessage = nil
        case nil: lookupMessage = summary.failed > 0 ? "\(summary.failed) artists couldn't be looked up. Try again to fill them in." : nil
        }
        await rebuild()
    }

    // MARK: Selection

    func radius(of node: ArtistMapGraph.Node) -> CGFloat { Self.radius(of: node, maxPlays: maxPlays, scale: dotScale) }

    /// A bigger window gets bigger dots (up to half as big again), so a map on a large display isn't a few specks on a wide field.
    var dotScale: CGFloat { Self.dotScale(for: canvasSize) }

    static func dotScale(for canvas: CGSize) -> CGFloat {
        let area = max(canvas.width * canvas.height, 1)
        return min(1.5, max(1, (area / (700 * 450)).squareRoot()))
    }

    static func radius(of node: ArtistMapGraph.Node, maxPlays: Int, scale: CGFloat = 1) -> CGFloat {
        if node.isGhost { return 8 * scale }
        let share = (Double(node.plays) / Double(max(maxPlays, 1))).squareRoot()
        return (6 + 14 * CGFloat(share)) * scale
    }

    func index(ofKey key: String?) -> Int? {
        guard let key else { return nil }
        return shown.nodes.firstIndex { $0.key == key }
    }

    /// The keys of the artists joined to `key` by a line on screen.
    func neighborKeys(of key: String) -> Set<String> {
        guard let i = index(ofKey: key) else { return [] }
        var out = Set<String>()
        for edge in shown.edges {
            if edge.a == i { out.insert(shown.nodes[edge.b].key) } else if edge.b == i { out.insert(shown.nodes[edge.a].key) }
        }
        return out
    }

    /// What the tooltip over an artist's dot says: the whole name, plays, where it is from, its group and its closest links. Cheap enough
    /// to ask for every dot on every draw, because the answers are kept until the map changes.
    func tooltip(atIndex i: Int) -> String {
        guard i < shown.nodes.count else { return "" }
        let node = shown.nodes[i]
        if let cached = tooltipCache[node.key] { return cached }
        var lines = [node.name]
        if node.isGhost {
            lines.append("You haven't played this artist.")
        } else {
            lines.append(node.key == seedKey ? "The seed · \(node.plays.formatted()) plays" : "\(node.plays.formatted()) plays in this period")
            let origin = origins.display(artist: node.name)
            if origin.state == .known { lines.append("\(origin.label) \(origin.text)") }
            let group = i < groups.groupOfNode.count ? groups.groupOfNode[i] : -1
            if group >= 0 {
                lines.append(Self.groupDescription(selected: node.name, leader: groups.names[group], size: groups.sizes[group]))
            } else {
                lines.append("Not in a group")
            }
        }
        var links: [(name: String, weight: Double)] = []
        for edge in shown.edges {
            if edge.a == i { links.append((shown.nodes[edge.b].name, edge.weight)) } else if edge.b == i { links.append((shown.nodes[edge.a].name, edge.weight)) }
        }
        links.sort { $0.weight != $1.weight ? $0.weight > $1.weight : $0.name < $1.name }
        if !links.isEmpty {
            lines.append("Closest: " + links.prefix(3).map { "\($0.name) \(Int(($0.weight * 100).rounded()))%" }.joined(separator: ", "))
        }
        lines.append("Click to highlight its links.")
        let text = lines.joined(separator: "\n")
        tooltipCache[node.key] = text
        return text
    }

    var selection: Selection? { selection(forKey: selectedKey) }

    func selection(forKey key: String?) -> Selection? {
        guard let i = index(ofKey: key) else { return nil }
        func group(of node: Int) -> Int {
            guard node < groups.groupOfNode.count, !shown.nodes[node].isGhost else { return -1 }
            return groups.groupOfNode[node]
        }
        var links: [Link] = []
        for edge in shown.edges {
            if edge.a == i {
                let other = shown.nodes[edge.b]
                links.append(Link(key: other.key, name: other.name, isGhost: other.isGhost, outgoing: edge.aToB, incoming: edge.bToA, group: group(of: edge.b)))
            } else if edge.b == i {
                let other = shown.nodes[edge.a]
                links.append(Link(key: other.key, name: other.name, isGhost: other.isGhost, outgoing: edge.bToA, incoming: edge.aToB, group: group(of: edge.a)))
            }
        }
        links.sort { $0.weight != $1.weight ? $0.weight > $1.weight : $0.name < $1.name }
        let mine = group(of: i)
        // Nodes are in play order, so the members come out busiest first.
        let members = mine >= 0 ? shown.nodes.indices.filter { $0 != i && group(of: $0) == mine }.map { shown.nodes[$0].name } : []
        let node = shown.nodes[i]
        let groupCountries: [String?] = mine >= 0 ? shown.nodes.indices.filter { group(of: $0) == mine }.map { countryOfNode[shown.nodes[$0].key] } : []
        return Selection(
            node: node, group: mine, groupName: mine >= 0 ? groups.names[mine] : nil,
            groupSize: mine >= 0 ? groups.sizes[mine] : 0, groupMembers: Array(members.prefix(6)), links: links,
            origin: node.isGhost ? nil : origins.display(artist: node.name), groupOrigin: Self.originSummary(countries: groupCountries)
        )
    }
}

// MARK: - Artwork

enum ArtistMapArtwork {
    /// A square, centered crop of `image`, `side` points across: dots are small, so a full-size picture would only cost memory.
    @MainActor
    static func thumbnail(_ image: NSImage, side: CGFloat = 96) -> NSImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let short = min(size.width, size.height)
        let source = NSRect(x: (size.width - short) / 2, y: (size.height - short) / 2, width: short, height: short)
        let result = NSImage(size: NSSize(width: side, height: side))
        result.lockFocus()
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: source, operation: .copy, fraction: 1)
        result.unlockFocus()
        return result
    }
}

// MARK: - Colors

enum ArtistMapPalette {
    private static let colors: [Color] = [.purple, .teal, .orange, .pink, .indigo, .mint, .brown, .cyan]

    static func color(group: Int) -> Color { group < 0 ? .gray : colors[group % colors.count] }

    /// One color for each of the eight commonest countries on the map; every other country shares `otherCountry`.
    static let countryColors: [Color] = [.blue, .orange, .green, .pink, .purple, .yellow, .red, .teal]
    static let otherCountry = Color.gray
    static let unknownCountry = Color.gray.opacity(0.35)
}

// MARK: - View

struct ArtistMapView: View {
    let modelContainer: ModelContainer
    let navigation: DetailNavigationCoordinator
    let openQuery: (QuerySpec, String, String?) -> Void

    private static let toolId = "artistMap"

    @Environment(\.modelContext) private var modelContext
    @Environment(ArtistMapRouter.self) private var router: ArtistMapRouter?
    @Environment(NowPlayingStore.self) private var nowPlayingStore: NowPlayingStore?
    @State private var model: ArtistMapModel
    @State private var showingSeedSearch = false
    /// True once the saved choices and the history are in, so an artist asked for elsewhere can be drawn over them.
    @State private var isReady = false
    /// The heights of what sits above and below the map, measured, so the map can take all the rest of the window.
    @State private var headerHeight: CGFloat = 120
    @State private var stripHeight: CGFloat = 30
    @State private var legendHeight: CGFloat = 20
    /// The map fills the window: the title, controls, status line and legend give way to the map, and the window goes full screen.
    @State private var isFullScreen = false
    /// True while the window is full screen because this page asked for it (so leaving puts it back, and one the person had already
    /// made full screen is left alone).
    @State private var windowFullScreenByUs = false
    /// The map is never shorter than this; a window shorter than the page scrolls.
    private static let mapMinHeight: CGFloat = 520
    private static let pageSpacing: CGFloat = 14
    private static let pagePadding: CGFloat = 16

    init(
        modelContainer: ModelContainer, navigation: DetailNavigationCoordinator, openQuery: @escaping (QuerySpec, String, String?) -> Void,
        sample: ArtistMapModel? = nil, startsFullScreen: Bool = false
    ) {
        self.modelContainer = modelContainer
        self.navigation = navigation
        self.openQuery = openQuery
        _model = State(initialValue: sample ?? ArtistMapModel(container: modelContainer))
        // For the offscreen pictures only: the layout, without asking the window to go full screen.
        _isFullScreen = State(initialValue: startsFullScreen)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.pageSpacing) {
                if !mapFillsWindow {
                    VStack(alignment: .leading, spacing: Self.pageSpacing) {
                        if navigation.originWasOpenedOverAnotherPage {
                            returnBreadcrumb("Back", help: "Back to the page you came from") { navigation.closePageOver() }
                        } else if let predecessor = navigation.predecessor, !navigation.isOverAnotherPage {
                            returnBreadcrumb(predecessor.source, help: "Back to \(predecessor.detail)") { navigation.returnToPredecessor() }
                        }
                        PageSettingsHeader("Artist Map") { controls }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                }
                if model.isLoadingHistory {
                    ProgressView("Reading your history…").frame(maxWidth: .infinity, minHeight: 240)
                } else if !model.hasHistory {
                    ContentUnavailableView("No scrobbles yet", systemImage: "point.3.connected.trianglepath.dotted",
                                           description: Text("Once your history is imported, your artists appear here, joined by how similar Last.fm says they are."))
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if model.options.mode == .seed && model.options.seedArtist == nil {
                    ContentUnavailableView {
                        Label("Pick an artist to map from", systemImage: "point.3.connected.trianglepath.dotted")
                    } description: {
                        Text("The map puts that artist in the middle and draws the artists in your library that Last.fm says are most similar around it, the closest ones nearest.")
                    } actions: {
                        Button("Choose artist…") { showingSeedSearch = true }
                        nowPlayingButton
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    if !mapFillsWindow {
                        statusStrip
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stripHeight = $0 }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ArtistMapCanvas(
                            model: model, isFullScreen: mapFillsWindow, onOpen: openArtist, onQuery: query,
                            onToggleFullScreen: { setFullScreen(!isFullScreen) }
                        )
                        .frame(minWidth: 360, maxHeight: .infinity)
                        .overlay(alignment: .topLeading) { if mapFillsWindow { fullScreenStatus } }
                        .overlay(alignment: .bottomLeading) { if mapFillsWindow { fullScreenLegend } }
                        if model.options.showPanel {
                            ArtistMapPanel(model: model, onOpen: openArtist, onQuery: query, onSeed: { model.chooseSeed($0) })
                                .frame(width: 250)
                                .frame(maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    // The map and its panel take whatever height the window has left, down to a minimum.
                    .containerRelativeFrame(.vertical, alignment: .top) { length, _ in
                        let chrome = mapFillsWindow
                            ? Self.pagePadding * 2
                            : headerHeight + stripHeight + legendHeight + Self.pageSpacing * 3 + Self.pagePadding * 2
                        return max(Self.mapMinHeight, length - chrome)
                    }
                    if !mapFillsWindow {
                        legend
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { legendHeight = $0 }
                    }
                }
            }
            .padding(Self.pagePadding)
        }
        .navigationTitle("Artist Map")
        .overlay {
            if showingSeedSearch {
                GlobalSearchOverlay(
                    isPresented: $showingSeedSearch,
                    onSelect: { result in if let name = result.artist?.name { model.chooseSeed(name) } },
                    allowedKinds: [.artist]
                )
            }
        }
        .task {
            guard !model.isSnapshotSample else { return }
            isReady = false
            model.options = ToolFilterSettingsStore.load(ArtistMapModel.Options.self, toolId: Self.toolId, context: modelContext, default: ArtistMapModel.Options())
            await model.start()
            guard !Task.isCancelled else { return }
            isReady = true
            // An artist asked for elsewhere comes first; otherwise, when following, whoever is playing now.
            if !showRequestedArtist() { model.nowPlayingChanged(artist: playingArtist) }
            #if DEBUG
            if Tour.minutes != nil { await model.runTourScript() }
            #endif
        }
        .onChange(of: router?.request?.id) { if isReady { showRequestedArtist() } }
        // The artist, not the track: a new song by the same artist leaves the map as it is.
        .onChange(of: playingArtist.map(ArtistMapNames.key)) { if isReady { model.nowPlayingChanged(artist: playingArtist) } }
        .onDisappear {
            isReady = false
            // Leaving the page puts the window back, so the next page is not stuck in full screen.
            if isFullScreen { setFullScreen(false) }
        }
        // Leaving full screen by the window's own way out (the green button, Control-Command-F) leaves the map's full-screen layout too.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            if isFullScreen, windowFullScreenByUs { windowFullScreenByUs = false; withAnimation { isFullScreen = false } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .artistOriginDidUpdate)) { _ in
            guard !model.isSnapshotSample else { return }
            model.reloadOrigins()
        }
        .onChange(of: model.options) { old, new in
            guard !model.isSnapshotSample else { return }
            ToolFilterSettingsStore.save(new, toolId: Self.toolId, context: modelContext)
            model.optionsChanged(from: old)
        }
    }

    /// The map takes the whole page only when there is a map to take it (not while the page says there is nothing to draw).
    private var mapFillsWindow: Bool { isFullScreen && model.hasHistory && !model.isLoadingHistory && !(model.options.mode == .seed && model.options.seedArtist == nil) }

    /// Fills the window with the map (or gives it back), and takes the window full screen with it.
    private func setFullScreen(_ on: Bool) {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        if on {
            if let window, !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
                windowFullScreenByUs = true
            }
        } else if windowFullScreenByUs {
            windowFullScreenByUs = false
            if let window, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        }
        withAnimation(.easeInOut(duration: 0.2)) { isFullScreen = on }
    }

    /// In full screen the status line (and the Look up and Stop buttons) float over the map's top left corner.
    private var fullScreenStatus: some View {
        statusStrip
            .padding(8)
            .frame(maxWidth: 560, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(10)
    }

    private var fullScreenLegend: some View {
        legend
            .padding(8)
            .frame(maxWidth: 640, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(10)
    }

    /// Whoever is playing now (the shelf's Now Playing, so it needs View › Show Now Playing), if anyone.
    private var playingArtist: String? {
        guard let artist = nowPlayingStore?.track?.artist.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty else { return nil }
        return artist
    }

    @discardableResult
    private func showRequestedArtist() -> Bool {
        guard let artist = router?.take() else { return false }
        showingSeedSearch = false
        model.showFromElsewhere(artist)
        return true
    }

    /// "Now playing" beside "Choose artist…": the seed becomes the artist playing, and follows the music. Shown while something is
    /// playing, and while following (so there is always a way to stop).
    @ViewBuilder
    private var nowPlayingButton: some View {
        let following = model.options.followsNowPlaying
        if let playing = playingArtist {
            Button {
                if following { model.stopFollowingNowPlaying() } else { model.followNowPlaying(playing) }
            } label: {
                Label(following ? "Following: \(playing)" : "Now playing: \(playing)", systemImage: following ? "play.circle.fill" : "play.circle").lineLimit(1).frame(maxWidth: 260)
            }
            .tint(following ? .accentColor : nil)
            .help(following
                  ? "The map moves to each artist as they play. Click to stop following, or choose an artist to keep that one."
                  : "Draw the map from \(playing), who is playing now, and move it to each artist that plays next.")
        } else if following {
            Button { model.stopFollowingNowPlaying() } label: {
                Label("Following what's playing", systemImage: "play.circle.fill").lineLimit(1).frame(maxWidth: 260)
            }
            .tint(.accentColor)
            .help("Nothing is playing now. The map stays on the last artist and moves to the next one that plays. Click to stop following.")
        }
    }

    /// "‹ Library › Artist Map": the way back to the tab or page the map was asked for from, as the Query page shows its way back.
    private func returnBreadcrumb(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(action: action) {
                Image(systemName: "chevron.left")
                    .font(AppTypography.navigationIcon)
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(.separator.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(help)
            Button(title, action: action)
                .buttonStyle(.plain)
                .font(AppTypography.metadata)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(AppTypography.denseBadge)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("Artist Map").font(AppTypography.compactTitle)
            Spacer()
        }
    }

    // MARK: Controls

    private var controls: some View {
        ToolControlsFlow {
            Picker("Map", selection: $model.options.mode) {
                ForEach(ArtistMapModel.Options.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("Your top artists together, or the neighborhood of one artist.")
            if model.options.mode == .top {
                Picker("Artists", selection: $model.options.count) {
                    ForEach(ArtistMapModel.countChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .help("How many of your most played artists are on the map.")
            } else {
                Button { showingSeedSearch = true } label: {
                    Label(model.options.seedArtist ?? "Choose artist…", systemImage: "person.crop.circle.badge.plus").lineLimit(1)
                }
                .help("Search your library for the artist to draw the map from.")
                nowPlayingButton
                Picker("Reach", selection: $model.options.reach) {
                    Text("1 step").tag(1)
                    Text("2 steps").tag(2)
                }
                .help("One step shows the artists most similar to the seed. Two steps also shows the closest few of each of those.")
            }
            Picker("Period", selection: $model.options.periodId) {
                ForEach(model.rangeOptions) { Text($0.label).tag($0.id) }
            }
            .help(model.options.mode == .top
                  ? "The period that ranks your artists and sizes the dots."
                  : "Only artists you played in this period are on the map, and it sizes the dots.")
            HStack(spacing: 8) {
                Text("Minimum match").font(AppTypography.metadata)
                Slider(value: minMatchBinding, in: Double(ArtistMapModel.minMatchRange.lowerBound)...Double(ArtistMapModel.minMatchRange.upperBound), step: 5)
                    .frame(width: 140)
                Text("\(model.options.minMatchPercent)%").font(AppTypography.metadata).monospacedDigit().frame(width: 36, alignment: .leading)
            }
            .help("Show only links at least this strong. Last.fm scores similarity from 0 to 100%.")
            Picker("Color by", selection: $model.options.colorBy) {
                ForEach(ArtistMapModel.Options.ColorBy.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("Color each dot by the group of artists it belongs to, or by the country the artist is from (the eight commonest get a color each; where artists are from comes from Settings › Sync › Artist origins).")
            Toggle("Artwork", isOn: $model.options.showArtwork)
                .toggleStyle(.checkbox)
                .help("Draw each artist's picture on its dot. The colored ring still shows its group, or its country.")
            Toggle("Color wash", isOn: $model.options.colorWash)
                .toggleStyle(.checkbox)
                .help("A soft wash of color behind the map, taken from the pictures of the artists on it.")
            Toggle("Show artists I haven't played", isOn: $model.options.showGhosts)
                .toggleStyle(.checkbox)
                .help("Also draw the artists Last.fm says are most similar to yours that you've never played, as dashed dots.")
        }
    }

    private var minMatchBinding: Binding<Double> {
        Binding(get: { Double(model.options.minMatchPercent) }, set: { model.options.minMatchPercent = Int($0.rounded()) })
    }

    // MARK: Status

    private var statusStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(model.statusText).font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(2)
                if model.isLookingUp {
                    ProgressView(value: Double(model.lookupDone), total: Double(max(model.lookupTotal, 1))).frame(width: 140)
                    Text("\(model.lookupDone) of \(model.lookupTotal)").font(AppTypography.compactMetadata).monospacedDigit().foregroundStyle(.secondary)
                    Button("Stop") { model.stopLookup() }.controlSize(.small)
                } else if model.missingCount > 0 {
                    let noun = model.missingCount == 1 ? "artist" : "artists"
                    Button { model.lookUpMissing() } label: {
                        Label("\(model.lookupIsRefresh ? "Refresh" : "Look up") \(model.missingCount) \(noun)", systemImage: "arrow.triangle.2.circlepath")
                    }
                        .controlSize(.small)
                        .disabled(Connectivity.shared.isOffline)
                        .help(Connectivity.shared.isOffline
                              ? "Offline mode is on. Go online to look up similar artists."
                              : (model.lookupIsRefresh
                                 ? "These answers are more than 30 days old. They still draw the map; this asks Last.fm again."
                                 : "Asks Last.fm which artists are similar to each of these, a few at a time (about 40 seconds for 100). The answers are saved for 30 days, after which they are offered for a refresh."))
                }
                Spacer(minLength: 0)
            }
            if let message = model.lookupMessage {
                Text(message).font(AppTypography.compactMetadata).foregroundStyle(.orange)
            } else if !model.hasAnswers && model.scopeCount > 0 && !model.isLookingUp {
                Text("No similar-artist answers are saved for these artists yet. Look them up to draw the links.")
                    .font(AppTypography.compactMetadata).foregroundStyle(.orange)
            }
        }
    }

    private var legend: some View {
        AskFlowLayout(spacing: 16) {
            Text("Dot size = plays").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            Text("Line thickness = match").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            if model.options.mode == .seed {
                Text("Closer to the seed = stronger match").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            }
            if model.options.colorBy == .country {
                if model.countryLegend.isEmpty {
                    Text("Color = the artist's country (none known yet)").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                } else {
                    Text("Color = country:").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                    ForEach(model.countryLegend) { item in
                        HStack(spacing: 4) {
                            Circle().fill(item.color).frame(width: 8, height: 8)
                            Text("\(item.name) (\(item.artists))").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 4) {
                        Circle().fill(ArtistMapPalette.otherCountry).frame(width: 8, height: 8)
                        Text("others").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(ArtistMapPalette.unknownCountry).frame(width: 8, height: 8)
                        Text("not known").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Color = a group of artists that point at each other").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            }
            if model.options.showGhosts {
                Text("Dashed = not played").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Actions

    private func openArtist(_ name: String) { navigation.goToArtist(ArtistIdentity(name: name)) }

    private func query(_ name: String) {
        openQuery(ArtistMapLinks.querySpec(artist: name), "Artist Map · \(name)", "Tracks by \(name)")
    }
}

// MARK: - Canvas

private struct ArtistMapCanvas: View {
    @Bindable var model: ArtistMapModel
    let isFullScreen: Bool
    let onOpen: (String) -> Void
    let onQuery: (String) -> Void
    let onToggleFullScreen: () -> Void

    @State private var scale: CGFloat = 1
    @State private var pinchBase: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero
    /// True while a drag is going on, so letting go (or the drag being cancelled) is noticed whichever way it ends.
    @GestureState private var isDragging = false
    /// The dot being pulled, and how far its center is from where the pointer took hold of it.
    @State private var grab: (index: Int, dx: CGFloat, dy: CGFloat)?

    private let padding = ArtistMapModel.canvasPadding

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { context, size in draw(&context, size: size) }
                ForEach(Array(model.shown.nodes.enumerated()), id: \.element.key) { index, node in
                    hitArea(index: index, node: node, size: geo.size)
                }
                zoomControls
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGSize.self) { $0.size } action: { model.canvasChanged($0) }
            // A new seed is shown whole and in the middle, however the last map had been moved or zoomed.
            .onChange(of: model.seedKey) { scale = 1; pinchBase = 1; offset = .zero }
            // A drag that starts on a dot pulls that dot (and the dots joined to it follow); one that starts on empty space moves the map.
            .gesture(
                DragGesture(minimumDistance: 4)
                    .updating($isDragging) { _, state, _ in state = true }
                    .updating($drag) { value, state, _ in
                        if grab == nil, dotIndex(at: value.startLocation, size: geo.size) == nil { state = value.translation }
                    }
                    .onChanged { value in
                        if grab == nil, let index = dotIndex(at: value.startLocation, size: geo.size) {
                            let spot = screenPoint(index, size: geo.size)
                            grab = (index, spot.x - value.startLocation.x, spot.y - value.startLocation.y)
                            model.grabDot(index: index)
                        }
                        if let grab {
                            model.drag(to: ArtistMapPicture.unit(
                                forScreen: CGPoint(x: value.location.x + grab.dx, y: value.location.y + grab.dy), size: geo.size, padding: padding,
                                scale: drawnScale(geo.size), offset: offset, expansion: model.expansion
                            ))
                        }
                    }
                    .onEnded { value in
                        if grab == nil { offset = CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height) }
                    }
            )
            .onChange(of: isDragging) { _, active in
                if !active, grab != nil { model.releaseDot(); grab = nil }
            }
            .gesture(
                MagnifyGesture()
                    .onChanged { value in scale = min(5, max(0.6, pinchBase * value.magnification)) }
                    .onEnded { _ in pinchBase = scale }
            )
            .onTapGesture { model.selectedKey = nil }
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial)
                if model.options.colorWash {
                    let source = model.washSource
                    ColorWashView(imageURLs: [], strength: 0.85, images: source.images, imagesIdentity: source.identity, fadesIn: true)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Artist map with \(model.shown.nodes.count) artists")
    }

    /// The zoom the map is drawn at: yours, and in full screen also the enlargement that makes the map fill the window.
    private func drawnScale(_ size: CGSize) -> CGFloat { isFullScreen ? scale * model.fillFactor(for: size) : scale }

    private func screenPoint(_ index: Int, size: CGSize) -> CGPoint {
        guard index < model.positions.count else { return .zero }
        return ArtistMapPicture.point(
            model.positions[index], size: size, padding: padding, scale: drawnScale(size),
            offset: CGSize(width: offset.width + drag.width, height: offset.height + drag.height), expansion: model.expansion
        )
    }

    private func displayRadius(_ node: ArtistMapGraph.Node, size: CGSize) -> CGFloat { ArtistMapPicture.displayRadius(model.radius(of: node), scale: drawnScale(size)) }

    /// The dot under `point`, if any (the nearest when several overlap).
    private func dotIndex(at point: CGPoint, size: CGSize) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, node) in model.shown.nodes.enumerated() {
            let spot = screenPoint(index, size: size)
            let distance = hypot(spot.x - point.x, spot.y - point.y)
            if distance <= max(displayRadius(node, size: size), 12), best == nil || distance < best!.distance { best = (index, distance) }
        }
        return best?.index
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let picture = ArtistMapPicture.make(from: model, selectedKey: model.selectedKey, hoveredKey: model.hoveredKey, artwork: model.options.showArtwork, showsPins: true)
        picture.draw(
            &context, size: size, scale: drawnScale(size),
            offset: CGSize(width: offset.width + drag.width, height: offset.height + drag.height), expansion: model.expansion
        )
    }

    @ViewBuilder
    private func hitArea(index: Int, node: ArtistMapGraph.Node, size: CGSize) -> some View {
        let r = max(displayRadius(node, size: size), 12)
        let dot = Color.clear
            .frame(width: r * 2, height: r * 2)
            .contentShape(Circle())
            .onTapGesture { model.selectedKey = node.key }
            .onHover { inside in
                if inside { model.hoveredKey = node.key } else if model.hoveredKey == node.key { model.hoveredKey = nil }
            }
            .accessibilityElement()
            .accessibilityLabel(node.isGhost ? "\(node.name), not played" : "\(node.name), \(node.plays) plays")
            .accessibilityAddTraits(.isButton)
            // Double-clicking a dragged dot puts it back where the map placed it.
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.unpinDot(index: index) })
        // The tooltip goes on the outside of the dot's own menu (a tooltip further out would replace the ones inside it), but on the dot
        // itself, before it is moved into place: `.position` makes a view as big as the whole map, and a tooltip over the whole map is
        // not shown again when the pointer moves from one dot to the next.
        Group {
            if model.isSimulating {
                // While the dots move, nothing here needs a menu or a tooltip: keep the views cheap.
                dot
            } else if node.isGhost {
                dot.contextMenu {
                    Button("View on Last.fm") { if let url = ArtistMapLinks.lastfmURL(artist: node.name) { NSWorkspace.shared.open(url) } }
                }
            } else {
                dot.entityContextMenu(target: ImageTarget(kind: .artist, artist: node.name, album: nil, track: nil), onOpen: { onOpen(node.name) })
            }
        }
        .help(model.isSimulating ? "" : model.tooltip(atIndex: index))
        .position(screenPoint(index, size: size))
    }

    private var zoomControls: some View {
        VStack(spacing: 4) {
            Button(action: onToggleFullScreen) {
                Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help(isFullScreen ? "Leave full screen (Esc)" : "Full screen: the map fills the window")
            // Escape leaves full screen: an invisible button that exists only while the map is full screen.
            .background {
                if isFullScreen {
                    Button("Leave full screen", action: onToggleFullScreen).keyboardShortcut(.escape, modifiers: []).frame(width: 0, height: 0).opacity(0)
                }
            }
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { model.options.showPanel.toggle() }
            } label: { Image(systemName: "sidebar.right") }
            .help(model.options.showPanel ? "Hide the panel on the right" : "Show the panel on the right: the selected artist and its closest links")
            ShareButton(title: "the Artist Map", iconOnly: true, card: { ArtistMapShare.card(model: model) }, isEnabled: !model.shown.nodes.isEmpty)
            if !model.pinned.isEmpty {
                Button { model.resetDraggedDots() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Put the dots you moved back where the map placed them (or double-click one dot)")
            }
            Button { zoom(by: 1.3) } label: { Image(systemName: "plus") }.help("Zoom in")
            Button { zoom(by: 1 / 1.3) } label: { Image(systemName: "minus") }.help("Zoom out")
            Button { scale = 1; pinchBase = 1; offset = .zero } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }.help("Fit the whole map")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(10)
    }

    private func zoom(by factor: CGFloat) {
        scale = min(5, max(0.6, scale * factor))
        pinchBase = scale
    }
}

// MARK: - Panel

private struct ArtistMapPanel: View {
    let model: ArtistMapModel
    let onOpen: (String) -> Void
    let onQuery: (String) -> Void
    let onSeed: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let selection = model.selection {
                header(selection)
                Divider()
                links(selection)
                actions(selection)
            } else {
                Text("Select an artist to see who it is closest to.")
                    .font(AppTypography.supporting).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func header(_ s: ArtistMapModel.Selection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(s.node.name).font(AppTypography.sectionTitle).lineLimit(2)
                CustomItemIcons(artist: s.node.name, font: AppTypography.supporting)
            }
            if s.node.isGhost {
                Text("You haven't played this artist.").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            } else {
                if let origin = s.origin, origin.state == .known {
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.and.ellipse").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                        Text("\(origin.label) \(origin.text)").font(AppTypography.compactMetadata).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 6) {
                    Circle().fill(ArtistMapPalette.color(group: s.group)).frame(width: 10, height: 10)
                    Text(ArtistMapModel.groupDescription(selected: s.node.name, leader: s.groupName, size: s.groupSize)).font(AppTypography.compactMetadata)
                }
                .help(s.groupMembers.isEmpty ? "Not in a group of at least three artists that point at each other."
                      : "Its group's other biggest members: " + s.groupMembers.joined(separator: ", ") + (s.groupSize - 1 > s.groupMembers.count ? ", and more." : "."))
                if let groupOrigin = s.groupOrigin {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "globe").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                        Text(groupOrigin).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(s.node.key == model.seedKey ? "The seed · \(s.node.plays.formatted()) plays" : "\(s.node.plays.formatted()) plays in this period")
                    .font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func links(_ s: ArtistMapModel.Selection) -> some View {
        Text("Closest links").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
        if s.links.isEmpty {
            Text("No links at this minimum match.").font(AppTypography.supporting).foregroundStyle(.secondary)
        } else {
            ForEach(s.links.prefix(6)) { link in
                Button { model.selectedKey = link.key } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if !link.isGhost, link.group != s.group {
                                Circle().fill(model.color(forKey: link.key, group: link.group)).frame(width: 8, height: 8)
                            }
                            Text(link.name).font(AppTypography.supporting).lineLimit(1)
                            CustomItemIcons(artist: link.name, font: AppTypography.compactMetadata)
                            Spacer(minLength: 4)
                            Text("\(Int((link.weight * 100).rounded()))%").font(AppTypography.compactMetadata).monospacedDigit().foregroundStyle(.secondary)
                        }
                        ProgressView(value: link.weight).progressViewStyle(.linear).controlSize(.mini)
                    }
                }
                .buttonStyle(.plain)
                // The explanation of the dot is in the tooltip: a line of its own was cut off in the panel.
                .help(Self.directionText(selected: s.node.name, link: link) + (!link.isGhost && link.group != s.group
                      ? (link.group >= 0 ? " The colored dot marks a link in a different group from \(s.node.name)." : " The gray dot marks a link that is not in any group.") : ""))
            }
            if let top = s.links.first, top.outgoing > 0, top.incoming > 0, abs(top.outgoing - top.incoming) >= 0.05 {
                Text("The line uses the higher of the two directions. \(Self.directionText(selected: s.node.name, link: top))")
                    .font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            }
        }
    }

    private func actions(_ s: ArtistMapModel.Selection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if s.node.isGhost {
                Button { if let url = ArtistMapLinks.lastfmURL(artist: s.node.name) { NSWorkspace.shared.open(url) } } label: {
                    Label("View on Last.fm", systemImage: "safari").frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Button { onOpen(s.node.name) } label: { Label("Open artist page", systemImage: "person.crop.circle").frame(maxWidth: .infinity, alignment: .leading) }
                Button { onQuery(s.node.name) } label: { Label("Open in Query", systemImage: "tablecells").frame(maxWidth: .infinity, alignment: .leading) }
                if s.node.key != model.seedKey {
                    Button { onSeed(s.node.name) } label: { Label("Map from this artist", systemImage: "scope").frame(maxWidth: .infinity, alignment: .leading) }
                        .help("Draw a map with this artist in the middle.")
                }
            }
        }
        .controlSize(.small)
    }

    private static func directionText(selected: String, link: ArtistMapModel.Link) -> String {
        func pct(_ v: Double) -> String { v > 0 ? "\(Int((v * 100).rounded()))%" : "not listed" }
        return "\(selected) lists \(link.name) at \(pct(link.outgoing)); \(link.name) lists \(selected) at \(pct(link.incoming))."
    }
}

#if DEBUG
extension ArtistMapModel {
    /// Made-up artists for the offscreen snapshots: three clusters, a few bridges between them, some never-played artists and some awkward
    /// names (very long, another script).
    private static func sampleData(artists: Int) -> (scope: [ArtistMapEntry], answers: [String: [SimilarArtist]]) {
        var rng = SeededRandom(seed: 7)
        var scope: [ArtistMapEntry] = []
        var answers: [String: [SimilarArtist]] = [:]
        var firstOfCluster: [String] = []
        let clusters = ["Alpha", "Bravo", "Charlie"]
        for (c, cluster) in clusters.enumerated() {
            let names = (1...max(artists / 3, 4)).map { i -> String in
                switch i {
                case 3: "\(cluster) Band With A Very Long Name That Keeps Going"
                case 5: "日本のバンド \(cluster)"
                default: "\(cluster) \(i)"
                }
            }
            firstOfCluster.append(names[0])
            for (i, name) in names.enumerated() { scope.append(ArtistMapEntry(name: name, plays: max(20, 4000 / (i + 1) - c * 150))) }
            for (i, name) in names.enumerated() {
                var list: [SimilarArtist] = []
                for j in names.indices where j != i {
                    let r = Double(rng.next() % 1000) / 1000
                    if r < 0.28 { list.append(SimilarArtist(name: names[j], match: 0.35 + r * 2)) }
                }
                if i % 6 == 0 { list.append(SimilarArtist(name: "Never Played \(c)-\(i % 5)", match: 0.5 + Double(i % 4) * 0.1)) }
                answers[ArtistMapNames.key(name), default: []] += list
            }
        }
        for c in clusters.indices {
            let from = ArtistMapNames.key(firstOfCluster[c]), to = firstOfCluster[(c + 1) % clusters.count]
            answers[from, default: []].append(SimilarArtist(name: to, match: 0.45))
        }
        return (scope, answers)
    }

    /// Marks some artists as waiting for a lookup (and, if `stale`, as old answers to refresh), so a snapshot shows the status strip's button.
    func installSampleWaiting(count: Int, stale: Bool) {
        let names = shown.nodes.filter { !$0.isGhost }.prefix(count).map(\.name)
        lookupTargets = names
        if stale { staleKeys = Set(names.map { ArtistMapNames.key($0) }) }
        answeredCount = max(0, scopeCount - names.count)
    }

    /// Pictures for two artists in three, made up (a color block with a stripe), so the snapshots show how artwork sits on a dot.
    func installSampleArtwork() {
        for (index, node) in shown.nodes.enumerated() where !node.isGhost && index % 3 != 1 {
            let image = NSImage(size: NSSize(width: 120, height: 120))
            image.lockFocus()
            NSColor(hue: CGFloat((index * 37) % 100) / 100, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 120, height: 120).fill()
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSRect(x: 0, y: 50, width: 120, height: 22).fill()
            image.unlockFocus()
            artwork[node.key] = image
        }
    }

    private func install(scope: [ArtistMapEntry], answers: [String: [SimilarArtist]], graph: ArtistMapGraph, positions: [CGPoint]) {
        self.scope = scope
        libraryKeys = Set(scope.map { ArtistMapNames.key($0.name) })
        self.answers = answers
        scopeCount = scope.count
        answeredCount = scope.count
        hasAnswers = true
        shown = graph
        groups = ArtistMapGroups.find(in: graph)
        self.positions = positions
        basePositions = positions
        layoutVersion += 1
        isLoadingHistory = false
        hasHistory = true
        isSnapshotSample = true
    }

    /// A made-up map for the offscreen snapshots.
    static func sample(container: ModelContainer, artists: Int = 60, showGhosts: Bool = true, minMatch: Int = 40, canvas: CGSize = ArtistMapLayout.defaultCanvas) -> ArtistMapModel {
        let model = ArtistMapModel(container: container)
        model.canvasSize = canvas
        let data = sampleData(artists: artists)
        model.options.showGhosts = showGhosts
        model.options.minMatchPercent = minMatch
        let keys = Set(data.scope.map { ArtistMapNames.key($0.name) })
        let graph = ArtistMapGraph.build(scope: data.scope, libraryKeys: keys, neighbors: data.answers).filtered(minMatch: Double(minMatch) / 100, showGhosts: showGhosts)
        let top = graph.nodes.map(\.plays).max() ?? 1
        let positions = ArtistMapLayout.force(graph: graph, canvas: canvas, radii: graph.nodes.map { Double(radius(of: $0, maxPlays: top, scale: dotScale(for: canvas))) })
        model.install(scope: data.scope, answers: data.answers, graph: graph, positions: positions)
        model.installSampleArtwork()
        // An artist that has a picture, so a snapshot shows the selection ring over artwork.
        model.selectedKey = graph.nodes.first { $0.name.hasPrefix("Bravo") && model.artwork[$0.key] != nil }?.key ?? graph.nodes.first?.key
        return model
    }

    /// Gives the artists of a made-up map origins (three clusters, each mostly from one country, some artists with none) and colors it by country.
    func installSampleOrigins() {
        var snapshot = QueryOriginSnapshot(lookupsOn: true)
        func place(_ city: String, _ country: String, _ code: String) -> OriginPlace { OriginPlace(city: city, region: nil, country: country, countryCode: code) }
        let pools: [[OriginPlace]] = [
            [place("City A", "United Kingdom", "GB"), place("City A", "United Kingdom", "GB"), place("City B", "United Kingdom", "GB"), place("City C", "Ireland", "IE")],
            [place("City D", "United States", "US"), place("City E", "United States", "US"), place("City F", "United States", "US"), place("City G", "Canada", "CA")],
            [place("City H", "Sweden", "SE"), place("City I", "Germany", "DE"), place("City J", "Japan", "JP"), place("City K", "Sweden", "SE")],
        ]
        for node in shown.nodes where !node.isGhost {
            let cluster = node.name.contains("Alpha") ? 0 : node.name.contains("Bravo") ? 1 : 2
            let spread = node.name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
            if spread % 9 == 0 { continue }
            snapshot.entries[TextNormalization.artistIdentityKey(node.name)] = OriginEntrySnapshot(
                status: .found, mbid: "m", matchedName: nil, kind: .group, place: pools[cluster][spread % pools[cluster].count], candidates: [], resolvedAt: Date()
            )
        }
        origins = snapshot
        options.colorBy = .country
        refreshCountries()
    }

    /// A made-up map drawn from a seed, for the offscreen snapshots.
    static func sampleSeed(container: ModelContainer, steps: Int = 2, showGhosts: Bool = true, minMatch: Int = 30, canvas: CGSize = ArtistMapLayout.defaultCanvas) -> ArtistMapModel {
        let model = ArtistMapModel(container: container)
        model.canvasSize = canvas
        let data = sampleData(artists: 90)
        var answers = data.answers
        let seed = "Bravo 2"
        // The seed's own answer is long and strong, as a real one is; only the seed and its neighbors have answers, like a real lookup.
        let library = Dictionary(data.scope.map { (ArtistMapNames.key($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        var seedList = (answers[ArtistMapNames.key(seed)] ?? []).filter { library[ArtistMapNames.key($0.name)] != nil }
        for (i, entry) in data.scope.filter({ $0.name.hasPrefix("Alpha") || $0.name.hasPrefix("Charlie") }).prefix(6).enumerated() {
            seedList.append(SimilarArtist(name: entry.name, match: 0.32 + Double(i) * 0.03))
        }
        seedList.append(SimilarArtist(name: "Never Played Seed", match: 0.62))
        answers[ArtistMapNames.key(seed)] = seedList
        let ringKeys = Set(ArtistMapSeedScope.build(seed: seed, library: library, answers: answers, steps: 1).scope.map { ArtistMapNames.key($0.name) })
        answers = answers.filter { ringKeys.contains($0.key) }
        let result = ArtistMapSeedScope.build(seed: seed, library: library, answers: answers, steps: steps)
        model.options.mode = .seed
        model.options.seedArtist = seed
        model.options.reach = steps
        model.options.showGhosts = showGhosts
        model.options.minMatchPercent = minMatch
        model.library = library
        let graph = ArtistMapGraph.build(scope: result.scope, libraryKeys: Set(library.keys), neighbors: answers)
            .filtered(minMatch: Double(minMatch) / 100, showGhosts: showGhosts, alwaysKeep: ArtistMapNames.key(seed))
        let groups = ArtistMapGroups.find(in: graph)
        let order = graph.nodes.indices.sorted { a, b in
            let ga = groups.groupOfNode[a] < 0 ? Int.max : groups.groupOfNode[a], gb = groups.groupOfNode[b] < 0 ? Int.max : groups.groupOfNode[b]
            return ga != gb ? ga < gb : a < b
        }
        let top = graph.nodes.map(\.plays).max() ?? 1
        let positions = ArtistMapLayout.radial(graph: graph, seedKey: ArtistMapNames.key(seed), canvas: canvas, radii: graph.nodes.map { Double(radius(of: $0, maxPlays: top)) }, order: order)
        model.install(scope: result.scope, answers: answers, graph: graph, positions: positions)
        model.lookupTargets = result.lookups
        model.installSampleArtwork()
        model.selectedKey = ArtistMapNames.key(seed)
        return model
    }
}
#endif

#if DEBUG
extension ArtistMapModel {
    /// Removes the map's saved answers (in the copy of a library the test runs on), so a run starts with real lookups to make.
    func clearSavedAnswers() async {
        let container = self.container
        await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            let entries = (try? context.fetch(FetchDescriptor<SimilarityLookupCacheEntry>())) ?? []
            for entry in entries where entry.cacheKey.hasPrefix("artistmap") { context.delete(entry) }
            try? context.save()
        }.value
    }

    /// What the self-driving tour (`Tour`) does on this screen, the way a person would use it, against a stand-in Last.fm server: look up
    /// a whole map, drag the slider, select artists, change the count (stopping and restarting lookups on the way), switch to a seed and
    /// back. Logs what it did, so a crash or a stall shows up in the tour's log.
    func runTourScript() async {
        func log(_ line: String) { Tour.log("ARTISTMAP \(line)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func waitForLookups(_ limit: Double) async {
            let end = Date().addingTimeInterval(limit)
            while isLookingUp, Date() < end { await pause(0.4) }
        }
        log("script start")
        await clearSavedAnswers()
        options.mode = .top
        options.periodId = "alltime"
        options.count = 100
        options.minMatchPercent = 40
        // Read the (now empty) saved answers again even if no setting changed, so there are real lookups to make.
        await rescope()
        await pause(2)
        log("top \(scopeCount) artists, \(lookupTargets.count) to look up")
        lookUpMissing()
        await waitForLookups(120)
        log("lookups done: \(answeredCount) answered, \(shown.edges.count) links, lookingUp=\(isLookingUp)")
        for percent in [30, 50, 70, 90, 60, 40] {
            options.minMatchPercent = percent
            await pause(0.7)
        }
        for node in shown.nodes.prefix(6) { selectedKey = node.key; await pause(0.3) }
        options.showGhosts = true; await pause(1.5)
        options.showArtwork = false; await pause(1)
        options.showArtwork = true; await pause(1)
        options.showGhosts = false; await pause(1)
        // A bigger map: stop its lookups part-way, then carry on.
        options.count = 200
        await pause(2.5)
        lookUpMissing()
        await pause(4)
        stopLookup()
        await pause(1.5)
        log("stopped part-way: \(answeredCount) answered, lookingUp=\(isLookingUp)")
        lookUpMissing()
        await waitForLookups(180)
        log("200 map: \(answeredCount) answered, \(shown.edges.count) links")
        for count in [25, 10, 100] { options.count = count; await pause(2) }
        // From a seed.
        let artists = shown.nodes.filter { !$0.isGhost }.map(\.name)
        if let first = artists.first {
            chooseSeed(first)
            await pause(3)
            await waitForLookups(90)
            log("seed \(first): \(shown.nodes.count) artists, \(shown.edges.count) links")
            options.reach = 2; await pause(3)
            for percent in [30, 60, 45] { options.minMatchPercent = percent; await pause(0.7) }
            options.showGhosts = true; await pause(1.5)
            if artists.count > 1 { chooseSeed(artists[1]); await pause(3); await waitForLookups(90) }
            options.reach = 1; await pause(2)
        }
        options.mode = .top
        await pause(3)
        log("script done")
    }
}
#endif
