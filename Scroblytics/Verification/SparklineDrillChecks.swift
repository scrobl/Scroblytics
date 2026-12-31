import AppKit
import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_SPARKDRILL_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): a click on a point of a detail page's trend line.
/// On made-up plays, and on a copy of a library when there is one, the query a point opens (run through the real query code) lists
/// exactly as many plays as the page counted for that point. Also the click on the line itself and the way back from the Query page.
/// Exits 0 on success.
enum SparklineDrillChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_SPARKDRILL_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            let calendar = AppCalendars.listening

            // MARK: Made-up plays at the awkward places
            let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 17, hour: 14, minute: 33))!
            var made: [(artist: String, album: String, track: String, at: Date)] = []
            func add(_ artist: String, _ album: String, _ track: String, daysAgo: Int, hour: Int = 12, minute: Int = 0) {
                let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
                made.append((artist, album, track, day.addingTimeInterval(Double(hour * 3600 + minute * 60))))
            }
            for n in stride(from: 0, through: 1200, by: 3) { add("Artist A", "Album One", "Song One", daysAgo: n, hour: n % 20, minute: 1) }
            for n in stride(from: 1, through: 1200, by: 7) { add("artist a", "album one", "song one", daysAgo: n, hour: 3, minute: 2) }
            for n in stride(from: 2, through: 900, by: 11) { add("Artist A feat. Artist B", "Album One", "Song Two", daysAgo: n, hour: 22, minute: 3) }
            for n in stride(from: 0, through: 700, by: 13) { add("Artist A", "Album Two", "Song One", daysAgo: n, hour: 8, minute: 4) }
            for n in stride(from: 4, through: 500, by: 9) { add("Artist A", "Album  One", "Song Three", daysAgo: n, hour: 9, minute: 5) }
            for n in stride(from: 5, through: 400, by: 6) { add("Artist B", "Album One", "Song One", daysAgo: n, hour: 10, minute: 6) }
            for n in stride(from: 0, through: 300, by: 4) {
                add("Artist C", "Gathered Songs", "Song Four", daysAgo: n, hour: 11, minute: 7)
                add("Artist D", "Gathered Songs", "Song Five", daysAgo: n, hour: 13, minute: 8)
            }
            for n in 0..<5 { add("Artist E", "", "Loose Song", daysAgo: n * 20, hour: 1, minute: 9) }
            add("Artist A", "Album One", "Song One", daysAgo: 0, hour: 14, minute: 40)   // after "now": outside every period below
            add("Artist A", "Album One", "Song One", daysAgo: 30, hour: 0, minute: 0)
            add("Artist A", "Album One", "Song One", daysAgo: 30, hour: 23, minute: 59)

            guard let scratch = try? ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else {
                print("FAIL  an in-memory store can be made"); exit(1)
            }
            let context = scratch.mainContext
            for play in made { context.insert(Scrobble(artistName: play.artist, albumName: play.album, trackName: play.track, imageURL: nil, playedAt: play.at, lastConfirmedAt: now)) }
            try? context.save()
            let snapshots = made.map { ScrobbleSnapshot(artistName: $0.artist, albumName: $0.album, trackName: $0.track, imageURL: nil, playedAt: $0.at) }
                .sorted { $0.playedAt < $1.playedAt }
            let canonical = QueryIdentity.canonicalizingArtists(snapshots)

            let ranges: [(String, DateRange)] = [
                ("by day", DateRange(from: now.addingTimeInterval(-60 * 86400), to: now)),
                ("by week", DateRange(from: now.addingTimeInterval(-365 * 86400), to: now)),
                ("by month", DateRange(from: now.addingTimeInterval(-1200 * 86400), to: now)),
            ]
            @MainActor func stats(_ subject: SparklineDrill.Subject, _ range: DateRange, _ context: ModelContext) -> EntityStats? {
                switch subject {
                case .artist(let artist): try? EntityStatsEngine.fetchArtistStats(context: context, artist: artist, range: range)
                case .album(let artist, let album): try? EntityStatsEngine.fetchAlbumStats(context: context, artist: artist, album: album, range: range)
                case .track(let artist, let track, let album): try? EntityStatsEngine.fetchTrackStats(context: context, artist: artist, track: track, range: range, album: album)
                }
            }
            let subjects: [(String, SparklineDrill.Subject)] = [
                ("an artist", .artist("Artist A")),
                ("an album with a featured credit, beside a spelling the page leaves out", .album(artist: "Artist A", album: "Album One")),
                ("a compilation", .album(artist: "Various Artists", album: "Gathered Songs")),
                ("a track on two albums", .track(artist: "Artist A", track: "Song One", album: nil)),
                ("that track on one album", .track(artist: "Artist A", track: "Song One", album: "Album Two")),
                ("a track with no album", .track(artist: "Artist E", track: "Loose Song", album: nil)),
            ]
            for (what, subject) in subjects {
                for (how, range) in ranges {
                    guard let page = stats(subject, range, context), !page.trend.isEmpty, let counted = page.trendRange else {
                        check("\(what), \(how): the page has a trend line", false); continue
                    }
                    var wrong: [String] = []
                    var listed = 0, points = 0
                    for bucket in page.trend {
                        let drill = SparklineDrill.drill(subject, bucketStart: bucket.start, range: counted, plays: canonical)
                        let rows = matches(drill.spec, canonical)
                        if rows != bucket.count { wrong.append("\(drill.detail): \(rows) vs \(bucket.count)") }
                        listed += rows
                        if bucket.count > 0 { points += 1 }
                    }
                    check("\(what), \(how): every point's query lists exactly its plays (\(points) points, \(page.plays) plays)", wrong.isEmpty && listed == page.plays && points > 0,
                          "\(listed) listed; " + wrong.prefix(3).joined(separator: "; "))
                }
            }

            let monthRange = ranges[2].1
            let first = TrendEngine.bucketStart(monthRange.from, granularity: .month)
            check("the first point starts where the period does, not at the start of its month", SparklineDrill.window(bucketStart: first, range: monthRange).from == monthRange.from)
            let last = TrendEngine.bucketStart(monthRange.to, granularity: .month)
            check("and the last ends where the period does", SparklineDrill.window(bucketStart: last, range: monthRange).to == monthRange.to)
            let aDrill = SparklineDrill.drill(.artist("Artist A"), bucketStart: first, range: monthRange, plays: canonical)
            check("the query lists single plays, newest first, with the time and album", aDrill.spec.target == .scrobble && aDrill.spec.columns == [QueryFieldRef("playedAt"), QueryFieldRef("playAlbum")] && aDrill.spec.sorts.first?.direction == .descending)
            let albumDrill = SparklineDrill.drill(.album(artist: "Artist A", album: "Album One"), bucketStart: first, range: monthRange, plays: canonical)
            check("an album's query leaves the album column out", albumDrill.spec.columns == [QueryFieldRef("playedAt")])
            check("and is named for the page and the point", albumDrill.page == "Album One" && albumDrill.detail.hasPrefix("Scrobbles · Album One · "), albumDrill.detail)
            check("the query can be saved and read back unchanged", (try? JSONDecoder().decode(QuerySpec.self, from: JSONEncoder().encode(albumDrill.spec))) == albumDrill.spec)

            // MARK: The router and the way back
            let router = PlaysQueryRouter()
            router.show(aDrill)
            check("a click is taken once", router.take() == aDrill && router.take() == nil)
            router.show(aDrill)
            check("the same point clicked again is a new request", router.take() == aDrill)

            let tool = DetailNavigationCoordinator(origin: .tools)
            tool.path.append("tool"); tool.setOrigin(.tools, label: "A Tool"); tool.path.append(ArtistIdentity(name: "Artist A"))
            tool.pushQueryPage(HandedQuery(spec: aDrill.spec, backTitle: "Artist A"))
            check("on a page under a tool, Query opens on top and becomes the origin", tool.path.count == 3 && tool.origin == .query)
            tool.setOrigin(.query)
            tool.path.append(TrackIdentity(artist: "Artist A", name: "Song One"))
            tool.goBack()
            check("a page opened from its results goes back to it", tool.path.count == 3)
            tool.closePageOver()
            check("its way back returns to the page that was clicked", tool.path.count == 2 && tool.origin == .tools && tool.originTitle == "A Tool")
            tool.goBack()
            check("and Back still works there", tool.path.count == 1)

            let over = DetailNavigationCoordinator(origin: .tools)
            over.path.append("query"); over.setOrigin(.query); over.path.append(ArtistIdentity(name: "Artist A"))
            over.pushQueryPage(HandedQuery(spec: aDrill.spec, backTitle: "Artist A"))
            over.setOrigin(.query)
            over.path.append(ArtistIdentity(name: "Artist B"))
            over.pushQueryPage(HandedQuery(spec: aDrill.spec, backTitle: "Artist B"))
            over.closePageOver()
            check("one Query opened over another's results closes back to the page clicked", over.path.count == 4)
            over.goBack(); over.closePageOver()
            check("and so on down", over.path.count == 2 && over.origin == .query)
            over.goBack()
            check("leaving the first query as it was", over.path.count == 1)

            var returned = 0
            let across = DetailNavigationCoordinator(origin: .tools)
            across.path.append("something older")
            across.open(HandedQuery(spec: aDrill.spec), from: DetailPredecessor(source: "Library", detail: aDrill.detail, onReturn: { returned += 1 }))
            across.setOrigin(.query)
            check("from another tab, Query opens alone in Tools with the way back named", across.path.count == 1 && across.predecessor?.source == "Library")
            across.returnToPredecessor()
            check("and the way back goes there and clears it", returned == 1 && across.path.isEmpty && across.predecessor == nil)

            // MARK: Library › Saved Queries
            do {
                let picked = DetailNavigationCoordinator(origin: .tools)
                var back = 0
                picked.path.append("something older")
                picked.openSavedQuery(UUID(), from: DetailPredecessor(source: "Timeline", detail: "Timeline", onReturn: { back += 1 }))
                picked.setOrigin(.query)
                check("a saved query from another tab opens alone, with the way back named", picked.path.count == 1 && picked.predecessor?.source == "Timeline")
                picked.openSavedQuery(UUID(), from: nil)
                check("the next one replaces it and keeps that way back", picked.path.count == 1 && picked.predecessor?.source == "Timeline")
                picked.returnToPredecessor()
                check("which goes there", back == 1 && picked.path.isEmpty)
                picked.path.append("a tool")
                picked.openSavedQuery(UUID(), from: nil)
                check("on the Tools tab its way back is the Tools page", picked.path.count == 1 && picked.predecessor == nil)

                let memory = try? ModelContainer(for: SavedConditionSet.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                if let memory {
                    let context = memory.mainContext
                    let commands = WindowCommandState()
                    let host = NSHostingView(rootView: Text("Window").modifier(SavedQueryMenuFeed(commands: commands)).modelContainer(memory))
                    // A window that shrinks to fit its text can ask AppKit for one layout pass too many, which ends the app.
                    host.sizingOptions = []
                    let hidden = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
                    hidden.contentView = host
                    hidden.orderFrontRegardless()
                    @MainActor func names() async -> [String] {
                        try? await Task.sleep(for: .milliseconds(400))
                        return commands.savedQueries.map(\.name)
                    }
                    let before = await names()
                    var spec = QuerySpec(target: .album)
                    spec.limit = 7
                    let second = SavedConditionSet(name: "Query B", specJSON: (try? spec.encoded()) ?? Data())
                    context.insert(second)
                    context.insert(SavedConditionSet(name: "Query A", specJSON: (try? QuerySpec(target: .track).encoded()) ?? Data()))
                    try? context.save()
                    let two = await names()
                    second.name = "A Query"
                    try? context.save()
                    let renamed = await names()
                    check("the menu lists saved queries by name, and follows a save and a rename", before.isEmpty && two == ["Query A", "Query B"] && renamed == ["A Query", "Query A"], "\(before) \(two) \(renamed)")

                    commands.openSavedQuery(second.id)
                    if case .savedQuery(let id) = commands.command { check("picking one asks the window for it", id == second.id && commands.request == 1) } else { check("picking one asks the window for it", false) }

                    let model = QueryBuilderModel(container: container)
                    // While this is set, the model doesn't write the query it holds to this Mac's preferences.
                    setenv("SCROBLYTICS_QUERY_SPEC", "check", 1)
                    model.loadSavedSet(second.id, context: context)
                    check("the page holds the saved query, and Save updates it", model.spec == spec && model.loadedSetID == second.id)
                    model.loadSavedSet(UUID(), context: context)
                    check("one deleted in the meantime changes nothing", model.spec == spec && model.loadedSetID == second.id)
                    unsetenv("SCROBLYTICS_QUERY_SPEC")

                    context.delete(second)
                    try? context.save()
                    let left = await names()
                    check("a deleted one leaves the menu", left == ["Query A"], "\(left)")
                    hidden.orderOut(nil)
                } else { check("a scratch database for saved queries", false) }
            }

            // MARK: The click on the line
            let buckets = (0..<11).map { TrendBucket(start: now.addingTimeInterval(Double($0) * 86400), count: $0 == 4 ? 0 : $0 + 1) }
            check("a position picks the nearest point", TrendSparkline.index(at: 0, width: 300, count: 11) == 0 && TrendSparkline.index(at: 300, width: 300, count: 11) == 10 && TrendSparkline.index(at: 162, width: 300, count: 11) == 5 && TrendSparkline.index(at: -20, width: 300, count: 11) == 0 && TrendSparkline.index(at: 999, width: 300, count: 11) == 10)
            let clicked = KeychainChecks.LockedBox<[Int]>([])
            let line = TrendSparkline(buckets: buckets, onSelect: { bucket in clicked.mutate { $0.append(bucket.count) } }).frame(width: 300, height: 80)
            let hosting = NSHostingView(rootView: line)
            hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 80)
            let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            window.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(500))
            @MainActor func click(_ x: CGFloat) async {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 40), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                        window.sendEvent(event)
                    }
                    try? await Task.sleep(for: .milliseconds(80))
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
            await click(61)    // nearest point 2: three plays
            await click(121)   // nearest point 4: none
            await click(299)   // the last point: eleven
            check("a click opens the point nearest it, and a point with no plays opens nothing", clicked.value == [3, 11], "\(clicked.value)")
            window.orderOut(nil)

            // MARK: A second query takes the first one's place
            // From another tab, Query replaces whatever the Tools stack held, which may be the page of an earlier click.
            let navigation = DetailNavigationCoordinator(origin: .tools)
            let onScreen = KeychainChecks.LockedBox<[UUID]>([])
            let stackHost = NSHostingView(rootView: HandedStackProbe(navigation: navigation, onScreen: onScreen))
            stackHost.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
            let stackWindow = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
            stackWindow.contentView = stackHost
            stackWindow.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(500))
            var shown: [Bool] = []
            for _ in 0..<3 {
                let query = HandedQuery(spec: QuerySpec(target: .scrobble))
                navigation.open(query, from: DetailPredecessor(source: "Library", detail: "Scrobbles", onReturn: {}))
                try? await Task.sleep(for: .milliseconds(700))
                shown.append(onScreen.value.last == query.id)
            }
            check("each new query from another tab gets its own page, not the one before it", shown == [true, true, true], "\(shown)")
            stackWindow.orderOut(nil)

            // MARK: A copy of a real library, when there is one
            let raw = (try? await ScrobbleHistoryCache.shared.snapshots(container: container)) ?? []
            if raw.count > 1000 {
                let history = (try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)) ?? []
                var artists: [String: Int] = [:], albums: [[String]: Int] = [:], tracks: [[String]: Int] = [:]
                for s in history {
                    artists[s.artistName, default: 0] += 1
                    if !s.albumName.isEmpty { albums[[s.artistName, s.albumName], default: 0] += 1 }
                    tracks[[s.artistName, s.trackName], default: 0] += 1
                }
                /// The busiest few, and a spread of others: every so-many-th of the rest, in name order.
                func pick<Key>(_ counts: [Key: Int], order: (Key, Key) -> Bool) -> [Key] {
                    let ranked = counts.keys.sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : order($0, $1) }
                    let rest = ranked.dropFirst(15).sorted(by: order)
                    return Array(ranked.prefix(15)) + stride(from: 0, to: rest.count, by: max(1, rest.count / 45)).map { rest[$0] }
                }
                let picked: [SparklineDrill.Subject] =
                    pick(artists) { $0 < $1 }.map { .artist($0) }
                    + pick(albums) { $0.joined(separator: "\u{0}") < $1.joined(separator: "\u{0}") }.map { .album(artist: $0[0], album: $0[1]) }
                    + pick(tracks) { $0.joined(separator: "\u{0}") < $1.joined(separator: "\u{0}") }.map { .track(artist: $0[0], track: $0[1], album: nil) }
                let end = history.last!.playedAt
                let periods: [DateRange] = [
                    DateRange(from: history.first!.playedAt, to: end), DateRange(from: end.addingTimeInterval(-365 * 86400), to: end),
                    DateRange(from: end.addingTimeInterval(-30 * 86400), to: end),
                ]
                var points = 0, wrong: [String] = []
                for subject in picked {
                    for range in periods {
                        guard let page = stats(subject, range, container.mainContext), let counted = page.trendRange else { continue }
                        for bucket in page.trend where bucket.count > 0 {
                            let window = SparklineDrill.window(bucketStart: bucket.start, range: counted)
                            let slice = Array(history[Self.slice(history, window)])
                            let drill = SparklineDrill.drill(subject, bucketStart: bucket.start, range: counted, plays: slice)
                            let rows = matches(drill.spec, slice)
                            points += 1
                            if rows != bucket.count { wrong.append("\(drill.detail): query \(rows), page \(bucket.count)") }
                        }
                    }
                }
                check("real library: \(points) points on \(picked.count) artists, albums and tracks each list exactly the page's plays", wrong.isEmpty && points > 0,
                      "\(wrong.count) differ: " + wrong.prefix(8).joined(separator: " | "))
                if let top = artists.max(by: { $0.value < $1.value }) {
                    let range = periods[0]
                    let started = Date()
                    let drill = await SparklineDrill.load(.artist(top.key), bucketStart: TrendEngine.bucketStart(end, granularity: TrendEngine.autoGranularity(range)), range: range, container: container)
                    check("real library: a click on the busiest artist's page is ready within a second", drill != nil && Date().timeIntervalSince(started) < 1, String(format: "%.2f s", Date().timeIntervalSince(started)))
                }
            } else {
                print("      (no library copy here: the real-data cross-check was skipped)")
            }

            print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// How many plays a query lists, run the way Query runs it. -1 if the query isn't valid.
    private static func matches(_ spec: QuerySpec, _ plays: [ScrobbleSnapshot]) -> Int {
        guard let validated = try? spec.validate(against: .standard) else { return -1 }
        let run = QueryRun(target: spec.target, asOf: Date(), scrobbles: spec.countedPlays(plays), allTimeScrobbles: plays, snapshots: QuerySnapshots())
        return QueryEngine.evaluate(validated, run: run).matchedCount
    }

    /// Where the plays of a stretch of time sit in the history (oldest first).
    private static func slice(_ plays: [ScrobbleSnapshot], _ range: DateRange) -> Range<Int> {
        func first(_ test: (Date) -> Bool) -> Int {
            var lo = 0, hi = plays.count
            while lo < hi { let mid = (lo + hi) / 2; if test(plays[mid].playedAt) { hi = mid } else { lo = mid + 1 } }
            return lo
        }
        let start = first { $0 >= range.from }
        return start..<max(start, first { $0 > range.to })
    }
}

/// Stands in for the Tools stack: the real navigation and the real destination, with a page that, like Query, keeps what it was first
/// given and says which that was.
private struct HandedStackProbe: View {
    let navigation: DetailNavigationCoordinator
    let onScreen: KeychainChecks.LockedBox<[UUID]>

    var body: some View {
        NavigationStack(path: Binding(get: { navigation.path }, set: { navigation.path = $0 })) {
            Text("Tools")
                .handedQueryDestination { KeptQueryPage(handed: $0, onScreen: onScreen) }
        }
    }
}

private struct KeptQueryPage: View {
    @State private var taken: UUID
    let onScreen: KeychainChecks.LockedBox<[UUID]>

    init(handed: HandedQuery, onScreen: KeychainChecks.LockedBox<[UUID]>) {
        _taken = State(initialValue: handed.id)
        self.onScreen = onScreen
    }

    var body: some View {
        let _ = onScreen.mutate { $0.append(taken) }
        Text(taken.uuidString)
    }
}
#endif
