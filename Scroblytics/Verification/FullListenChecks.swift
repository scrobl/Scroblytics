import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_FULLLISTEN_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): full listens over made-up plays: the rule itself, and
/// the calendar, Query, the Top Charts ranking, the album page's tile, the share card and the playlist recipe that use it. Sends nothing.
///
/// `SCROBLYTICS_FULLLISTEN_REAL=1` (with a store copy and `SCROBLYTICS_OFFLINE=1`): the same counts over a real library, against a recount
/// made another way (the history cut into unbroken stretches of one album), and the screens against each other.
///
/// `SCROBLYTICS_FULLLISTEN_SNAPSHOT=<folder>` (with a store copy): draws Top Charts as the launch arguments set it (for example
/// `-topCharts.albums.fullListens YES -chartDateSettings.rangeId alltime`), Album Turnovers' rows and the album page's tiles.
enum FullListenChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let env = ProcessInfo.processInfo.environment
        if env["SCROBLYTICS_FULLLISTEN_REAL"] != nil { runReal(container: container); return }
        if let folder = env["SCROBLYTICS_FULLLISTEN_SNAPSHOT"] { snapshot(to: URL(fileURLWithPath: folder), container: container); return }
        guard env["SCROBLYTICS_FULLLISTEN_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
                print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  [\(detail())]")")
                if !ok { failures += 1 }
            }
            let base = Date(timeIntervalSince1970: 1_600_000_000)
            let list = ["One", "Two", "Three", "Four"]
            var turnover = AlbumTurnoverEngine.Snapshot()
            func give(_ artist: String, _ album: String, _ tracks: [String]) {
                turnover.resolutions[TextNormalization.albumIdentityKey(artist: artist, album: album)] = .manual(tracks: tracks)
            }
            give("Artist A", "Album One", list)
            /// Plays four minutes apart from `hour` on. "x:Title" is another artist's song; "-:Title" a song with no album; "+N" waits N minutes more.
            func plays(_ hour: Double, _ titles: [String], artist: String = "Artist A", album: String = "Album One") -> [ScrobbleSnapshot] {
                var minute = 0.0
                var made: [ScrobbleSnapshot] = []
                for title in titles {
                    if title.hasPrefix("+") { minute += Double(title.dropFirst())!; continue }
                    let other = title.hasPrefix("x:"), loose = title.hasPrefix("-:")
                    made.append(ScrobbleSnapshot(
                        artistName: other ? "Artist Z" : artist, albumName: other ? "Other Album" : loose ? "" : album,
                        trackName: other || loose ? String(title.dropFirst(2)) : title, imageURL: nil,
                        playedAt: base.addingTimeInterval(hour * 3600 + minute * 60)
                    ))
                    minute += 4
                }
                return made
            }
            func count(_ history: [ScrobbleSnapshot], artist: String = "Artist A", album: String = "Album One") -> Int {
                FullListenEngine.library(plays: history.sorted { $0.playedAt < $1.playedAt }, turnover: turnover).albums
                    .first { $0.artist == artist && $0.album == album }?.count ?? 0
            }

            check("in order: one", count(plays(0, list)) == 1)
            check("any order, with a repeat: one", count(plays(0, ["Four", "Two", "Two", "One", "Three"])) == 1)
            check("a track short: none", count(plays(0, ["One", "Two", "Three", "Three"])) == 0)
            check("another artist’s song in between, minutes apart: none", count(plays(0, ["One", "Two", "x:Song", "Three", "Four"])) == 0)
            check("a song with no album in between: none", count(plays(0, ["One", "Two", "-:Loose Song", "Three", "Four"])) == 0)
            check("other songs before and after: still one", count(plays(0, ["x:Song", "One", "Two", "Three", "Four", "x:Song"])) == 1)
            check("interrupted, then played whole: one", count(plays(0, ["One", "Two", "x:Song"] + list)) == 1)
            check("a pause of 30 minutes is allowed, a longer one isn’t",
                  count(plays(0, ["One", "Two", "+26", "Three", "Four"])) == 1 && count(plays(0, ["One", "Two", "+27", "Three", "Four"])) == 0)
            check("a bonus track of the same album doesn’t break it", count(plays(0, ["One", "Two", "Bonus", "Three", "Four"])) == 1)
            check("another edition’s name of the same album doesn’t break it",
                  count(plays(0, ["One", "Two"]) + plays(8.0 / 60, ["Three", "Four"], album: "Album One (Deluxe Edition)")) == 1)
            check("twice in a row: two", count(plays(0, list + list)) == 2)
            check("one and a half: one", count(plays(0, list + ["One", "Two"])) == 1)
            check("spread over days: a turnover but no full listen",
                  count(plays(0, ["One", "Two"]) + plays(30, ["Three", "Four"])) == 0)

            give("Artist A", "Short One", ["One", "Two", "Three"])
            check("an album of three tracks has none", count(plays(0, ["One", "Two", "Three"], album: "Short One"), album: "Short One") == 0)
            give("Artist A", "Twin Titles", ["Intro", "One", "Two", "Three", "Intro"])
            check("a title listed twice has to be played twice",
                  count(plays(0, ["Intro", "One", "Two", "Three"], album: "Twin Titles"), album: "Twin Titles") == 0
                      && count(plays(0, ["Intro", "One", "Two", "Three", "Intro"], album: "Twin Titles"), album: "Twin Titles") == 1)
            let unknown = FullListenEngine.library(plays: plays(0, list, album: "Not Looked Up"), turnover: turnover)
            check("an album not looked up yet is counted as waiting, not as none", unknown.albums.isEmpty && unknown.pending == 1)

            // Never more full listens than turnovers, and the turnover carries them.
            let mixed = (plays(0, list) + plays(10, ["One", "Two"]) + plays(40, ["Three", "Four"]) + plays(60, ["One", "x:Song", "Two", "Three", "Four"])).sorted { $0.playedAt < $1.playedAt }
            let mixedGroup = AlbumTurnoverEngine.filedGroups(mixed).first { $0.displayName == "Album One" }!
            if case .value(let plain) = turnover.lookup(for: mixedGroup) {
                let full = plain.withFullListens(of: mixedGroup, history: .init(mixed))
                check("three turnovers, one of them in one sitting", full.cyclesCompleted == 3 && full.fullListens?.count == 1, "\(full.cyclesCompleted) \(String(describing: full.fullListens?.count))")
                let facts = AlbumDetailModel.turnoverFacts(.ready(full), onFixAlbumMatch: {})
                check("the album page has a Full listens tile with the last date", facts.last?.label == "Full listens" && facts.last?.displayText == "1" && facts.last?.detail?.hasPrefix("Last ") == true)
                check("and none where full listens can’t be counted", !AlbumDetailModel.turnoverFacts(.ready(plain), onFixAlbumMatch: {}).map(\.label).contains("Full listens"))

                // Album Turnovers' menu and the open row's date.
                typealias Filter = AlbumTurnoversView.FullListenFilter
                var pieces = full
                pieces.fullListens = .init(artist: "Artist A", album: "Album One", tracks: 4, listens: [])
                let unfinishedPlays = plays(0, ["One", "Two"])
                let unfinishedGroup = AlbumTurnoverEngine.filedGroups(unfinishedPlays).first!
                func groups(_ t: AlbumTurnoverEngine.AlbumTurnover) -> [Bool] { [Filter.all, .atLeastOne, .never].map { $0.includes(t) } + [Filter.isUncountable(t)] }
                check("the menu: with one, only in pieces, can’t be counted",
                      groups(full) == [true, true, false, false] && groups(pieces) == [true, false, true, false] && groups(plain) == [true, false, false, true],
                      "\(groups(full)) \(groups(pieces)) \(groups(plain))")
                if case .value(let started) = turnover.lookup(for: unfinishedGroup) {
                    let unfinished = started.withFullListens(of: unfinishedGroup, history: .init(unfinishedPlays))
                    check("an album never finished isn’t “never in one sitting”", unfinished.fullListens?.count == 0 && groups(unfinished) == [true, false, false, false], "\(groups(unfinished))")
                } else { check("the unfinished album has a turnover", false) }
                check("the open row has the last full listen’s date, and none without one",
                      AlbumTurnoverTrackList(turnover: full, imageURL: nil).summary.hasSuffix("Last full listen \(full.fullListens!.last!.formatted(date: .abbreviated, time: .omitted))")
                          && !AlbumTurnoverTrackList(turnover: pieces, imageURL: nil).summary.contains("full listen"))
                let saved = try? JSONDecoder().decode(AlbumTurnoversView.Options.self, from: Data(#"{"sort":"most","candidateLimit":50,"includeCompilations":true,"showNeverTurnedOver":true,"onlyCloseToTurnover":false}"#.utf8))
                check("settings saved before the menu existed still open", saved?.sort == .most && saved?.candidateLimit == 50 && saved?.fullListens == nil)
            } else { check("the made-up album has a turnover", false) }

            // The calendar.
            let calendarPlays = (plays(0, list + list) + plays(48, ["One", "Two", "x:Song", "Three", "Four"])).sorted { $0.playedAt < $1.playedAt }
            let marked = CalendarEngine.buildIndex(scrobbles: calendarPlays, turnover: turnover).highlights.values.flatMap { $0 }.filter { $0.kind == .wholeAlbum }
            check("the calendar marks the day once, says twice, and leaves out the interrupted one",
                  marked.count == 1 && marked[0].title == "Album One, start to finish" && marked[0].detail.hasSuffix("in one sitting, 2 times"), "\(marked)")

            // Query.
            var snapshots = QuerySnapshots()
            snapshots.turnover = turnover
            func cell(_ field: String, _ history: [ScrobbleSnapshot], counted: [ScrobbleSnapshot]? = nil, scope: QueryScope? = nil) -> QueryCell? {
                var ref = QueryFieldRef(field)
                ref.scope = scope
                var spec = QuerySpec(target: .album)
                spec.columns = [ref]
                guard let validated = try? spec.validate(against: .standard) else { return nil }
                let run = QueryRun(target: .album, asOf: base.addingTimeInterval(400 * 86_400), scrobbles: counted ?? history, allTimeScrobbles: history, snapshots: snapshots)
                return QueryEngine.evaluate(validated, run: run).rows.first { $0.entity.name == "Album One" }?.cells[validated.columns[0].cacheKey]
            }
            check("Query: the count", cell("fullListens", calendarPlays) == .value(.number(2)), "\(String(describing: cell("fullListens", calendarPlays)))")
            check("Query: the last one’s date", cell("fullListenLast", calendarPlays) == .value(.date(base.addingTimeInterval(28 * 60))), "\(String(describing: cell("fullListenLast", calendarPlays)))")
            check("Query: none is 0, and has no date", cell("fullListens", plays(0, ["One"])) == .value(.number(0)) && cell("fullListenLast", plays(0, ["One"])) == .missing)
            let interrupted = plays(0, ["One", "Two", "x:Song", "Three", "Four"])
            check("Query: a song the query leaves out still interrupts", cell("fullListens", interrupted, counted: interrupted.filter { $0.artistName == "Artist A" }) == .value(.number(0)))
            check("Query: a date scope counts only its own", cell("fullListens", calendarPlays, scope: QueryScope(kind: .absolute, from: base.addingTimeInterval(16 * 60))) == .value(.number(1)),
                  "\(String(describing: cell("fullListens", calendarPlays, scope: QueryScope(kind: .absolute, from: base.addingTimeInterval(16 * 60)))))")

            // Top Charts.
            func album(_ artist: String, _ name: String, days: [Double]) -> FullListenEngine.AlbumListens {
                .init(artist: artist, album: name, tracks: 4, listens: days.map { .init(start: base.addingTimeInterval($0 * 86_400), end: base.addingTimeInterval($0 * 86_400 + 2_400)) })
            }
            let hits = ["Artist A", "Artist B", "Artist C", "Artist D"].enumerated().map { album($0.element, "Greatest Hits", days: [Double($0.offset + 1)]) }
            let albums = hits + [album("Artist E", "Album Five", days: [1, 2, 3, 40]), album("Artist F", "Album Six", days: [35, 36, 37, 38, 39])]
            let whole = DateRange(from: base, to: base.addingTimeInterval(50 * 86_400)), earlier = DateRange(from: base, to: base.addingTimeInterval(30 * 86_400))
            let ranked = TopChartsEngine.rankFullListens(albums, range: whole, compareRange: earlier, limit: 100)
            check("the chart counts listens and ranks by them", ranked.prefix(2).map(\.name) == ["Album Six", "Album Five"] && ranked.prefix(2).map(\.playcount) == [5, 4])
            check("with movement: one new, one down from first", ranked[0].previousRank == nil && ranked[1].previousRank == 1 && ranked[1].peakRank == 1)
            check("albums that share a name stay apart", ranked.filter { $0.name == "Greatest Hits" }.compactMap(\.artist) == ["Artist A", "Artist B", "Artist C", "Artist D"], "\(ranked.map { ($0.name, $0.artist ?? "") })")
            check("a period counts only listens that lie inside it",
                  TopChartsEngine.rankFullListens(albums, range: DateRange(from: base.addingTimeInterval(86_400 + 60), to: base.addingTimeInterval(3 * 86_400 + 60)), compareRange: nil, limit: 1).first?.playcount == 1)

            let card = ShareCards.topChart(entries: ranked, entity: .album, metric: .scrobbles, periodLabel: "P", fullListens: true)
            check("the share card says what it ranks by", card.measure.contains("full listens") && card.valueLabel == "Listens" && card.rows.first?.value == "5")

            let recipe = TopChartsPlaylistRecipe(entity: .album, rangeID: "last30", metric: .scrobbles, rowLimit: 25, fullListens: true)
            let back = (try? JSONEncoder().encode(recipe)).flatMap { try? JSONDecoder().decode(TopChartsPlaylistRecipe.self, from: $0) }
            let old = try? JSONDecoder().decode(TopChartsPlaylistRecipe.self, from: Data(#"{"entity":"\#(TopChartsEntity.album.rawValue)","rangeID":"last30","metric":"\#(TopChartsMetric.scrobbles.rawValue)","rowLimit":25}"#.utf8))
            check("a playlist from this chart keeps its ranking, and one saved before still opens as plays",
                  back == recipe && recipe.summary(periodLabel: "P").contains("by full listens") && old?.fullListens == nil && old?.summary(periodLabel: "P").contains("by plays") == true)

            HeadlessTask.finish(failures)
        }
    }

    @MainActor
    private static func snapshot(to folder: URL, container: ModelContainer) {
        Task { @MainActor in
            @MainActor func draw(_ view: some View, _ name: String, width: CGFloat, height: CGFloat, wait: Int, dark: Bool = true) async {
                let host = NSHostingView(rootView: view
                    .environment(LovedTracksStore()).environment(FlaggedTracksStore()).environment(LibraryGapBadgeStore()).environment(PopularityStore())
                    .environment(CustomIconStore()).environment(ArtistMapRouter()).environment(TagStore()).environment(TagWriteRunner()).environment(PendingSyncEventsStore())
                    .frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, dark ? .dark : .light).modelContainer(container))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                for _ in 0..<(wait * 4) { try? await Task.sleep(for: .milliseconds(250)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
                }
            }
            let settings = ChartDateSettings()
            for (width, dark) in [(1200, true), (1200, false), (620, true)] as [(CGFloat, Bool)] {
                await draw(TopChartsView(modelContainer: container, settings: settings, entity: .constant(.album), isActive: true, navigation: DetailNavigationCoordinator(origin: .topCharts)),
                           "charts-\(Int(width))-\(dark ? "dark" : "light")", width: width, height: 620, wait: width == 1200 && dark ? 12 : 5, dark: dark)
            }
            var sample = DetailSnapshots.sampleTurnover(cycles: 12)
            sample.fullListens = .init(artist: "Artist A", album: "Album Name", tracks: 11, listens: (0..<5).map { .init(start: Date().addingTimeInterval(Double($0 - 6) * 86_400), end: Date().addingTimeInterval(Double($0 - 6) * 86_400)) })
            await draw(VStack { AlbumTurnoverRow(turnover: sample, imageURL: nil) {}; AlbumTurnoverRow(turnover: DetailSnapshots.sampleTurnover(cycles: 1), imageURL: nil) {} }.padding(), "rows", width: 760, height: 200, wait: 1)
            for width in [1000, 560] as [CGFloat] {
                await draw(VStack(alignment: .leading, spacing: 14) {
                    AlbumTurnoversHeaderControls(sort: .constant(.fastest), fullListens: .constant(.never), candidateLimit: .constant(150), isLoading: false, onRefresh: {})
                    AlbumTurnoversStatus(visibleCount: 12, candidateLimit: 150, sort: .fastest, onlyCloseToTurnover: false, fullListens: .never, uncountableCount: 3, isLoading: false)
                    AlbumTurnoverTrackList(turnover: sample, imageURL: nil)
                }.padding(), "turnovers-\(Int(width))", width: width, height: 420, wait: 1)
            }
            for width in [1200, 700] as [CGFloat] {
                await draw(DetailSnapshots.albumCard(stats: DetailSnapshots.sampleStats(loved: false), turnover: .ready(sample)).padding(), "album-\(Int(width))", width: width, height: 460, wait: 1)
            }
            exit(0)
        }
    }

    @MainActor
    private static func runReal(container: ModelContainer) {
        Task { @MainActor in
            let plays = (try? await ScrobbleHistoryCache.shared.displaySnapshots(container: container)) ?? []
            let turnover = AlbumTurnoverEngine.loadSnapshot(context: ModelContext(container))
            let now = plays.last?.playedAt ?? Date()
            let failures = await Task.detached { () -> Int in
                var failures = 0
                let clock = ContinuousClock()
                var library = FullListenEngine.Library()
                let took = clock.measure { library = FullListenEngine.library(plays: plays, turnover: turnover) }
                print("FULLLISTEN plays=\(plays.count) albums=\(library.albums.count) listens=\(library.albums.reduce(0) { $0 + $1.count }) waiting=\(library.pending) in \(took)")

                // Another way: give every play its album, cut the history wherever the album changes or a pause is too long, and count within each piece.
                struct Key: Hashable { let artist, album, track: String; let at: Date }
                let groups = AlbumTurnoverEngine.filedGroups(plays, separateEditions: turnover.separateEditions)
                var owner: [Key: Int] = [:]
                var lists: [Int: [String: Int]] = [:]
                for (index, group) in groups.enumerated() {
                    for p in group.scrobbles { owner[Key(artist: p.artistName, album: p.albumName, track: p.trackName, at: p.playedAt)] = index }
                    if case .titles(let titles) = turnover.tracklist(for: group) {
                        let needed = Dictionary(titles.map(TextNormalization.normalizeTrackTitleFolded).filter { !$0.isEmpty }.map { ($0, 1) }, uniquingKeysWith: +)
                        if needed.count >= 4 { lists[index] = needed }
                    }
                }
                var recount: [Int: Int] = [:]
                var piece: [ScrobbleSnapshot] = [], pieceOwner: Int?
                func close() {
                    defer { piece = [] }
                    guard let pieceOwner, let needed = lists[pieceOwner], piece.count >= needed.count else { return }
                    let titles = Set(needed.keys)
                    var left = needed
                    for p in piece {
                        let title = TextNormalization.normalizeTrackTitleFolded(groups[pieceOwner].title(p.trackName, on: titles))
                        guard let n = left[title] else { continue }
                        left[title] = n == 1 ? nil : n - 1
                        if left.isEmpty { recount[pieceOwner, default: 0] += 1; left = needed }
                    }
                }
                for p in plays {
                    let mine = owner[Key(artist: p.artistName, album: p.albumName, track: p.trackName, at: p.playedAt)]
                    if mine != pieceOwner || (piece.last.map { p.playedAt.timeIntervalSince($0.playedAt) > 1_800 } ?? false) { close() }
                    pieceOwner = mine
                    piece.append(p)
                }
                close()
                func total(_ pairs: [(String, Int)]) -> [String: Int] { Dictionary(pairs, uniquingKeysWith: +) }
                let fast = total(library.albums.map { ("\($0.artist)\u{0}\($0.album)", $0.count) })
                let slow = total(recount.map { ("\(groups[$0.key].artist)\u{0}\(groups[$0.key].displayName)", $0.value) })
                let differing = Set(fast.keys).union(slow.keys).filter { fast[$0] != slow[$0] }
                print("FULLLISTEN recount albums=\(slow.count) listens=\(slow.values.reduce(0, +)) differing=\(differing.count)")
                for key in differing.sorted().prefix(5) { print("FULLLISTEN differs \(key.replacingOccurrences(of: "\u{0}", with: " | ")) \(fast[key] ?? 0) \(slow[key] ?? 0)") }
                if !differing.isEmpty { failures += 1 }

                // Without the rule that nothing else may come between (as the calendar used to count), for scale.
                var loose = 0
                for group in groups {
                    guard case .titles(let titles) = turnover.tracklist(for: group) else { continue }
                    loose += FullListenEngine.listens(of: group, tracklist: titles, history: .init([]))?.count ?? 0
                }
                print("FULLLISTEN ignoring other music in between: \(loose)")

                // Never more than the album's turnovers.
                var over = 0
                let history = FullListenEngine.History(plays)
                for group in groups {
                    if case .value(let t) = turnover.lookup(for: group), let full = t.withFullListens(of: group, history: history).fullListens, full.count > t.cyclesCompleted { over += 1 }
                }
                print("FULLLISTEN albums with more full listens than turnovers: \(over)")
                if over > 0 { failures += 1 }

                // Album Turnovers' menu: every finished album is in exactly one of with one, only in pieces, and can't be counted.
                var split = [0, 0, 0], finished = 0
                for group in groups {
                    guard case .value(let t) = turnover.lookup(for: group), t.cyclesCompleted > 0 else { continue }
                    finished += 1
                    let full = t.withFullListens(of: group, history: history)
                    if AlbumTurnoversView.FullListenFilter.atLeastOne.includes(full) { split[0] += 1 }
                    if AlbumTurnoversView.FullListenFilter.never.includes(full) { split[1] += 1 }
                    if AlbumTurnoversView.FullListenFilter.isUncountable(full) { split[2] += 1 }
                }
                print("FULLLISTEN menu finished=\(finished) with=\(split[0]) pieces=\(split[1]) uncountable=\(split[2])")
                if split.reduce(0, +) != finished { failures += 1 }

                // Query and the chart, against the same counts.
                var snapshots = QuerySnapshots(); snapshots.turnover = turnover
                var spec = QuerySpec(target: .album); spec.columns = [QueryFieldRef("fullListens")]
                let validated = try! spec.validate(against: .standard)
                var rows: [QueryRow] = []
                let queryTook = clock.measure { rows = QueryEngine.evaluate(validated, run: QueryRun(target: .album, asOf: now, scrobbles: plays, allTimeScrobbles: plays, snapshots: snapshots)).rows }
                var compared = 0, queryDiffers = 0
                for row in rows {
                    guard let mine = fast["\(row.entity.artist)\u{0}\(row.entity.name)"] else { continue }
                    compared += 1
                    if row.cells[validated.columns[0].cacheKey] != .value(.number(Double(mine))) { queryDiffers += 1 }
                }
                print("FULLLISTEN query compared=\(compared) differing=\(queryDiffers) in \(queryTook)")
                if queryDiffers > 0 { failures += 1 }
                let range = DateRange(from: .distantPast, to: .distantFuture)
                let chart = TopChartsEngine.rankFullListens(library.albums, range: range, compareRange: nil, limit: .max, includePeak: false)
                print("FULLLISTEN chart rows=\(chart.count) listens=\(chart.reduce(0) { $0 + $1.playcount })")
                if chart.reduce(0, { $0 + $1.playcount }) != fast.values.reduce(0, +) { failures += 1 }
                for e in chart.prefix(10) { print("FULLLISTEN top \(e.rank) | \(e.artist ?? "") | \(e.name) | \(e.playcount)") }
                let marked = CalendarEngine.buildIndex(scrobbles: plays, turnover: turnover).highlights.values.flatMap { $0 }.filter { $0.kind == .wholeAlbum }.count
                print("FULLLISTEN calendar days marked=\(marked)")
                return failures
            }.value
            exit(failures == 0 ? 0 : 1)
        }
    }
}
#endif
