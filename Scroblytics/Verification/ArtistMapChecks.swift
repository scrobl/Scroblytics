import Foundation
import AppKit
import SwiftData
import SwiftUI
import CoreGraphics

#if DEBUG
/// `SCROBLYTICS_ARTISTMAP_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): the Artist Map engine on made-up artists. How Last.fm
/// names are joined to yours, the graph (both directions of a score, never-played neighbors, the slider and toggle), the groups, the layout
/// (deterministic, inside the square, no two dots on top of each other, linked artists closer), the lookups (saved answers first, never any
/// network while offline, a failure never recorded as "nothing similar") and the local answer cache. Exits 0 on success.
enum ArtistMapChecks {
    @MainActor
    private final class Report {
        var failures = 0
        func check(_ label: String, _ ok: Bool, _ detail: String = "") {
            print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
            if !ok { failures += 1 }
        }
    }

    /// A value several tasks can share.
    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ value: T) { self.value = value }
        func with<R>(_ body: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return body(&value) }
    }

    /// Stands in for Last.fm and the saved answers.
    private final class StubProvider: ArtistMapNeighborProviding, @unchecked Sendable {
        let saved: Box<[String: [SimilarArtist]]>
        let stale: [String: [SimilarArtist]]
        let answers: [String: [SimilarArtist]]
        let failing: Set<String>
        let delay: UInt64
        let calls = Box<[String]>([])

        init(saved: [String: [SimilarArtist]] = [:], stale: [String: [SimilarArtist]] = [:], answers: [String: [SimilarArtist]] = [:], failing: Set<String> = [], delay: UInt64 = 0) {
            self.saved = Box(saved)
            self.stale = stale
            self.answers = answers
            self.failing = failing
            self.delay = delay
        }

        func savedNeighbors(of artist: String) async -> [SimilarArtist]? { saved.with { $0[artist] } }
        func staleNeighbors(of artist: String) async -> [SimilarArtist]? { stale[artist] }

        func fetchNeighbors(of artist: String) async throws -> [SimilarArtist] {
            calls.with { $0.append(artist) }
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            if failing.contains(artist) { throw URLError(.notConnectedToInternet) }
            let list = answers[artist] ?? []
            saved.with { $0[artist] = list }
            return list
        }
    }

    private static func sim(_ name: String, _ match: Double) -> SimilarArtist { SimilarArtist(name: name, match: match) }
    private static func key(_ name: String) -> String { ArtistMapNames.key(name) }
    private static func distance(_ p: CGPoint, _ q: CGPoint) -> Double { hypot(Double(p.x - q.x), Double(p.y - q.y)) }
    /// The distance between two positions in points on the layout's default canvas (the unit square is stretched to it).
    private static func points(_ p: CGPoint, _ q: CGPoint) -> Double {
        let canvas = ArtistMapLayout.defaultCanvas
        return hypot(Double(p.x - q.x) * Double(canvas.width), Double(p.y - q.y) * Double(canvas.height))
    }
    private static let clearance = 2 * ArtistMapLayout.defaultRadius + ArtistMapLayout.defaultGap

    /// Every name pointing at all the others at 70%.
    private static func clique(_ names: [String]) -> [String: [SimilarArtist]] {
        var out: [String: [SimilarArtist]] = [:]
        for name in names { out[key(name)] = names.filter { $0 != name }.map { sim($0, 0.7) } }
        return out
    }

    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_ARTISTMAP_CHECK"] != nil else { return }
        Task { @MainActor in
            let report = Report()
            namesAndScope(report)
            let graph = graphChecks(report)
            sliderChecks(report, graph)
            groupChecks(report)
            layoutChecks(report, container)
            seedChecks(report)
            refinementChecks(report, container)
            await lookupChecks(report)
            await cacheChecks(report, container)
            await showInMapChecks(report, container)
            print(report.failures == 0 ? "ALL CHECKS PASSED" : "\(report.failures) CHECK(S) FAILED")
            exit(report.failures == 0 ? 0 : 1)
        }
    }

    // MARK: Names and scope

    @MainActor
    private static func namesAndScope(_ r: Report) {
        let joined = key("The Artist A") == key("artist a") && key("Artist & B") == key("Artist and B")
        let folded = key("Café Band") == key("Cafe Band") && key("Band-C") == key("Band C")
        let punctuated = key("Band: D") == key("Band:D") && key("Jim O'Rourke") == key("Jim O’Rourke")
        r.check("case, accents, “The”, “&”/“and” and punctuation all join", joined && folded && punctuated)
        let apart = key("Artist A") != key("Artist B")
        let edgeCases = key("The") == "the" && key("").isEmpty && key("!!!").isEmpty
        r.check("different artists stay apart; a name that is only “The” keeps it; empty stays empty", apart && edgeCases)
        r.check("a name in another script keeps its letters", key("日本のバンド") == "日本のバンド")

        func play(_ artist: String, _ day: Int) -> ScrobbleSnapshot {
            ScrobbleSnapshot(artistName: artist, albumName: "Album", trackName: "Track", imageURL: nil, playedAt: Date(timeIntervalSince1970: Double(day) * 86_400))
        }
        let history = [play("Artist A", 1), play("Artist A", 2), play("The Artist A", 3), play("Artist B", 3), play("Artist B", 40), play("Artist C", 41), play("Artist C", 42), play("Artist Old", 1)]
        let top2 = ArtistMapScope.top(snapshots: history, count: 2)
        let plays = top2.entries.map(\.plays)
        r.check("the top artists are ranked by plays, spellings that join counting together", plays == [3, 2] && top2.entries[0].name.hasSuffix("Artist A"), "\(top2.entries)")
        let everyone = Set(["Artist A", "Artist B", "Artist C", "Artist Old"].map(key))
        r.check("the library is every artist ever played, not just those on the map", top2.libraryKeys == everyone, "\(top2.libraryKeys)")
        let late = ArtistMapScope.top(snapshots: history, count: 5, from: Date(timeIntervalSince1970: 30 * 86_400), to: nil)
        r.check("a period counts only its plays but keeps the whole library", late.entries.map(\.name) == ["Artist C", "Artist B"] && late.libraryKeys.count == 4, "\(late.entries)")
        let none = ArtistMapScope.top(snapshots: history, count: 0).entries.isEmpty && ArtistMapScope.top(snapshots: history, count: -3).entries.isEmpty
        r.check("a count of zero or below gives an empty map", none)
        // A big history: 367,000 plays by 4,000 artists, in a few spellings each.
        var big: [ScrobbleSnapshot] = []
        big.reserveCapacity(367_000)
        for i in 0..<367_000 { big.append(play(i % 7 == 0 ? "the band \(i % 4_000)" : "Band \(i % 4_000)", i % 900)) }
        let started = Date()
        let bigTop = ArtistMapScope.top(snapshots: big, count: 200)
        let seconds = Date().timeIntervalSince(started)
        print("INFO  top 200 of 4,000 artists over 367,000 plays took \(String(format: "%.2f", seconds)) s")
        r.check("choosing the top 200 of a 367,000-play history takes well under 3 seconds", bigTop.entries.count == 200 && bigTop.libraryKeys.count == 4_000 && seconds < 3, "\(seconds) s")
    }

    // MARK: Graph

    @MainActor
    private static func graphChecks(_ r: Report) -> ArtistMapGraph {
        let names = [("Artist D", 40), ("Artist A", 100), ("Artist C", 60), ("Artist B", 80), ("Artist E", 20)]
        let scope = names.map { ArtistMapEntry(name: $0.0, plays: $0.1) }
        let library = Set(["artist a", "artist b", "artist c", "artist d", "artist e", "artist f"])
        var answers: [String: [SimilarArtist]] = [:]
        answers[key("Artist A")] = [sim("Artist B", 0.8), sim("Artist C", 0.5), sim("Artist F", 0.9), sim("Artist A", 0.7), sim("artist b", 0.85), sim("Ghost One", 0.6)]
        answers[key("Artist B")] = [sim("Artist A", 0.6), sim("Artist D", 0.3), sim("Ghost One", 0.5), sim("Ghost Two", 0.25)]
        answers[key("Artist E")] = [sim("The Artist A", 0.45)]
        let graph = ArtistMapGraph.build(scope: scope, libraryKeys: library, neighbors: answers)
        let order = graph.nodes.map(\.name)
        r.check("the busiest artist comes first, then the rest in order, then the never-played", order == ["Artist A", "Artist B", "Artist C", "Artist D", "Artist E", "Ghost One"], "\(order)")

        func edge(_ a: String, _ b: String) -> ArtistMapGraph.Edge? {
            guard let i = graph.index(ofKey: key(a)), let j = graph.index(ofKey: key(b)) else { return nil }
            return graph.edges.first { ($0.a == i && $0.b == j) || ($0.a == j && $0.b == i) }
        }
        let ab = edge("Artist A", "Artist B")
        r.check("both directions of a score are kept, and the line takes the higher", ab?.aToB == 0.85 && ab?.bToA == 0.6 && ab?.weight == 0.85, "\(String(describing: ab))")
        let ac = edge("Artist A", "Artist C"), bd = edge("Artist B", "Artist D")
        r.check("a score listed one way only still joins the two", ac?.aToB == 0.5 && ac?.bToA == 0 && bd?.weight == 0.3)
        let ae = edge("Artist A", "Artist E")
        r.check("another spelling of the same artist (“The Artist A”) is the same dot", ae?.aToB == 0 && ae?.bToA == 0.45)
        r.check("an artist is never joined to itself", !graph.edges.contains { $0.a == $0.b })
        r.check("a neighbor you have played but who isn't on the map is left off", graph.index(ofKey: key("Artist F")) == nil)
        let ghostOne = graph.index(ofKey: key("Ghost One")) != nil, ghostTwo = graph.index(ofKey: key("Ghost Two")) != nil
        r.check("a never-played neighbor is a dot only when listed strongly enough (Ghost Two at 25% is not)", ghostOne && !ghostTwo)
        let ghostLinks = graph.edges.filter { $0.b == 5 }.map(\.aToB).sorted()
        r.check("the never-played dot is joined to each artist that lists it", graph.nodes[5].isGhost && graph.nodes[5].plays == 0 && ghostLinks == [0.5, 0.6], "\(ghostLinks)")
        r.check("in all there are 6 dots and 6 lines", graph.nodes.count == 6 && graph.edges.count == 6, "\(graph.nodes.count) \(graph.edges.count)")

        let twoSpellings = [ArtistMapEntry(name: "artist a", plays: 40), ArtistMapEntry(name: "Artist A", plays: 60)]
        let merged = ArtistMapGraph.build(scope: twoSpellings, libraryKeys: library, neighbors: [:])
        r.check("two spellings of one artist become one dot with their plays added, shown as the busier spelling", merged.nodes.count == 1 && merged.nodes[0].plays == 100 && merged.nodes[0].name == "Artist A")
        r.check("no artists give an empty graph", ArtistMapGraph.build(scope: [], libraryKeys: [], neighbors: [:]).nodes.isEmpty)

        let many = (1...30).map { sim(String(format: "Ghost %02d", $0), 0.9 - Double($0) * 0.01) }
        let two = [ArtistMapEntry(name: "Artist A", plays: 9), ArtistMapEntry(name: "Artist B", plays: 8)]
        var cappedAnswers: [String: [SimilarArtist]] = [:]
        cappedAnswers[key("Artist A")] = many
        cappedAnswers[key("Artist B")] = [sim("Ghost 30", 0.9)]
        let capped = ArtistMapGraph.build(scope: two, libraryKeys: library, neighbors: cappedAnswers)
        let cappedGhosts = capped.nodes.filter(\.isGhost).map(\.name)
        r.check("never-played dots are capped at \(ArtistMapGraph.ghostCap)", cappedGhosts.count == ArtistMapGraph.ghostCap, "\(cappedGhosts.count)")
        let rankedFirst = cappedGhosts.first == "Ghost 30" && cappedGhosts.contains("Ghost 24") && !cappedGhosts.contains("Ghost 28")
        r.check("and the ones several of your artists point at rank first, even when each link is weaker", rankedFirst, "\(cappedGhosts.prefix(3)) … \(cappedGhosts.suffix(2))")
        return graph
    }

    // MARK: Slider and toggle

    @MainActor
    private static func sliderChecks(_ r: Report, _ graph: ArtistMapGraph) {
        let atForty = graph.filtered(minMatch: 0.4, showGhosts: false)
        let keepsD = atForty.nodes.contains { $0.name == "Artist D" }
        r.check("the slider hides the weaker lines and keeps every artist you play, linked or not", atForty.nodes.count == 5 && atForty.edges.count == 3 && keepsD, "\(atForty.nodes.count) \(atForty.edges.count)")
        let atFifty = graph.filtered(minMatch: 0.5, showGhosts: false)
        r.check("a line exactly at the minimum stays", atFifty.edges.contains { $0.weight == 0.5 })
        let withGhosts = graph.filtered(minMatch: 0.4, showGhosts: true)
        r.check("the never-played toggle adds the dot with its lines", withGhosts.nodes.count == 6 && withGhosts.edges.count == 5)
        let atFiftyFive = graph.filtered(minMatch: 0.55, showGhosts: true)
        r.check("only the lines that clear the slider are kept, and the dot stays while one of them reaches it", atFiftyFive.edges.count == 2 && atFiftyFive.nodes.contains { $0.isGhost })
        let atSeventy = graph.filtered(minMatch: 0.7, showGhosts: true)
        r.check("a never-played dot with no line left is dropped", !atSeventy.nodes.contains { $0.isGhost })
        let valid = atForty.edges.allSatisfy { $0.a >= 0 && $0.b < atForty.nodes.count && $0.a < $0.b }
        r.check("the filtered graph's lines point at real dots", valid)
    }

    // MARK: Groups

    @MainActor
    private static func groupChecks(_ r: Report) {
        let xs = ["X1", "X2", "X3", "X4"], ys = ["Y1", "Y2", "Y3"], pair = ["P1", "P2"]
        var answers = clique(xs).merging(clique(ys)) { a, _ in a }.merging(clique(pair)) { a, _ in a }
        answers[key("X4")]?.append(sim("Y1", 0.35))
        let plays = [90, 80, 70, 60, 50, 40, 30, 5, 4, 10]
        let scope: [ArtistMapEntry] = zip(xs + ys + pair + ["Z"], plays).map { ArtistMapEntry(name: $0, plays: $1) }
        let libraryKeys = Set(scope.map { key($0.name) })
        let graph = ArtistMapGraph.build(scope: scope, libraryKeys: libraryKeys, neighbors: answers)
        let groups = ArtistMapGroups.find(in: graph)
        func groupOf(_ name: String) -> Int { graph.index(ofKey: key(name)).map { groups.groupOfNode[$0] } ?? -9 }
        r.check("two clusters are found, the larger first", groups.names.count == 2 && groups.sizes == [4, 3], "\(groups.names) \(groups.sizes)")
        let xGroup = Set(xs.map(groupOf)), yGroup = Set(ys.map(groupOf))
        r.check("each artist is in its own cluster, a weak link between clusters doesn't merge them", xGroup == [0] && yGroup == [1])
        r.check("a cluster is named after its busiest artist", groups.names == ["X1", "Y1"])
        r.check("a pair or a lone artist is in no group", groupOf("P1") == -1 && groupOf("P2") == -1 && groupOf("Z") == -1)

        var sameEveryTime = true
        for seed in 0..<6 {
            var rng = SeededRandom(seed: UInt64(seed + 1))
            let shuffled = ArtistMapGraph.build(scope: scope.shuffled(using: &rng), libraryKeys: libraryKeys, neighbors: answers)
            let found = ArtistMapGroups.find(in: shuffled)
            for index in shuffled.nodes.indices where found.groupOfNode[index] != groupOf(shuffled.nodes[index].name) { sameEveryTime = false }
        }
        r.check("the same artists give the same groups whatever order they arrive in", sameEveryTime)

        var withGhostAnswers = answers
        withGhostAnswers[key("X1")] = (answers[key("X1")] ?? []) + [sim("Ghost One", 0.9)]
        let withGhost = ArtistMapGraph.build(scope: scope, libraryKeys: libraryKeys, neighbors: withGhostAnswers)
        let ghostGroups = ArtistMapGroups.find(in: withGhost)
        r.check("a never-played dot is never in a group", withGhost.nodes.last?.isGhost == true && ghostGroups.groupOfNode[withGhost.nodes.count - 1] == -1)
        let hidden = ArtistMapGroups.find(in: graph.filtered(minMatch: 0.4, showGhosts: false))
        r.check("groups follow the lines left on screen (the weak bridge is gone and nothing changes)", hidden.sizes == [4, 3])
    }

    // MARK: Layout

    @MainActor
    private static func layoutChecks(_ r: Report, _ container: ModelContainer) {
        var answers: [String: [SimilarArtist]] = [:]
        var scope: [ArtistMapEntry] = []
        for c in 0..<3 {
            let names = (1...5).map { "C\(c)-\($0)" }
            for (i, name) in names.enumerated() { scope.append(ArtistMapEntry(name: name, plays: 1000 - c * 100 - i * 10)) }
            answers.merge(clique(names)) { a, _ in a }
        }
        answers[key("C0-1")]?.append(sim("C1-1", 0.35))
        answers[key("C1-1")]?.append(sim("C2-1", 0.35))
        let libraryKeys = Set(scope.map { key($0.name) })
        let graph = ArtistMapGraph.build(scope: scope, libraryKeys: libraryKeys, neighbors: answers)
        let layout = ArtistMapLayout.force(graph: graph)
        let inside = layout.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 }
        r.check("every dot gets a position inside the square", layout.count == graph.nodes.count && inside)
        r.check("the same map is laid out the same way every time", layout == ArtistMapLayout.force(graph: graph))

        var closest = Double.infinity
        for i in layout.indices { for j in (i + 1)..<layout.count { closest = min(closest, points(layout[i], layout[j])) } }
        r.check("no two dots touch: each is clear of the next by the gap, across and down alike", closest >= clearance - 0.01, "closest \(closest) pt, need \(clearance)")



        // A crowded map: 30 artists all pointing at each other, with scores that differ.
        let crowdNames = (1...30).map { "Crowd \($0)" }
        var crowd: [String: [SimilarArtist]] = [:]
        for (i, name) in crowdNames.enumerated() {
            crowd[key(name)] = crowdNames.enumerated().filter { $0.offset != i }.map { sim($0.element, 0.4 + Double(($0.offset * 7 + i * 3) % 50) / 100) }
        }
        let crowdScope = crowdNames.enumerated().map { ArtistMapEntry(name: $0.element, plays: 1000 - $0.offset) }
        let crowdGraph = ArtistMapGraph.build(scope: crowdScope, libraryKeys: Set(crowdNames.map(key)), neighbors: crowd)
        let thinned = crowdGraph.filtered(minMatch: 0.4, showGhosts: false)
        let everything = crowdGraph.filtered(minMatch: 0.4, showGhosts: false, linksPerArtist: nil)
        var keepsOwnStrongest = true
        for node in crowdGraph.nodes.indices {
            let own = crowdGraph.edges.filter { $0.a == node || $0.b == node }.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : ($0.a, $0.b) < ($1.a, $1.b) }.prefix(ArtistMapGraph.linksPerArtist)
            for edge in own where !thinned.edges.contains(where: { thinned.nodes[$0.a].key == crowdGraph.nodes[edge.a].key && thinned.nodes[$0.b].key == crowdGraph.nodes[edge.b].key }) { keepsOwnStrongest = false }
        }
        r.check("a crowded map keeps far fewer lines than all of them, and every artist still has its \(ArtistMapGraph.linksPerArtist) strongest", thinned.edges.count < everything.edges.count / 2 && keepsOwnStrongest && everything.edges.count == 30 * 29 / 2, "\(thinned.edges.count) of \(everything.edges.count)")
        let weakest = thinned.edges.map(\.weight).min() ?? 0
        let panelSafe = crowdGraph.nodes.indices.allSatisfy { node in
            let strongestSix = crowdGraph.edges.filter { $0.a == node || $0.b == node }.sorted { $0.weight > $1.weight }.prefix(6)
            return strongestSix.allSatisfy { e in thinned.edges.contains { thinned.nodes[$0.a].key == crowdGraph.nodes[e.a].key && thinned.nodes[$0.b].key == crowdGraph.nodes[e.b].key } }
        }
        r.check("the six closest links the panel lists are never thinned away", panelSafe && weakest > 0)
        // Dots of different sizes on a wide canvas: still clear of each other by their own radii, and the picture uses the width.
        let sizes = graph.nodes.indices.map { 6.0 + Double($0 % 5) * 3 }
        let wide = CGSize(width: 1000, height: 400)
        let wideLayout = ArtistMapLayout.force(graph: graph, canvas: wide, radii: sizes)
        var wideClear = true
        for i in wideLayout.indices {
            for j in (i + 1)..<wideLayout.count {
                let d = hypot(Double(wideLayout[i].x - wideLayout[j].x) * 1000, Double(wideLayout[i].y - wideLayout[j].y) * 400)
                if d < sizes[i] + sizes[j] + ArtistMapLayout.defaultGap - 0.01 { wideClear = false }
            }
        }
        let xs = wideLayout.map { Double($0.x) }, ys = wideLayout.map { Double($0.y) }
        let spreadX = (xs.max() ?? 0) - (xs.min() ?? 0), spreadY = (ys.max() ?? 0) - (ys.min() ?? 0)
        r.check("on a wide canvas each dot is clear of the next by its own size, and the map spreads across the width", wideClear && spreadX * 1000 > spreadY * 400, "spread \(spreadX * 1000) x \(spreadY * 400)")

        // The size the Top artists mode really draws: 60 artists with very different dot sizes, in a 700 x 450 drawing area.
        let sample = ArtistMapModel.sample(container: container, artists: 60, showGhosts: true)
        let sampleRadii = sample.shown.nodes.map { Double(sample.radius(of: $0)) }
        let drawing = CGSize(width: 700, height: 450)
        let sampleLayout = ArtistMapLayout.force(graph: sample.shown, canvas: drawing, radii: sampleRadii)
        var worstOverlap = 0.0
        for i in sampleLayout.indices {
            for j in (i + 1)..<sampleLayout.count {
                let d = hypot(Double(sampleLayout[i].x - sampleLayout[j].x) * 700, Double(sampleLayout[i].y - sampleLayout[j].y) * 450)
                worstOverlap = max(worstOverlap, sampleRadii[i] + sampleRadii[j] - d)
            }
        }
        r.check("on the real drawing area, with real dot sizes, no two dots overlap at all", worstOverlap <= 0, "worst overlap \(worstOverlap) pt across \(sample.shown.nodes.count) dots")
        var linked: [Double] = [], others: [Double] = []
        let linkedPairs = Set(graph.edges.filter { $0.weight >= 0.5 }.map { "\($0.a),\($0.b)" })
        for i in layout.indices {
            for j in (i + 1)..<layout.count {
                let d = distance(layout[i], layout[j])
                if linkedPairs.contains("\(i),\(j)") { linked.append(d) } else { others.append(d) }
            }
        }
        let linkedMean = linked.reduce(0, +) / Double(max(linked.count, 1)), otherMean = others.reduce(0, +) / Double(max(others.count, 1))
        r.check("artists that point at each other sit much closer than those that don't", linkedMean < otherMean * 0.6, "linked \(linkedMean) vs others \(otherMean)")

        var withoutBridge = answers
        withoutBridge[key("C0-1")] = (answers[key("C0-1")] ?? []).filter { $0.name != "C1-1" }
        let nudged = ArtistMapGraph.build(scope: scope, libraryKeys: libraryKeys, neighbors: withoutBridge)
        var previous: [String: CGPoint] = [:]
        for (i, node) in graph.nodes.enumerated() { previous[node.key] = layout[i] }
        let relaid = ArtistMapLayout.force(graph: nudged, previous: previous)
        var shift = 0.0
        for (i, node) in nudged.nodes.enumerated() { shift += distance(relaid[i], previous[node.key] ?? .zero) }
        let averageShift = shift / Double(nudged.nodes.count)
        r.check("changing one line moves the picture only a little (it starts from where the dots were)", averageShift < 0.08, "average move \(averageShift)")

        let single = ArtistMapGraph(nodes: [ArtistMapGraph.Node(key: "a", name: "A", plays: 1, isGhost: false)], edges: [])
        r.check("an empty map has no positions and a single artist sits in the middle", ArtistMapLayout.force(graph: ArtistMapGraph()).isEmpty && ArtistMapLayout.force(graph: single) == [CGPoint(x: 0.5, y: 0.5)])

        // 200 artists, each pointing at a few others: the size the Top artists mode can reach.
        var bigAnswers: [String: [SimilarArtist]] = [:]
        let bigScope = (0..<200).map { ArtistMapEntry(name: "Big \($0)", plays: 5000 - $0 * 10) }
        for i in 0..<200 {
            bigAnswers[key("Big \(i)")] = [1, 2, 7, 31].map { sim("Big \((i + $0 * 3) % 200)", 0.9 - Double($0) * 0.02) }
        }
        let bigGraph = ArtistMapGraph.build(scope: bigScope, libraryKeys: Set(bigScope.map { key($0.name) }), neighbors: bigAnswers)
        let startedAt = Date()
        let bigLayout = ArtistMapLayout.force(graph: bigGraph)
        let seconds = Date().timeIntervalSince(startedAt)
        var bigClosest = Double.infinity
        for i in bigLayout.indices { for j in (i + 1)..<bigLayout.count { bigClosest = min(bigClosest, points(bigLayout[i], bigLayout[j])) } }
        print("INFO  200 artists, \(bigGraph.edges.count) lines laid out in \(String(format: "%.2f", seconds)) s")
        let bigInside = bigLayout.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 }
        r.check("200 artists are laid out in under 3 seconds, inside the square, none on top of another", seconds < 3 && bigInside && bigClosest >= clearance - 0.01, "\(seconds) s, closest \(bigClosest)")
    }


    // MARK: Seed mode

    @MainActor
    private static func seedChecks(_ r: Report) {
        let ringNames = (1...30).map { "Ring \($0)" }, outerNames = (1...6).map { "Outer \($0)" }
        var library: [String: ArtistMapEntry] = [key("Seed"): ArtistMapEntry(name: "Seed", plays: 500)]
        for (i, name) in (ringNames + outerNames).enumerated() { library[key(name)] = ArtistMapEntry(name: name, plays: 300 - i) }
        var answers: [String: [SimilarArtist]] = [:]
        answers[key("Seed")] = ringNames.enumerated().map { sim($0.element, 0.9 - Double($0.offset) * 0.02) } + [sim("Never Played", 0.7), sim("Unknown Y", 0.6), sim("Seed", 0.99)]
        answers[key("Ring 1")] = [sim("Outer 1", 0.8), sim("Outer 2", 0.7), sim("Outer 3", 0.6), sim("Outer 4", 0.5), sim("The Ring 2", 0.9), sim("Seed", 0.8)]
        answers[key("Ring 2")] = [sim("Outer 1", 0.85), sim("Outer 5", 0.35), sim("Outer 6", 0.2)]

        let none = ArtistMapSeedScope.build(seed: "Seed", library: library, answers: [:], steps: 1)
        r.check("with no answer for the seed there is only the seed, and the seed is what to look up", none.scope.map(\.name) == ["Seed"] && none.lookups == ["Seed"], "\(none)")
        let one = ArtistMapSeedScope.build(seed: "Seed", library: library, answers: answers, steps: 1)
        let expectedRing = (1...ArtistMapSeedScope.ringCap).map { "Ring \($0)" }
        r.check("one step: the seed and its \(ArtistMapSeedScope.ringCap) closest artists you play, strongest first", one.scope.map(\.name) == ["Seed"] + expectedRing, "\(one.scope.count)")
        let neither = !one.scope.contains { $0.name == "Never Played" || $0.name == "Unknown Y" }
        r.check("an artist you haven't played is never in the scope (it can only be a dashed dot), and the seed isn't listed twice", neither && one.scope.filter { $0.name == "Seed" }.count == 1)
        let wanted = (3...ArtistMapSeedScope.ringCap).map { "Ring \($0)" }
        r.check("the neighbors without an answer are what to look up next (not the two that have one)", one.lookups == wanted, "\(one.lookups.count)")
        let two = ArtistMapSeedScope.build(seed: "Seed", library: library, answers: answers, steps: 2)
        let outer = two.scope.dropFirst(1 + ArtistMapSeedScope.ringCap).map(\.name)
        r.check("two steps: each neighbor adds its own closest three, ranked by match, once however many point at them", outer == ["Outer 1", "Outer 2", "Outer 3", "Outer 5"], "\(outer)")
        r.check("…and never an artist already in the ring, one below the floor, or past a neighbor's top three", !outer.contains("Outer 4") && !outer.contains("Outer 6") && !outer.contains("Ring 2"))
        r.check("looking up is still only for the seed and its neighbors, never the outer ring", two.lookups == one.lookups)
        let staleSeed = ArtistMapSeedScope.build(seed: "Seed", library: library, answers: answers, steps: 1, stale: [key("Seed"), key("Ring 1")])
        r.check("an out-of-date answer for the seed or a neighbor is looked up again, while the scope is still drawn from it", staleSeed.lookups.first == "Seed" && staleSeed.lookups.contains("Ring 1") && !staleSeed.lookups.contains("Ring 2") && staleSeed.scope == one.scope, "\(staleSeed.lookups.prefix(3))")
        let stranger = ArtistMapSeedScope.build(seed: "Not In Library", library: library, answers: [:], steps: 1)
        r.check("a seed that isn't in your library still gets a map, with no plays", stranger.scope.first?.plays == 0 && stranger.scope.first?.name == "Not In Library")

        // The seed's own links are never thinned away.
        let leaves = (1...12).map { "Leaf \($0)" }
        var starAnswers: [String: [SimilarArtist]] = [key("Hub"): leaves.map { sim($0, 0.35) }]
        for name in leaves { starAnswers[key(name)] = leaves.filter { $0 != name }.map { sim($0, 0.9) } }
        let starScope = ([ArtistMapEntry(name: "Hub", plays: 900)] + leaves.map { ArtistMapEntry(name: $0, plays: 100) })
        let star = ArtistMapGraph.build(scope: starScope, libraryKeys: Set(starScope.map { key($0.name) }), neighbors: starAnswers)
        let hub = star.index(ofKey: key("Hub")) ?? -1
        let thinnedLinks = star.filtered(minMatch: 0.3, showGhosts: false).edges.filter { star.nodes[$0.a].key == key("Hub") || star.nodes[$0.b].key == key("Hub") }.count
        let pinnedGraph = star.filtered(minMatch: 0.3, showGhosts: false, alwaysKeep: key("Hub"))
        let pinnedLinks = pinnedGraph.edges.filter { pinnedGraph.nodes[$0.a].key == key("Hub") || pinnedGraph.nodes[$0.b].key == key("Hub") }.count
        r.check("without pinning, a crowded neighbor list loses some of the seed's links; pinned, all \(leaves.count) stay", hub >= 0 && thinnedLinks < leaves.count && pinnedLinks == leaves.count, "\(thinnedLinks) vs \(pinnedLinks)")

        // The radial layout.
        let graph = ArtistMapGraph.build(scope: two.scope, libraryKeys: Set(library.keys), neighbors: answers).filtered(minMatch: 0.2, showGhosts: false, alwaysKeep: key("Seed"))
        let canvas = CGSize(width: 700, height: 450)
        let sizes = graph.nodes.indices.map { 6.0 + Double($0 % 4) * 3 }
        let radial = ArtistMapLayout.radial(graph: graph, seedKey: key("Seed"), canvas: canvas, radii: sizes)
        let seedAt = radial[graph.index(ofKey: key("Seed")) ?? 0]
        r.check("the seed sits in the middle", abs(seedAt.x - 0.5) < 0.02 && abs(seedAt.y - 0.5) < 0.02, "\(seedAt)")
        func away(_ index: Int) -> Double { hypot(Double(radial[index].x - seedAt.x) * 700, Double(radial[index].y - seedAt.y) * 450) }
        let ringIndexes = graph.nodes.indices.filter { i in graph.edges.contains { ($0.a == i && graph.nodes[$0.b].key == key("Seed")) || ($0.b == i && graph.nodes[$0.a].key == key("Seed")) } }
        let weightTo: (Int) -> Double = { i in graph.edges.first { ($0.a == i && graph.nodes[$0.b].key == key("Seed")) || ($0.b == i && graph.nodes[$0.a].key == key("Seed")) }?.weight ?? 0 }
        let byMatch = ringIndexes.sorted { weightTo($0) > weightTo($1) }
        let nearHalf = byMatch.prefix(byMatch.count / 2).map(away), farHalf = byMatch.suffix(byMatch.count / 2).map(away)
        let nearMean = nearHalf.reduce(0, +) / Double(max(nearHalf.count, 1)), farMean = farHalf.reduce(0, +) / Double(max(farHalf.count, 1))
        r.check("the stronger the match, the closer to the seed", nearMean < farMean, "near \(nearMean) far \(farMean)")
        let outerIndexes = graph.nodes.indices.filter { !ringIndexes.contains($0) && graph.nodes[$0].key != key("Seed") }
        let ringMedian = ringIndexes.map(away).sorted()[ringIndexes.count / 2]
        r.check("artists reached only through a neighbor sit beyond the ring", !outerIndexes.isEmpty && outerIndexes.allSatisfy { away($0) > ringMedian }, "\(outerIndexes.count) outer, ring median \(ringMedian)")
        var worst = 0.0
        for i in radial.indices { for j in (i + 1)..<radial.count {
            let d = hypot(Double(radial[i].x - radial[j].x) * 700, Double(radial[i].y - radial[j].y) * 450)
            worst = max(worst, sizes[i] + sizes[j] - d)
        } }
        let inside = radial.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 }
        r.check("no dots overlap and all stay inside the canvas, and the same map lays out the same way", worst <= 0 && inside && radial == ArtistMapLayout.radial(graph: graph, seedKey: key("Seed"), canvas: canvas, radii: sizes), "worst overlap \(worst)")
        // Names are written under their dots: no dot may sit on another's name, and a close match must not crowd the seed.
        func labelClash(_ graph: ArtistMapGraph, _ points: [CGPoint], _ radii: [Double], canvas: CGSize, seed: String?) -> (clashes: Int, closest: Double) {
            let widths = ArtistMapLayout.labelWidths(for: graph, seedKey: seed)
            var clashes = 0
            for i in graph.nodes.indices where widths[i] > 0 {
                let cx = Double(points[i].x) * canvas.width, cy = Double(points[i].y) * canvas.height
                let minX = cx - widths[i] / 2, maxX = cx + widths[i] / 2
                let minY = cy + radii[i] + ArtistMapLayout.labelOffset, maxY = minY + ArtistMapLayout.labelHeight
                for j in graph.nodes.indices where j != i {
                    let px = Double(points[j].x) * canvas.width, py = Double(points[j].y) * canvas.height
                    let nx = min(max(px, minX), maxX), ny = min(max(py, minY), maxY)
                    if hypot(px - nx, py - ny) < radii[j] - 0.5 { clashes += 1 }
                }
            }
            return (clashes, 0)
        }
        r.check("no dot sits on another's name on a seed map", labelClash(graph, radial, sizes, canvas: canvas, seed: key("Seed")).clashes == 0, "\(labelClash(graph, radial, sizes, canvas: canvas, seed: key("Seed")).clashes)")
        // A seed with one very close neighbor and one further out (large dots, as on a real map): the neighbor still clears the seed's dot and name.
        let fewScope = ["Seed", "Close", "Further"].map { ArtistMapEntry(name: $0, plays: 100) }
        let fewAnswers: [String: [SimilarArtist]] = [key("Seed"): [sim("Close", 0.92), sim("Further", 0.45)], key("Close"): [sim("Seed", 0.9), sim("Further", 0.4)]]
        let fewGraph = ArtistMapGraph.build(scope: fewScope, libraryKeys: Set(fewScope.map { key($0.name) }), neighbors: fewAnswers).filtered(minMatch: 0.3, showGhosts: false, alwaysKeep: key("Seed"))
        let fewSizes = [Double](repeating: 24, count: fewGraph.nodes.count)
        for size in [CGSize(width: 700, height: 450), CGSize(width: 420, height: 450), CGSize(width: 1300, height: 900)] {
            let few = ArtistMapLayout.radial(graph: fewGraph, seedKey: key("Seed"), canvas: size, radii: fewSizes)
            let seedPoint = few[fewGraph.index(ofKey: key("Seed")) ?? 0], closePoint = few[fewGraph.index(ofKey: key("Close")) ?? 0]
            let apart = hypot(Double(closePoint.x - seedPoint.x) * size.width, Double(closePoint.y - seedPoint.y) * size.height)
            r.check("a close neighbor clears the seed's dot and name (\(Int(size.width))×\(Int(size.height)))", labelClash(fewGraph, few, fewSizes, canvas: size, seed: key("Seed")).clashes == 0 && apart >= 24 + 24 + ArtistMapLayout.labelHeight, "apart \(apart)")
        }
        let lost = ArtistMapLayout.radial(graph: graph, seedKey: key("Nobody"), canvas: canvas, radii: sizes)
        r.check("a seed that isn't on the map falls back to the ordinary layout instead of failing", lost.count == graph.nodes.count)
    }


    // MARK: Period, counts, artwork, unlinked artists

    @MainActor
    private static func refinementChecks(_ r: Report, _ container: ModelContainer) {
        // The same period list and default as Overview.
        let model = ArtistMapModel(container: container)
        let ids = model.rangeOptions.map(\.id)
        let overview = DateRangePresets.build(oldestScrobbleDate: nil).map(\.id)
        r.check("the period choices are Overview's, in the same order", ids == overview && ids.first == "alltime" && ids.contains("last30") && ids.contains("ytd"), "\(ids)")
        let from30 = model.selectedRange().from
        let near = from30.map { abs($0.timeIntervalSinceNow + 30 * 86_400) < 120 } ?? false
        r.check("the default period is Last 30 days, as on Overview", ArtistMapModel.Options().periodId == "last30" && near)
        model.options.periodId = "year-1990"
        let fellBack = model.selectedRange().from.map { abs($0.timeIntervalSinceNow + 30 * 86_400) < 120 } ?? false
        r.check("a saved period that no longer exists falls back to Last 30 days", fellBack)
        model.options.periodId = "alltime"
        r.check("All time starts at the beginning", (model.selectedRange().from ?? .now) < Date(timeIntervalSince1970: 86_400))
        r.check("the artist counts offered are 10, 25, 50, 100 and 200", ArtistMapModel.countChoices == [10, 25, 50, 100, 200])
        let old = Data(#"{"mode":"top","count":25,"period":"allTime","minMatchPercent":50,"showGhosts":true}"#.utf8)
        let decoded = try? JSONDecoder().decode(ArtistMapModel.Options.self, from: old)
        r.check("settings saved before the period change still open (period back to the default, the rest kept, artwork on)", decoded?.periodId == "last30" && decoded?.count == 25 && decoded?.minMatchPercent == 50 && decoded?.showGhosts == true && decoded?.showArtwork == true)
        r.check("the panel is shown by default, and settings saved before it existed keep it shown", ArtistMapModel.Options().showPanel && decoded?.showPanel == true)
        var chosen = ArtistMapModel.Options()
        chosen.showPanel = false
        chosen.periodId = "year-2020"; chosen.showArtwork = false; chosen.mode = .seed; chosen.seedArtist = "Artist A"; chosen.reach = 2
        let round = (try? JSONEncoder().encode(chosen)).flatMap { try? JSONDecoder().decode(ArtistMapModel.Options.self, from: $0) }
        r.check("a chosen period, artwork setting and seed survive saving", round == chosen)

        // A map from a seed shows no artist that has no link on screen.
        let names = ["Near", "Medium", "Weak", "Weaker"]
        var answers: [String: [SimilarArtist]] = [key("Seed"): [sim("Near", 0.8), sim("Medium", 0.5), sim("Weak", 0.35), sim("Weaker", 0.2)]]
        answers[key("Near")] = [sim("Seed", 0.7)]
        let scope = ([ArtistMapEntry(name: "Seed", plays: 100)] + names.map { ArtistMapEntry(name: $0, plays: 50) })
        let graph = ArtistMapGraph.build(scope: scope, libraryKeys: Set(scope.map { key($0.name) }), neighbors: answers)
        let kept = graph.filtered(minMatch: 0.4, showGhosts: false, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        r.check("from a seed, artists linked only below the minimum match are left off, not shown alone", Set(kept) == ["Seed", "Near", "Medium"], "\(kept)")
        let topMode = graph.filtered(minMatch: 0.4, showGhosts: false).nodes.map(\.name)
        r.check("in the Top artists map every artist stays, linked or not", Set(topMode) == Set(["Seed"] + names), "\(topMode)")
        let lonely = graph.filtered(minMatch: 0.95, showGhosts: false, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        r.check("the seed stays even when nothing is linked to it", lonely == ["Seed"], "\(lonely)")
        // Two artists linked only to each other, with their links back to the seed's group below the minimum, are not on a seed map.
        var pairAnswers: [String: [SimilarArtist]] = [key("Seed"): [sim("Near", 0.8), sim("Far One", 0.35)], key("Near"): [sim("Seed", 0.7), sim("Far Two", 0.3)]]
        pairAnswers[key("Far One")] = [sim("Far Two", 0.9)]
        let pairScope = ["Seed", "Near", "Far One", "Far Two"].map { ArtistMapEntry(name: $0, plays: 50) }
        let pairGraph = ArtistMapGraph.build(scope: pairScope, libraryKeys: Set(pairScope.map { key($0.name) }), neighbors: pairAnswers)
        let pairShown = pairGraph.filtered(minMatch: 0.5, showGhosts: false, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        r.check("from a seed, two artists linked only to each other are left off while their links to the seed's group are hidden", Set(pairShown) == ["Seed", "Near"], "\(pairShown)")
        let pairBack = pairGraph.filtered(minMatch: 0.3, showGhosts: false, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        r.check("…and they come back once the minimum match lets a link to the seed through", Set(pairBack) == ["Seed", "Near", "Far One", "Far Two"], "\(pairBack)")
        let pairTop = pairGraph.filtered(minMatch: 0.5, showGhosts: false).nodes.map(\.name)
        r.check("…while the Top artists map keeps every artist", Set(pairTop) == ["Seed", "Near", "Far One", "Far Two"], "\(pairTop)")
        var bridged = pairAnswers
        bridged[key("Far One")] = [sim("Ghost Only", 0.9)]
        bridged[key("Far Two")] = [sim("Ghost Only", 0.9)]
        let bridgedGraph = ArtistMapGraph.build(scope: pairScope, libraryKeys: Set(pairScope.map { key($0.name) }), neighbors: bridged)
        let bridgedShown = bridgedGraph.filtered(minMatch: 0.5, showGhosts: true, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        r.check("a never-played dot joining two cut-off artists neither keeps them nor stays itself", Set(bridgedShown) == ["Seed", "Near"], "\(bridgedShown)")
        var ghostAnswers = answers
        ghostAnswers[key("Weak")] = [sim("Ghost Only", 0.9)]
        let withGhost = ArtistMapGraph.build(scope: scope, libraryKeys: Set(scope.map { key($0.name) }), neighbors: ghostAnswers)
        let hiddenGhost = withGhost.filtered(minMatch: 0.3, showGhosts: false, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        let shownGhost = withGhost.filtered(minMatch: 0.3, showGhosts: true, alwaysKeep: key("Seed"), dropUnlinked: true).nodes.map(\.name)
        r.check("an artist linked only to a never-played dot is left off while those are hidden, and kept once they are shown", hiddenGhost.contains("Weak") && shownGhost.contains("Ghost Only"), "\(hiddenGhost) \(shownGhost)")

        // What the panel says about a group, and which links sit in another group.
        let describe = ArtistMapModel.groupDescription
        r.check("the group label names who is in the group, not the artist", describe("Wilco", "R.E.M.", 12) == "In a group with R.E.M. and 10 others" && describe("Wilco", "R.E.M.", 4) == "In a group with R.E.M. and 2 others", "\(describe("Wilco", "R.E.M.", 12))")
        r.check("…with the singular for one other, and nobody else when there are three", describe("Wilco", "R.E.M.", 3) == "In a group with R.E.M. and 1 other" && describe("Wilco", "R.E.M.", 2) == "In a group with R.E.M.")
        r.check("the group's busiest member is told it leads, and an artist with no group says so", describe("R.E.M.", "R.E.M.", 12) == "The busiest of a group of 12" && describe("Alone", nil, 0) == "Not in a group")
        let shownMap = ArtistMapModel.sample(container: container, artists: 60, showGhosts: true)
        var linkGroupsMatch = true, anyOtherGroup = false, membersOK = true
        for node in shownMap.shown.nodes where !node.isGhost {
            shownMap.selectedKey = node.key
            guard let selection = shownMap.selection else { linkGroupsMatch = false; continue }
            for link in selection.links {
                let index = shownMap.shown.nodes.firstIndex { $0.key == link.key } ?? -1
                let expected = (index >= 0 && !shownMap.shown.nodes[index].isGhost) ? shownMap.groups.groupOfNode[index] : -1
                if link.group != expected { linkGroupsMatch = false }
                if !link.isGhost, link.group != selection.group { anyOtherGroup = true }
            }
            if selection.group >= 0 {
                let leaderIsFirst = selection.groupMembers.first.map { $0 != node.name } ?? true
                if selection.groupMembers.count > min(6, selection.groupSize - 1) || !leaderIsFirst { membersOK = false }
            } else if !selection.groupMembers.isEmpty { membersOK = false }
        }
        r.check("every link in the panel carries its own artist's group", linkGroupsMatch)
        r.check("the sample map does have links into other groups, so the panel's colored dot has something to mark", anyOtherGroup)
        r.check("a group's member list leaves out the artist itself and never runs past six", membersOK)

        // The wash behind the map takes its colors from the busiest artists' pictures.
        let source = shownMap.washSource
        let expectedKeys = shownMap.shown.nodes.filter { !$0.isGhost && shownMap.artwork[$0.key] != nil }.prefix(8).map(\.key)
        r.check("the wash is drawn from the busiest played artists that have a picture, at most eight", source.images.count == expectedKeys.count && source.identity == expectedKeys.joined(separator: "|") && source.images.count <= 8 && !source.images.isEmpty, "\(source.images.count)")
        r.check("the wash is on by default, and settings saved before it existed keep it on", ArtistMapModel.Options().colorWash && decoded?.colorWash == true)
        r.check("a sample map is already fully open", shownMap.expansion == 1)

        // The tooltip over a dot.
        var tipsOK = true, tipsWithLinks = 0, ghostTipsOK = true, ghostSeen = false, linkOrderOK = true
        for (index, node) in shownMap.shown.nodes.enumerated() {
            let tip = shownMap.tooltip(atIndex: index)
            let lines = tip.split(separator: "\n").map(String.init)
            if lines.first != node.name { tipsOK = false }
            if node.isGhost {
                ghostSeen = true
                if !tip.contains("haven't played") || tip.contains(" plays in this period") { ghostTipsOK = false }
            } else if !tip.contains("\(node.plays.formatted()) plays in this period") { tipsOK = false }
            shownMap.selectedKey = node.key
            if let top = shownMap.selection?.links.first {
                tipsWithLinks += 1
                if !tip.contains("Closest: \(top.name) \(Int((top.weight * 100).rounded()))%") { linkOrderOK = false }
            } else if tip.contains("Closest:") { tipsOK = false }
        }
        r.check("every dot's tooltip starts with the artist's whole name and says its plays", tipsOK)
        r.check("a never-played dot says so and gives no plays", ghostSeen && ghostTipsOK)
        r.check("a tooltip names the closest link first, as the panel's list does", tipsWithLinks > 0 && linkOrderOK, "\(tipsWithLinks)")

        // The shared card.
        shownMap.selectedKey = nil
        let plainCard = ArtistMapShare.card(model: shownMap)
        r.check("a map with artists offers a card: titled, native, not a list", plainCard?.title == "Artist Map" && plainCard?.kindID == "artistmap" && plainCard?.native != nil && plainCard?.rows.isEmpty == true)
        r.check("with nobody selected the card has no highlight switch; the picture switch follows the artwork", plainCard?.native?.controls.contains { $0.id == "highlight" } == false && (plainCard?.native?.controls.contains { $0.id == "artwork" } == !shownMap.artwork.isEmpty))
        r.check("the card's text lists the biggest groups, each with its size and leader", (plainCard?.native?.textLines.count ?? 0) > 0 && plainCard?.native?.textLines.allSatisfy { $0.hasPrefix("Group of ") } == true)
        if let picked = shownMap.shown.nodes.first(where: { !$0.isGhost }) {
            shownMap.selectedKey = picked.key
            let pickedCard = ArtistMapShare.card(model: shownMap)
            let firstLink = shownMap.selection?.links.first
            r.check("with an artist selected the card offers to pick it out and lists its closest links first", pickedCard?.native?.controls.contains { $0.id == "highlight" } == true
                    && pickedCard?.native?.textLines.first?.hasPrefix(picked.name + ":") == true
                    && firstLink.map { link in pickedCard?.native?.textLines.contains { $0.hasPrefix("\(link.name): ") } == true } ?? true)
            shownMap.selectedKey = nil
        }
        let emptyModel = ArtistMapModel(container: container)
        r.check("an empty map offers no card", ArtistMapShare.card(model: emptyModel) == nil)
        let fitted = ArtistMapShare.fit(aspect: CGSize(width: 200, height: 100), in: CGSize(width: 1000, height: 1000))
        r.check("the map is fitted to the card in its own proportions, centered", abs(fitted.width - 1000) < 0.001 && abs(fitted.height - 500) < 0.001 && abs(fitted.minY - 250) < 0.001)
        let tight = ArtistMapShare.tightened(
            plain: ArtistMapPicture(nodes: [], edges: [], positions: [CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.5, y: 0.6)], colors: [], radii: [], neighbors: [], topLinked: [], artwork: [:], padding: 36),
            picked: nil, maxPlays: 1, canvas: CGSize(width: 900, height: 600)
        )
        r.check("the shared map is stretched so its dots touch the edges of the drawing area", tight.plain.positions == [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)] && abs(tight.aspect.width - (0.2 * 900 + ArtistMapShare.margin * 2)) < 0.001 && abs(tight.aspect.height - (0.2 * 600 + ArtistMapShare.margin * 2)) < 0.001)
        var cardOptions = ShareOptions()
        cardOptions.size = .wide
        let drawn = plainCard.flatMap { ShareRenderer.png(card: $0, options: cardOptions, identity: .anonymous, images: [:], scale: 1) }
        cardOptions.flags = ["artwork": false]
        let drawnNoArt = plainCard.flatMap { ShareRenderer.png(card: $0, options: cardOptions, identity: .anonymous, images: [:], scale: 1) }
        r.check("the card draws, and switching the pictures off changes the image", drawn != nil && drawnNoArt != nil && drawn != drawnNoArt)
        // The color wash on the card.
        let washControl = plainCard?.native?.controls.first { $0.id == "wash" }
        r.check("the wash switch is offered exactly when there are pictures to take colors from", (washControl != nil) == !shownMap.washSource.images.isEmpty)
        if let washControl, case .toggle(let startsOn) = washControl.kind {
            r.check("the wash switch starts as the map's own wash setting", startsOn == shownMap.options.colorWash)
            var washOn = ShareOptions(), washOff = ShareOptions()
            washOn.size = .wide; washOff.size = .wide
            washOn.flags = ["wash": true]; washOff.flags = ["wash": false]
            let withWash = plainCard.flatMap { ShareRenderer.png(card: $0, options: washOn, identity: .anonymous, images: [:], scale: 1) }
            let withoutWash = plainCard.flatMap { ShareRenderer.png(card: $0, options: washOff, identity: .anonymous, images: [:], scale: 1) }
            r.check("switching the wash on or off changes the card", withWash != nil && withoutWash != nil && withWash != withoutWash)
        }

        // Dragging a dot: the physics.
        do {
            let model = shownMap
            model.selectedKey = nil
            let n = model.shown.nodes.count
            let canvas = model.canvasSize
            let top = model.maxPlays, dotScale = model.dotScale
            let radii = model.shown.nodes.map { Double(ArtistMapModel.radius(of: $0, maxPlays: top, scale: dotScale)) }
            let base = model.basePositions
            func fresh() -> ArtistMapSimulation { ArtistMapSimulation(graph: model.shown, base: base, current: base, radii: radii, canvas: canvas) }
            r.check("the map remembers where its layout put each dot", base.count == n && base == model.positions)

            // Untouched, a map is already at rest.
            var calm = fresh()
            var calmDrift = 0.0
            for _ in 0..<200 { calm.step() }
            for i in 0..<n { calmDrift = max(calmDrift, hypot(calm.x[i] - Double(base[i].x) * Double(canvas.width), calm.y[i] - Double(base[i].y) * Double(canvas.height))) }
            r.check("with nothing pinned the map stays exactly where it is, and is at rest", calmDrift < 0.01 && calm.isAtRest, "\(calmDrift)")

            // Pull the best-connected dot of the biggest group.
            var degree = [Int](repeating: 0, count: n)
            for edge in model.shown.edges { degree[edge.a] += 1; degree[edge.b] += 1 }
            let candidates = model.shown.nodes.indices.filter { !model.shown.nodes[$0].isGhost }
            let pulled = candidates.max { degree[$0] != degree[$1] ? degree[$0] < degree[$1] : $0 > $1 }!
            let first = Set(model.shown.edges.compactMap { $0.a == pulled ? $0.b : ($0.b == pulled ? $0.a : nil) })
            var hops = [Int: Int](); hops[pulled] = 0
            var frontier = [pulled]
            while !frontier.isEmpty {
                var next: [Int] = []
                for node in frontier { for edge in model.shown.edges { let other = edge.a == node ? edge.b : (edge.b == node ? edge.a : -1); if other >= 0, hops[other] == nil { hops[other] = hops[node]! + 1; next.append(other) } } }
                frontier = next
            }
            let pull = CGPoint(x: 150 / Double(canvas.width), y: -60 / Double(canvas.height))
            let target = CGPoint(x: min(max(base[pulled].x + pull.x, 0), 1), y: min(max(base[pulled].y + pull.y, 0), 1))
            let vector = CGPoint(x: (target.x - base[pulled].x) * Double(canvas.width), y: (target.y - base[pulled].y) * Double(canvas.height))
            let length = hypot(vector.x, vector.y)
            var sim = fresh()
            sim.pin(pulled, to: target)
            var steps = 0
            while !sim.isAtRest, steps < 2000 { sim.step(); steps += 1 }
            func followed(_ i: Int) -> Double {
                let dx = sim.x[i] - Double(base[i].x) * Double(canvas.width), dy = sim.y[i] - Double(base[i].y) * Double(canvas.height)
                return (dx * vector.x + dy * vector.y) / (length * length)
            }
            let firstFollow = first.isEmpty ? 0 : first.map(followed).reduce(0, +) / Double(first.count)
            let second = hops.filter { $0.value == 2 }.map(\.key)
            let secondFollow = second.isEmpty ? 0 : second.map(followed).reduce(0, +) / Double(second.count)
            let far = hops.filter { $0.value >= 3 }.map(\.key) + (0..<n).filter { hops[$0] == nil }
            let farFollow = far.isEmpty ? 0 : far.map { abs(followed($0)) }.reduce(0, +) / Double(far.count)
            print("PHYSICS pulled=\(pulled) degree=\(degree[pulled]) length=\(Int(length)) restedAfter=\(steps) first=\(String(format: "%.2f", firstFollow)) second=\(String(format: "%.2f", secondFollow)) far=\(String(format: "%.2f", farFollow)) (\(first.count)/\(second.count)/\(far.count))")
            r.check("the dragged dot sits exactly where it was put", abs(sim.x[pulled] - Double(target.x) * Double(canvas.width)) < 0.001 && abs(sim.y[pulled] - Double(target.y) * Double(canvas.height)) < 0.001)
            r.check("the map comes to rest after a drag", sim.isAtRest && steps < 2000, "\(steps)")
            r.check("the dots joined to the dragged one follow it part of the way", firstFollow > 0.15 && firstFollow < 0.98, String(format: "%.2f", firstFollow))
            r.check("the dots one step further follow less than the first ones", second.isEmpty || secondFollow < firstFollow, String(format: "%.2f < %.2f", secondFollow, firstFollow))
            r.check("dots far from the one pulled hardly move compared with the ones joined to it", far.isEmpty || farFollow < firstFollow, String(format: "%.2f < %.2f", farFollow, firstFollow))
            let finite = (0..<n).allSatisfy { sim.x[$0].isFinite && sim.y[$0].isFinite && sim.x[$0] >= 0 && sim.y[$0] >= 0 && sim.x[$0] <= Double(canvas.width) && sim.y[$0] <= Double(canvas.height) }
            r.check("every dot stays on the map, with no runaway numbers", finite)
            var overlaps = 0
            for i in 0..<n { for j in (i + 1)..<n {
                let d = hypot(sim.x[i] - sim.x[j], sim.y[i] - sim.y[j])
                let baseD = hypot((Double(base[i].x) - Double(base[j].x)) * Double(canvas.width), (Double(base[i].y) - Double(base[j].y)) * Double(canvas.height))
                if d < (radii[i] + radii[j]) * 0.8, baseD >= (radii[i] + radii[j]) * 0.8 { overlaps += 1 }
            } }
            r.check("dragging a dot through others does not leave dots on top of each other", overlaps == 0, "\(overlaps)")
            // Pull it across the map through a cluster: nothing may end up under the dragged dot.
            var through = fresh()
            for stepIndex in 1...40 {
                let t = Double(stepIndex) / 40
                through.pin(pulled, to: CGPoint(x: 0.1 + 0.8 * t, y: 0.5))
                for _ in 0..<3 { through.step() }
            }
            var settleSteps = 0
            while !through.isAtRest, settleSteps < 2000 { through.step(); settleSteps += 1 }
            var throughOverlaps = 0
            for i in 0..<n { for j in (i + 1)..<n where hypot(through.x[i] - through.x[j], through.y[i] - through.y[j]) < (radii[i] + radii[j]) * 0.6 { throughOverlaps += 1 } }
            r.check("a dot pulled across the whole map comes to rest with the map settled and no dots piled up", through.isAtRest && throughOverlaps == 0, "\(settleSteps) rest, \(throughOverlaps) overlaps")
            // Putting it back restores the layout.
            sim.unpinAll()
            var back = 0
            while !sim.isAtRest, back < 3000 { sim.step(); back += 1 }
            var worst = 0.0
            for i in 0..<n { worst = max(worst, hypot(sim.x[i] - Double(base[i].x) * Double(canvas.width), sim.y[i] - Double(base[i].y) * Double(canvas.height))) }
            r.check("putting the dragged dot back restores the layout", worst < 1.5, String(format: "%.2f pt after %d", worst, back))

            // The model's side: grab, drag, let go, put back.
            let m = ArtistMapModel.sample(container: container, artists: 60, showGhosts: true)
            let before = m.positions
            m.grabDot(index: pulled)
            m.drag(to: target)
            m.releaseDot()
            m.settleForTesting()
            let droppedAt = m.pinned[m.shown.nodes[pulled].key]
            r.check("a dragged dot is remembered as pinned exactly where it was dropped, even if let go before the next tick", droppedAt != nil && abs(droppedAt!.x - target.x) < 0.001 && abs(droppedAt!.y - target.y) < 0.001 && abs(m.positions[pulled].x - target.x) < 0.001 && abs(m.positions[pulled].y - target.y) < 0.001)
            r.check("the dots it tugged moved, and the layout underneath is untouched", m.positions != before && m.basePositions == before)
            r.check("the Reset button's state follows the pins", !m.pinned.isEmpty)
            m.resetDraggedDots()
            m.settleForTesting()
            let restored = zip(m.positions, before).allSatisfy { hypot(Double($0.x - $1.x) * Double(canvas.width), Double($0.y - $1.y) * Double(canvas.height)) < 1.5 }
            r.check("resetting the dragged dots puts the map back as the layout made it", m.pinned.isEmpty && restored)
            r.check("a click-sized hold does not unsettle the map", { () -> Bool in
                let k = ArtistMapModel.sample(container: container, artists: 60, showGhosts: true)
                let start = k.positions
                k.grabDot(index: 0); k.releaseDot(); k.settleForTesting()
                return zip(k.positions, start).allSatisfy { hypot(Double($0.x - $1.x) * Double(canvas.width), Double($0.y - $1.y) * Double(canvas.height)) < 0.05 }
            }())
            // Cost of a tick on a big map.
            let big = ArtistMapModel.sample(container: container, artists: 200, showGhosts: true)
            var bigSim = ArtistMapSimulation(
                graph: big.shown, base: big.basePositions, current: big.basePositions,
                radii: big.shown.nodes.map { Double(ArtistMapModel.radius(of: $0, maxPlays: big.maxPlays, scale: big.dotScale)) }, canvas: big.canvasSize
            )
            bigSim.pin(0, to: CGPoint(x: 0.9, y: 0.9))
            let began = Date()
            for _ in 0..<100 { bigSim.step() }
            let perTick = Date().timeIntervalSince(began) / 100 * 1000
            print("PHYSICS 200 artists: \(big.shown.nodes.count) dots, \(big.shown.edges.count) links, \(String(format: "%.2f", perTick)) ms per tick")
            r.check("a tick on a 200-artist map takes well under a frame", perTick < 8, String(format: "%.2f ms", perTick))
            // Filling a full-screen window.
            do {
                let size = CGSize(width: 1400, height: 900)
                let loose = ArtistMapPicture.fillFactor(positions: [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.7)], radii: [10, 10], labelHalfWidths: [40, 40], size: size, padding: 36)
                r.check("a map with room to spare is enlarged, but never past the limit", loose > 1.05 && loose <= 1.4, String(format: "%.2f", loose))
                let full = ArtistMapPicture.fillFactor(positions: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)], radii: [10, 10], labelHalfWidths: [40, 40], size: size, padding: 36)
                r.check("a map that already reaches the edges is left as it is", full == 1, String(format: "%.2f", full))
                var randomOK = true
                var generator = SystemRandomNumberGenerator()
                for _ in 0..<200 {
                    let count = Int.random(in: 2...40, using: &generator)
                    let spread = Double.random(in: 0.2...1, using: &generator)
                    let spots = (0..<count).map { _ in CGPoint(x: 0.5 + (Double.random(in: 0...1, using: &generator) - 0.5) * spread, y: 0.5 + (Double.random(in: 0...1, using: &generator) - 0.5) * spread) }
                    let radii = (0..<count).map { _ in CGFloat.random(in: 6...20, using: &generator) }
                    let halves = (0..<count).map { _ in CGFloat.random(in: 0...70, using: &generator) }
                    let sized = CGSize(width: Double.random(in: 500...2200, using: &generator), height: Double.random(in: 400...1400, using: &generator))
                    let factor = ArtistMapPicture.fillFactor(positions: spots, radii: radii, labelHalfWidths: halves, size: sized, padding: 36)
                    for (index, spot) in spots.enumerated() {
                        let p = ArtistMapPicture.point(spot, size: sized, padding: 36, scale: factor, offset: .zero, expansion: 1)
                        let grown = radii[index] * factor.squareRoot()
                        let inside = p.x - max(grown, halves[index]) >= -0.5 && p.x + max(grown, halves[index]) <= sized.width + 0.5 && p.y - grown >= -0.5 && p.y + grown + CGFloat(ArtistMapLayout.labelOffset + ArtistMapLayout.labelHeight) <= sized.height + 0.5
                        // A map that does not fit even at 1 cannot be made to; those are left alone.
                        let fitsAtOne: Bool = {
                            let q = ArtistMapPicture.point(spot, size: sized, padding: 36, scale: 1, offset: .zero, expansion: 1)
                            return q.x - max(radii[index], halves[index]) >= 0 && q.x + max(radii[index], halves[index]) <= sized.width && q.y - radii[index] >= 0 && q.y + radii[index] + 16 <= sized.height
                        }()
                        if !inside, factor > 1.0001, fitsAtOne { randomOK = false }
                    }
                }
                r.check("an enlarged map never lets a dot or its name past the edge of the window", randomOK)
            }
            // Pointer positions map back to the dot's own place, at any zoom and pan.
            var roundTrip = true
            for (scale, offset) in [(1.0, CGSize.zero), (2.3, CGSize(width: 40, height: -25)), (0.7, CGSize(width: -10, height: 12))] {
                let size = CGSize(width: 900, height: 600)
                for unit in [CGPoint(x: 0.2, y: 0.7), CGPoint(x: 0.9, y: 0.1)] {
                    let screen = ArtistMapPicture.point(unit, size: size, padding: 36, scale: scale, offset: offset, expansion: 1)
                    let back = ArtistMapPicture.unit(forScreen: screen, size: size, padding: 36, scale: scale, offset: offset, expansion: 1)
                    if abs(back.x - unit.x) > 1e-9 || abs(back.y - unit.y) > 1e-9 { roundTrip = false }
                }
            }
            r.check("a point on screen maps back to the same place on the map at any zoom and pan", roundTrip)
        }

        // Artwork thumbnails.
        let wide = NSImage(size: NSSize(width: 200, height: 100))
        wide.lockFocus()
        NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 100, height: 100).fill()
        NSColor.blue.setFill(); NSRect(x: 100, y: 0, width: 100, height: 100).fill()
        wide.unlockFocus()
        let thumb = ArtistMapArtwork.thumbnail(wide, side: 96)
        r.check("a picture is cut to a square of the asked size", thumb.size == NSSize(width: 96, height: 96), "\(thumb.size)")
        let empty = ArtistMapArtwork.thumbnail(NSImage(size: .zero))
        r.check("a picture with no size is handed back rather than failing", empty.size == .zero)
    }

    // MARK: Lookups

    @MainActor
    private static func lookupChecks(_ r: Report) async {
        let neverOffline: @Sendable () -> Bool = { false }
        let savedList = [sim("Artist B", 0.8)]
        let four = ["Artist A", "Artist B", "Artist C", "Artist D"]

        let provider = StubProvider(saved: ["Artist A": savedList, "Artist B": savedList], answers: ["Artist C": [sim("Artist A", 0.5)], "Artist D": []])
        let savedOnly = await ArtistMapLoader.load(artists: four, provider: provider, fetchMissing: false, isOffline: neverOffline, onUpdate: { _ in })
        let expected = ArtistMapLoader.Summary(fromSaved: 2, fetched: 0, missing: 2, failed: 0, stopped: nil)
        r.check("saved answers load with no lookups, and the artists still without one are counted", savedOnly.summary == expected && provider.calls.with { $0.isEmpty } && savedOnly.neighbors.count == 2, "\(savedOnly.summary)")
        let full = await ArtistMapLoader.load(artists: four + ["artist c"], provider: provider, fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in })
        let fetchedCalls = provider.calls.with { $0 }
        r.check("the missing ones are fetched, once each, even if named twice", full.summary.fetched == 2 && full.summary.missing == 0 && fetchedCalls.sorted() == ["Artist C", "Artist D"], "\(full.summary) \(fetchedCalls)")
        r.check("a genuinely empty answer is kept as an answer, not as a gap", full.neighbors[key("Artist D")]?.isEmpty == true && full.neighbors.count == 4)

        let progressProvider = StubProvider(saved: ["Artist A": savedList], answers: ["Artist B": savedList])
        let seen = Box<[Int]>([])
        let progressed = await ArtistMapLoader.load(artists: ["Artist A", "Artist B"], provider: progressProvider, fetchMissing: true, isOffline: neverOffline, onUpdate: { update in seen.with { $0.append(update.done) } })
        r.check("progress counts up from the saved answers through the fetched ones", seen.with { $0 } == [1, 2] && progressed.summary.fetched == 1, "\(seen.with { $0 })")

        let offlineProvider = StubProvider(saved: ["Artist A": savedList], answers: ["Artist B": savedList, "Artist C": savedList])
        let offline = await ArtistMapLoader.load(artists: ["Artist A", "Artist B", "Artist C"], provider: offlineProvider, fetchMissing: true, isOffline: { true }, onUpdate: { _ in })
        let noCalls = offlineProvider.calls.with { $0.isEmpty }
        r.check("in Offline mode nothing is fetched and the rest are reported as missing", noCalls && offline.summary.stopped == .offline && offline.summary.missing == 2 && offline.summary.fromSaved == 1, "\(offline.summary)")
        let nothingSaved = offlineProvider.saved.with { $0["Artist B"] == nil && $0["Artist C"] == nil }
        r.check("…and nothing is saved for them, so a later online run asks", nothingSaved)

        let failingProvider = StubProvider(answers: ["Artist D": savedList], failing: ["Artist C"])
        let failed = await ArtistMapLoader.load(artists: ["Artist C", "Artist D"], provider: failingProvider, fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in })
        let gapOnly = failed.neighbors[key("Artist C")] == nil && failed.neighbors[key("Artist D")] != nil
        r.check("a failed lookup is a gap, never an empty answer, and the others carry on", gapOnly && failed.summary.failed == 1 && failed.summary.fetched == 1 && failed.summary.missing == 1, "\(failed.summary)")
        r.check("…and it isn't saved", failingProvider.saved.with { $0["Artist C"] == nil })

        let down = (1...9).map { "Down \($0)" }
        let downProvider = StubProvider(failing: Set(down))
        let stopped = await ArtistMapLoader.load(artists: down, provider: downProvider, fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in })
        let attempts = downProvider.calls.with { $0.count }
        let inFlightAtStop = ArtistMapLoader.failureLimit + ArtistMapLoader.concurrency - 1
        r.check("after \(ArtistMapLoader.failureLimit) failures in a row no new lookups start (only those already under way finish)", stopped.summary.stopped == .tooManyFailures && attempts >= ArtistMapLoader.failureLimit && attempts <= inFlightAtStop && stopped.summary.missing == 9, "\(stopped.summary) \(attempts)")


        let peak = Box<(now: Int, max: Int)>((0, 0))
        final class OverlapProvider: ArtistMapNeighborProviding, @unchecked Sendable {
            let peak: Box<(now: Int, max: Int)>
            init(_ peak: Box<(now: Int, max: Int)>) { self.peak = peak }
            func savedNeighbors(of artist: String) async -> [SimilarArtist]? { nil }
            func fetchNeighbors(of artist: String) async throws -> [SimilarArtist] {
                peak.with { $0.now += 1; $0.max = max($0.max, $0.now) }
                try await Task.sleep(nanoseconds: 20_000_000)
                peak.with { $0.now -= 1 }
                return []
            }
        }
        let many = (1...16).map { "Overlap \($0)" }
        let overlapped = await ArtistMapLoader.load(artists: many, provider: OverlapProvider(peak), fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in })
        let highest = peak.with { $0.max }
        r.check("lookups overlap, a few at a time and never more than \(ArtistMapLoader.concurrency)", highest > 1 && highest <= ArtistMapLoader.concurrency && overlapped.summary.fetched == 16, "peak \(highest)")


        // Out-of-date answers still draw the map and are asked for again.
        let oldList = [sim("Old Neighbor", 0.7)], newList = [sim("New Neighbor", 0.8)]
        let staleProvider = StubProvider(stale: ["Artist A": oldList], answers: ["Artist A": newList])
        let staleRead = await ArtistMapLoader.load(artists: ["Artist A"], provider: staleProvider, fetchMissing: false, isOffline: neverOffline, onUpdate: { _ in })
        let noCallsYet = staleProvider.calls.with { $0.isEmpty }
        r.check("an out-of-date answer is used for the map and counted as waiting for a refresh, with no lookup made", staleRead.neighbors[key("Artist A")]?.first?.name == "Old Neighbor" && staleRead.summary.staleKeys == [key("Artist A")] && staleRead.summary.missing == 1 && noCallsYet, "\(staleRead.summary)")
        let refreshed = await ArtistMapLoader.load(artists: ["Artist A"], provider: staleProvider, fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in })
        r.check("refreshing replaces it with the new answer and it is no longer stale", refreshed.neighbors[key("Artist A")]?.first?.name == "New Neighbor" && refreshed.summary.staleKeys.isEmpty && refreshed.summary.fetched == 1 && refreshed.summary.missing == 0, "\(refreshed.summary)")
        let staleOffline = StubProvider(stale: ["Artist A": oldList], answers: ["Artist A": newList])
        let offlineRead = await ArtistMapLoader.load(artists: ["Artist A"], provider: staleOffline, fetchMissing: true, isOffline: { true }, onUpdate: { _ in })
        let untouched = staleOffline.calls.with { $0.isEmpty }
        r.check("offline, an old answer keeps drawing and nothing is asked", offlineRead.neighbors[key("Artist A")]?.first?.name == "Old Neighbor" && untouched && offlineRead.summary.stopped == .offline && offlineRead.summary.staleKeys.count == 1)
        let staleFailing = StubProvider(stale: ["Artist A": oldList], answers: [:], failing: ["Artist A"])
        let failedRefresh = await ArtistMapLoader.load(artists: ["Artist A"], provider: staleFailing, fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in })
        r.check("a refresh that fails keeps the old answer rather than losing the links", failedRefresh.neighbors[key("Artist A")]?.first?.name == "Old Neighbor" && failedRefresh.summary.failed == 1 && failedRefresh.summary.staleKeys.count == 1)
        let freshAndStale = StubProvider(saved: ["Artist B": newList], stale: ["Artist A": oldList])
        let both = await ArtistMapLoader.load(artists: ["Artist A", "Artist B"], provider: freshAndStale, fetchMissing: false, isOffline: neverOffline, onUpdate: { _ in })
        r.check("a current answer is not marked stale", both.summary.staleKeys == [key("Artist A")] && both.summary.fromSaved == 1 && both.neighbors.count == 2)

        let slow = (1...20).map { "Slow \($0)" }
        let slowAnswers = Dictionary(uniqueKeysWithValues: slow.map { ($0, savedList) })
        let slowProvider = StubProvider(answers: slowAnswers, delay: 60_000_000)
        let task = Task { await ArtistMapLoader.load(artists: slow, provider: slowProvider, fetchMissing: true, isOffline: neverOffline, onUpdate: { _ in }) }
        try? await Task.sleep(nanoseconds: 150_000_000)
        task.cancel()
        let cancelled = await task.value
        let keptSome = cancelled.summary.fetched > 0 && cancelled.summary.fetched < 20 && cancelled.neighbors.count == cancelled.summary.fetched
        r.check("stopping the lookups keeps what has arrived", cancelled.summary.stopped == .cancelled && keptSome, "\(cancelled.summary)")
    }

    // MARK: The local answer cache

    // MARK: Show in Artist Map

    /// "Show in Artist Map" from an artist's menu: the request, the way back, and the period the map is drawn for.
    @MainActor
    private static func showInMapChecks(_ r: Report, _ container: ModelContainer) async {
        let router = ArtistMapRouter()
        let nothing = router.take()
        router.show(artist: "Artist A")
        let first = router.take()
        r.check("an artist asked for is handed to the map once", nothing == nil && first == "Artist A" && router.take() == nil && router.request?.artist == "Artist A")
        let firstID = router.request?.id
        router.show(artist: "Artist A")
        r.check("asking for the same artist again is a new request", router.request?.id != firstID && router.take() == "Artist A")

        let map = ToolDescriptor.all.first { $0.id == .artistMap }!
        let finder = ToolDescriptor.all.first { $0.id == .missingData }!
        var returns = 0

        // From another tab: the map alone on the Tools stack, with a way back that Query keeps.
        let tools = DetailNavigationCoordinator(origin: .tools)
        tools.path.append(finder)
        tools.open(map, from: DetailPredecessor(source: "Library", detail: "Library", onReturn: { returns += 1 }))
        tools.setOrigin(.tools, label: map.name)
        r.check("a map opened from another tab offers that tab as the way back, not a page", !tools.originWasOpenedOverAnotherPage)
        r.check("from another tab the map is alone on the Tools stack, with the way back", tools.path.count == 1 && tools.predecessor?.source == "Library" && !tools.isOverAnotherPage)
        tools.setOrigin(.tools, label: map.name)
        tools.goToArtist(ArtistIdentity(name: "Artist B"))
        tools.showToolPage(map, named: map.name)
        r.check("asked again from a page opened on the map, it goes back to that map", tools.path.count == 1 && tools.predecessor?.source == "Library" && returns == 0)
        tools.rememberToolPage()
        tools.path.append(ToolDescriptor.query)
        tools.predecessor = DetailPredecessor(source: "Tools", detail: "Artist Map", onReturn: {})
        tools.returnToPredecessor()
        r.check("coming back from Query keeps the map's way back to its tab", tools.path.count == 1 && tools.predecessor?.source == "Library" && tools.originLabel == map.name)
        tools.returnToPredecessor()
        r.check("going back leaves the Tools stack empty and returns once", tools.path.isEmpty && tools.predecessor == nil && returns == 1)

        // On the Tools tab: on top of the page that asked, whose own Back still works afterwards.
        let stack = DetailNavigationCoordinator(origin: .tools)
        stack.path.append(finder)
        stack.setOrigin(.tools, label: finder.name)
        stack.path.append(ArtistIdentity(name: "Artist A"))
        stack.showToolPage(map, named: map.name)
        r.check("on the Tools tab the map opens on top of the page that asked", stack.path.count == 3 && stack.isOverAnotherPage && !stack.isOverQuery && stack.predecessor == nil)
        stack.setOrigin(.tools, label: map.name)
        r.check("…and knows it has to offer the way back itself", stack.originWasOpenedOverAnotherPage)
        stack.goToArtist(ArtistIdentity(name: "Artist B"))
        stack.closePageOver()
        r.check("closing it restores that page's origin", !stack.isOverAnotherPage && stack.originLabel == finder.name && stack.path.count == 2)
        stack.goBack()
        r.check("…so its Back still goes to the tool underneath", stack.path.count == 1)

        // Two pages opened over others unwind one at a time.
        let nested = DetailNavigationCoordinator(origin: .tools)
        nested.path.append(ToolDescriptor.query)
        nested.setOrigin(.query)
        nested.pushOverQuery(ToolDescriptor.all.first { $0.id == .collageGenerator }!)
        nested.setOrigin(.tools, label: "Collage Generator")
        nested.showToolPage(map, named: map.name)
        nested.setOrigin(.tools, label: map.name)
        nested.path.removeLast()
        nested.restoreOriginIfPopped()
        let onCollage = nested.originLabel == "Collage Generator" && nested.isOverQuery
        nested.returnToQuery()
        r.check("a map over a collage over a query unwinds one page at a time", onCollage && nested.path.count == 1 && nested.origin == .query && !nested.isOverAnotherPage)

        // The period.
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"] != nil else {
            print("SKIP  the map period checks need SCROBLYTICS_STORE_PATH on a scratch store")
            return
        }
        let context = container.mainContext
        let recent = Date().addingTimeInterval(-2 * 86_400), longAgo = Date().addingTimeInterval(-800 * 86_400)
        for (artist, when) in [("Recent Artist", recent), ("Old Artist", longAgo)] {
            context.insert(Scrobble(artistName: artist, albumName: "Album", trackName: "Song", imageURL: nil, playedAt: when, lastConfirmedAt: .now))
        }
        try? context.save()
        await ScrobbleHistoryCache.shared.invalidate()
        let model = ArtistMapModel(container: container)
        await model.start()
        model.showFromElsewhere("Recent Artist")
        r.check("an artist played in the map's period keeps it", model.options.mode == .seed && model.options.seedArtist == "Recent Artist" && model.options.periodId == "last30", model.options.periodId)
        model.showFromElsewhere("Old Artist")
        r.check("an artist not played in it widens the map to All time", model.options.seedArtist == "Old Artist" && model.options.periodId == "alltime", model.options.periodId)

        // Following what is playing.
        r.check("asking for an artist from elsewhere does not follow what is playing", !model.options.followsNowPlaying)
        model.followNowPlaying("Recent Artist")
        r.check("following starts from the artist playing", model.options.followsNowPlaying && model.options.mode == .seed && model.options.seedArtist == "Recent Artist", "\(model.options)")
        r.check("the same artist playing another song changes nothing (whatever the case)", !model.nowPlayingChanged(artist: "recent artist") && model.options.seedArtist == "Recent Artist")
        r.check("nothing playing leaves the map as it is", !model.nowPlayingChanged(artist: nil) && !model.nowPlayingChanged(artist: "  ") && model.options.seedArtist == "Recent Artist" && model.options.followsNowPlaying)
        r.check("a different artist playing moves the map and keeps following", model.nowPlayingChanged(artist: "Old Artist") && model.options.seedArtist == "Old Artist" && model.options.followsNowPlaying)
        model.chooseSeed("Recent Artist")
        r.check("choosing an artist by hand stops following", !model.options.followsNowPlaying && !model.nowPlayingChanged(artist: "Old Artist") && model.options.seedArtist == "Recent Artist")
        model.followNowPlaying("Old Artist")
        let onSeedMap = model.options
        model.options.mode = .top
        model.optionsChanged(from: onSeedMap)
        r.check("leaving the seed map stops following", !model.options.followsNowPlaying && !model.nowPlayingChanged(artist: "Recent Artist"))
        // Following still works after dots were dragged.
        let follower = ArtistMapModel(container: container)
        await follower.start()
        follower.followNowPlaying("Recent Artist")
        await follower.rescope()
        for _ in 0..<30 where follower.expansion < 1 { try? await Task.sleep(for: .milliseconds(100)) }
        follower.grabDot(index: 0)
        follower.drag(to: CGPoint(x: 0.2, y: 0.3))
        follower.releaseDot()
        r.check("a dot dragged on a followed map is pinned", follower.pinned.count == 1 && follower.options.followsNowPlaying, "\(follower.pinned.count)")
        let moved = follower.nowPlayingChanged(artist: "Old Artist")
        await follower.rescope()
        r.check("after a dot was dragged, a new artist playing still moves the map to them", moved && follower.options.followsNowPlaying && follower.seedKey == ArtistMapNames.key("Old Artist") && follower.shown.nodes.contains { ArtistMapNames.key($0.name) == ArtistMapNames.key("Old Artist") },
                "moved=\(moved) seed=\(follower.seedKey ?? "nil") shown=\(follower.shown.nodes.map(\.name))")
        r.check("the dragged dots are forgotten and nothing is left moving", follower.pinned.isEmpty && !follower.isSimulating)
        let saved = try? JSONDecoder().decode(ArtistMapModel.Options.self, from: JSONEncoder().encode(onSeedMap))
        let earlier = try? JSONDecoder().decode(ArtistMapModel.Options.self, from: Data(#"{"mode":"seed","seedArtist":"Artist A","reach":2}"#.utf8))
        r.check("the choice is saved, and settings saved before it existed do not follow", saved?.followsNowPlaying == true && earlier?.followsNowPlaying == false && earlier?.seedArtist == "Artist A")
        // Leave the scratch store as it was found: other checks run on the same file and count its plays.
        let mine: Set<String> = ["Recent Artist", "Old Artist"]
        if let added = try? context.fetch(FetchDescriptor<Scrobble>()).filter({ mine.contains($0.artistName) }) {
            for play in added { context.delete(play) }
            try? context.save()
        }
        await ScrobbleHistoryCache.shared.invalidate()
    }

    @MainActor
    private static func cacheChecks(_ r: Report, _ container: ModelContainer) async {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"] != nil else {
            print("SKIP  the answer cache checks need SCROBLYTICS_STORE_PATH on a scratch store")
            return
        }
        let store = SimilarityCacheStore(modelContainer: container)
        let client = LastfmAPIClient(apiKey: "0123456789abcdef0123456789abcdef", username: "nobody")
        let provider = LastfmSimilarityProvider(client: client, store: store)
        let list = (0..<100).map { sim("Neighbor \($0)", 1 - Double($0) / 100) }
        await provider.saveNeighbors(list, of: "Artist Cache")
        let back = await provider.savedNeighbors(of: "Artist Cache") ?? []
        let sameAsSaved = back.count == 100 && zip(back, list).allSatisfy { $0.name == $1.name && $0.match == $1.match }
        r.check("100 neighbors are saved and read back in order, with their scores", sameAsSaved)
        let upperCase = await provider.savedNeighbors(of: "ARTIST CACHE")
        r.check("the answer is found whatever the case of the name", upperCase != nil)
        let nobody = await provider.savedNeighbors(of: "Artist Nobody")
        r.check("an artist with no saved answer has none", nobody == nil)
        let rabbitHoleKey = "artist\u{1F}artist cache"
        let rabbitHole = await store.read(rabbitHoleKey, maxAge: LastfmSimilarityProvider.maxAge)
        r.check("Rabbit Hole's own answers are separate and untouched", rabbitHole == nil && LastfmSimilarityProvider.mapCacheKey("Artist Cache") != rabbitHoleKey)
        let stale = Data("[{\"name\":\"X\",\"match\":0.5}]".utf8)
        await store.write(LastfmSimilarityProvider.mapCacheKey("Artist Old"), payload: stale, now: Date().addingTimeInterval(-40 * 86_400))
        let old = await provider.savedNeighbors(of: "Artist Old")
        r.check("an answer older than 30 days is not used", old == nil)
        let oldStale = await provider.staleNeighbors(of: "Artist Old")
        r.check("…but it is still there to draw from, as an out-of-date answer", oldStale?.first?.name == "X")
        let freshStale = await provider.staleNeighbors(of: "Artist Cache")
        let neverStale = await provider.staleNeighbors(of: "Artist Nobody")
        r.check("a current answer, or none at all, is not an out-of-date one", freshStale == nil && neverStale == nil)
    }
}

/// `SCROBLYTICS_ARTISTMAP_DUMP=1` (with `SCROBLYTICS_STORE_PATH` on a copy of a library, Offline): builds the map from the similarity
/// answers already saved on that copy (Rabbit Hole's 30-neighbor lookups stand in for the map's own) and prints every line of it, so an
/// independent reading of the same saved answers can be compared edge by edge. Reads only; asks Last.fm nothing.
enum ArtistMapDump {
    private struct Saved: Codable { let name: String; let match: Double }

    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_ARTISTMAP_DUMP"] != nil else { return }
        Task { @MainActor in
            do {
                let snapshots = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
                let everyone = ArtistMapScope.top(snapshots: snapshots, count: Int.max)
                let plays = Dictionary(uniqueKeysWithValues: everyone.entries.map { (ArtistMapNames.key($0.name), $0) })
                let entries = try container.mainContext.fetch(FetchDescriptor<SimilarityLookupCacheEntry>())
                var answers: [String: [SimilarArtist]] = [:]
                var scope: [ArtistMapEntry] = []
                for entry in entries where entry.cacheKey.hasPrefix("artist\u{1F}") {
                    let name = String(entry.cacheKey.dropFirst("artist\u{1F}".count))
                    let key = ArtistMapNames.key(name)
                    guard let known = plays[key], let saved = try? JSONDecoder().decode([Saved].self, from: entry.payload) else { continue }
                    answers[key] = saved.map { SimilarArtist(name: $0.name, match: $0.match) }
                    scope.append(known)
                }
                let graph = ArtistMapGraph.build(scope: scope, libraryKeys: everyone.libraryKeys, neighbors: answers)
                print("MAP nodes=\(graph.nodes.filter { !$0.isGhost }.count) ghosts=\(graph.nodes.filter(\.isGhost).count) edges=\(graph.edges.count)")
                for edge in graph.edges {
                    let a = graph.nodes[edge.a], b = graph.nodes[edge.b]
                    print("EDGE\t\(a.key)\t\(b.key)\t\(edge.aToB)\t\(edge.bToA)\t\(b.isGhost ? "ghost" : "artist")")
                }
                let groups = ArtistMapGroups.find(in: graph.filtered(minMatch: 0.4, showGhosts: false))
                print("GROUPS \(groups.names) \(groups.sizes)")
                exit(0)
            } catch {
                print("DUMP FAILED \(error)")
                exit(1)
            }
        }
    }
}

/// `SCROBLYTICS_ARTISTMAP_TOOLTIP_PROBE=1`: the dot tooltips of the real screen on made-up data, with the area each one covers.
enum ArtistMapTooltipProbe {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_ARTISTMAP_TOOLTIP_PROBE"] != nil else { return }
        Task { @MainActor in
            let area = CGSize(width: 735, height: 449)
            let model = ArtistMapModel.sample(container: container, artists: 60, showGhosts: true, canvas: area)
            let view = NavigationStack {
                ArtistMapView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools), openQuery: { _, _, _ in }, sample: model)
            }
            .environment(NowPlayingStore())
            .environment(LovedTracksStore())
            .environment(FlaggedTracksStore())
            .environment(PopularityStore())
            .environment(TagStore())
            .environment(LibraryGapBadgeStore())
            .modelContainer(container)
            let found = await CustomIconChecks.tooltipAreas(of: view, width: 1100, height: 900, step: 4)
            let dots = found.filter { $0.text.contains("Click to highlight its links.") }
            let biggest = dots.map { $0.area.width * $0.area.height }.max() ?? 0
            let smallest = dots.map { $0.area.width * $0.area.height }.min() ?? 0
            print("TOOLTIPS total=\(found.count) dots=\(dots.count) smallestArea=\(Int(smallest)) biggestArea=\(Int(biggest))")
            // Each dot's tooltip must cover about the dot (at most 60 points across), not the whole map: a tooltip over the whole map is
            // shown once and not again when the pointer moves from dot to dot.
            let shown = model.shown.nodes.count
            let ok = dots.count == shown && biggest <= 60 * 60
            print(ok ? "PASS  every dot has its own tooltip, over the dot only" : "FAIL  dot tooltips: \(dots.count) of \(shown) dots, biggest area \(Int(biggest))")
            exit(ok ? 0 : 1)
        }
    }
}

/// `SCROBLYTICS_LAYOUT_SNAPSHOT_ARTISTMAP=<folder>`: the Artist Map screen on made-up data, dark and light, wide and narrow, with the
/// never-played dots on and off and at 200 artists, so the layout can be looked at without driving the app.
enum ArtistMapSnapshots {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_ARTISTMAP"] else { return }
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            // The drawing area (points) each window width gives the map, as measured from the first renders.
            let wideArea = CGSize(width: 735, height: 449), narrowArea = CGSize(width: 393, height: 447)
            let variants: [(name: String, artists: Int, ghosts: Bool, scheme: String, width: CGFloat, area: CGSize)] = [
                ("dark-wide", 60, true, "dark", 1100, wideArea), ("light-wide", 60, true, "light", 1100, wideArea),
                ("dark-narrow", 60, false, "dark", 760, narrowArea), ("light-large", 200, false, "light", 1100, wideArea),
                ("seed-one-light", 90, true, "light", 1100, wideArea), ("seed-two-dark", 90, true, "dark", 1100, wideArea),
                ("seed-two-narrow", 90, false, "light", 760, narrowArea),
                ("waiting-light", 60, false, "light", 1100, wideArea), ("refresh-dark", 60, false, "dark", 1100, wideArea),
                ("tall-light", 100, true, "light", 1700, CGSize(width: 1300, height: 900)),
                ("country-light", 60, true, "light", 1100, wideArea), ("country-dark", 60, true, "dark", 1100, wideArea),
                ("seed-offer-light", 90, true, "light", 1100, wideArea), ("seed-follow-dark", 90, true, "dark", 1100, wideArea),
                ("seed-follow-narrow", 90, false, "light", 760, narrowArea),
                ("seed-few-dark", 90, false, "dark", 760, narrowArea), ("seed-few-light", 90, false, "light", 1100, wideArea),
                ("panel-hidden-light", 60, true, "light", 1100, wideArea), ("panel-hidden-dark", 60, false, "dark", 760, narrowArea),
                ("fullscreen-dark", 60, true, "dark", 1500, CGSize(width: 1100, height: 760)), ("fullscreen-country-light", 60, true, "light", 1500, CGSize(width: 1100, height: 760)),
                ("fullscreen-hidden-light", 60, true, "light", 1500, CGSize(width: 1400, height: 760)),
                ("opening-half-dark", 60, true, "dark", 1100, wideArea), ("opening-start-light", 60, true, "light", 1100, wideArea),
                ("nowash-dark", 60, true, "dark", 1100, wideArea),
                ("dragged-dark", 60, true, "dark", 1100, wideArea), ("dragged-light", 60, true, "light", 1100, wideArea),
            ]
            for variant in variants {
                let model = variant.name.hasPrefix("seed")
                    ? ArtistMapModel.sampleSeed(container: container, steps: variant.name.contains("two") ? 2 : 1, showGhosts: variant.ghosts, minMatch: variant.name.contains("few") ? 85 : 30, canvas: variant.area)
                    : ArtistMapModel.sample(container: container, artists: variant.artists, showGhosts: variant.ghosts, canvas: variant.area)
                // Someone else is playing (the button offers them), or the seed is (and the map follows).
                let playing = NowPlayingStore()
                if variant.name.hasPrefix("seed-offer") {
                    playing.showTrackForSnapshot(NowPlayingTrack(artist: "Charlie Quartet", album: "Album", track: "Song", imageURL: nil))
                } else if variant.name.hasPrefix("seed-follow") {
                    model.options.followsNowPlaying = true
                    playing.showTrackForSnapshot(NowPlayingTrack(artist: variant.name.contains("narrow") ? "Bravo 2 and a Much Longer Name Than Fits" : "Bravo 2", album: "Album", track: "Song", imageURL: nil))
                }
                let view = NavigationStack {
                    ArtistMapView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools), openQuery: { _, _, _ in }, sample: model, startsFullScreen: variant.name.hasPrefix("fullscreen"))
                }
                .environment(playing)
                .environment(LovedTracksStore())
                .environment(FlaggedTracksStore())
                .environment(PopularityStore())
                .environment(TagStore())
                .environment(LibraryGapBadgeStore())
                .modelContainer(container)
                .environment(\.colorScheme, variant.scheme == "dark" ? .dark : .light)
                if variant.name.hasPrefix("country") || variant.name.contains("country") { model.installSampleOrigins() }
                if variant.name.contains("hidden") { model.options.showPanel = false }
                if variant.name == "opening-half-dark" { model.setExpansionForSnapshot(0.5) }
                if variant.name == "opening-start-light" { model.setExpansionForSnapshot(0.12) }
                if variant.name.hasPrefix("nowash") { model.options.colorWash = false }
                if variant.name.contains("country") { model.options.colorBy = .country }
                if variant.name.hasPrefix("dragged") {
                    var degree = [Int](repeating: 0, count: model.shown.nodes.count)
                    for edge in model.shown.edges { degree[edge.a] += 1; degree[edge.b] += 1 }
                    let pulled = model.shown.nodes.indices.filter { !model.shown.nodes[$0].isGhost }.max { degree[$0] != degree[$1] ? degree[$0] < degree[$1] : $0 > $1 }!
                    model.grabDot(index: pulled)
                    model.drag(to: CGPoint(x: min(model.positions[pulled].x + 0.3, 0.95), y: max(model.positions[pulled].y - 0.2, 0.05)))
                    model.releaseDot()
                    model.settleForTesting()
                }
                if variant.name.hasPrefix("fullscreen") { model.selectedKey = model.shown.nodes.first { !$0.isGhost }?.key }
                if variant.name.hasPrefix("waiting") { model.installSampleWaiting(count: 14, stale: false) }
                if variant.name.hasPrefix("refresh") { model.installSampleWaiting(count: 14, stale: true) }
                let height: CGFloat = variant.name.hasPrefix("tall") ? 1500 : 900
                let host = NSHostingView(rootView: view.frame(width: variant.width, height: height))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: variant.width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: variant.scheme == "dark" ? .darkAqua : .aqua)
                window.contentView = host
                window.setContentSize(NSSize(width: variant.width, height: height))
                for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "artistmap-\(variant.name).png"))
                }
            }
            // The shared card, as the Share popover draws it, in each shape and theme.
            let shared = ArtistMapModel.sample(container: container, artists: 60, showGhosts: true)
            shared.selectedKey = shared.shown.nodes.first { !$0.isGhost && $0.name.hasPrefix("Alpha") }?.key
            if let card = ArtistMapShare.card(model: shared) {
                for (name, size, theme) in [("wide-dark", ShareSize.wide, ShareTheme.dark), ("square-light", .square, .light), ("portrait-dark", .portrait, .dark)] {
                    var options = ShareOptions()
                    options.size = size
                    options.style = ShareStyle(theme: theme)
                    if let png = ShareRenderer.png(card: card, options: options, identity: .anonymous, images: [:], scale: 1) {
                        try? png.write(to: URL(fileURLWithPath: folder).appending(path: "artistmap-share-\(name).png"))
                    }
                }
                var noWash = ShareOptions()
                noWash.size = .wide
                noWash.flags = ["wash": false]
                if let png = ShareRenderer.png(card: card, options: noWash, identity: .anonymous, images: [:], scale: 1) {
                    try? png.write(to: URL(fileURLWithPath: folder).appending(path: "artistmap-share-wide-nowash.png"))
                }
                var plain = ShareOptions()
                plain.size = .wide
                plain.flags = ["highlight": false, "artwork": false]
                if let png = ShareRenderer.png(card: card, options: plain, identity: .anonymous, images: [:], scale: 1) {
                    try? png.write(to: URL(fileURLWithPath: folder).appending(path: "artistmap-share-wide-plain.png"))
                }
            }
            exit(0)
        }
    }
}
#endif
