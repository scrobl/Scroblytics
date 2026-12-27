#if DEBUG
import Foundation
import SwiftData

/// `SCROBLYTICS_PATTERN_CHECK=1`: the listening patterns on hand-built songs, at the edges of each rule, and that the song page and Query
/// agree. Made-up plays, on an empty scratch database.
enum PlayPatternChecks {
    private static let day = 86400.0
    private static let now = Date(timeIntervalSince1970: 1_750_000_000)

    /// A play this many days before "now".
    private static func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * day) }
    private static func stats(_ daysAgo: [Double]) -> PlayPatternStats? { PlayPatternStats(times: daysAgo.map(ago).sorted(), now: now) }
    /// `count` plays spread evenly from `from` to `to` days ago.
    private static func spread(_ count: Int, _ from: Double, _ to: Double) -> [Double] {
        count == 1 ? [from] : (0..<count).map { from + (to - from) * Double($0) / Double(count - 1) }
    }

    /// `SCROBLYTICS_PATTERN_REAL=1` (with `SCROBLYTICS_STORE_PATH` on a COPY of a real library and `SCROBLYTICS_OFFLINE=1`): prints each
    /// song's pattern and numbers, tab separated, to compare with an independent count; how the page's answer compares with Query's; and
    /// what the same rules make of a much lighter and a much heavier listener. The output holds the library's own names: never save it in
    /// the project.
    @MainActor
    static func runRealIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_PATTERN_REAL"] != nil else { return }
        HeadlessTask.run("pattern-real") {
            let plays = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            let asOf = plays.last?.playedAt ?? Date()
            func tally(_ stats: some Sequence<PlayPatternStats>) -> String {
                let counts = Dictionary(grouping: stats, by: { $0.pattern?.label ?? "none" }).mapValues(\.count)
                return counts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            }
            let started = Date()
            let all = PlayPatternEngine.stats(scrobbles: plays, now: asOf)
            print("TOTAL songs \(all.count) seconds \(String(format: "%.2f", Date().timeIntervalSince(started))): \(tally(all.values))")
            var needs = OverviewNeeds.everything
            var last: [String: [String]] = [:]
            for _ in 0..<2 {
                let began = Date()
                let cards = OverviewPatternCards.compute(needs: needs, scrobbles: plays, imageLookup: [:], lastShown: last, now: Date())
                print("CARDS seconds \(String(format: "%.2f", Date().timeIntervalSince(began))) none \(cards.unlabelled) " + OverviewPatternCards.order.map { "\($0.label) \(cards.counts[$0] ?? 0)" }.joined(separator: ", "))
                for pattern in OverviewPatternCards.order {
                    for song in cards.picks[pattern] ?? [] { print(["CARD", pattern.label, song.artist, song.track, song.album ?? "-", song.chip, song.note ?? "", song.imageURL == nil ? "no picture" : "picture"].joined(separator: "\t")) }
                }
                last = cards.picks.reduce(into: [:]) { $0[$1.key.rawValue] = $1.value.map(\.id) }
            }
            needs.cards = [.listeningPatterns]
            print("COUNTS ONLY picks \(OverviewPatternCards.compute(needs: needs, scrobbles: plays, imageLookup: [:], lastShown: [:], now: Date()).picks.count)")
            for (id, s) in all {
                print(["ROW", id.artist, id.name, s.pattern?.label ?? "", String(s.plays), String(s.peak.count), String(format: "%.4f", s.usualLevel), String(s.activeStretches), String(s.stretches), String(s.playsLastYear)].joined(separator: "\t"))
            }
            let sample = all.filter { $0.value.pattern != nil }.sorted { ($0.key.artist, $0.key.name) < ($1.key.artist, $1.key.name) }
            var differ = 0, tried = 0
            for item in stride(from: 0, to: sample.count, by: max(1, sample.count / 60)).map({ sample[$0] }) {
                tried += 1
                let page = await PlayPatternEngine.load(container: container, artist: item.key.artist, track: item.key.name, now: asOf)
                if page != item.value { differ += 1; print("PAGE DIFFERS\t\(item.key.artist)\t\(item.key.name)") }
            }
            print("PAGE tried \(tried) differ \(differ)")
            var random = SystemRandomNumberGenerator()
            let light = plays.filter { _ in Int.random(in: 0..<4, using: &random) == 0 }
            print("LIGHT \(light.count) plays: \(tally(PlayPatternEngine.stats(scrobbles: light, now: asOf).values))")
            let heavy = (plays + (0..<2).flatMap { _ in
                plays.map { ScrobbleSnapshot(artistName: $0.artistName, albumName: $0.albumName, trackName: $0.trackName, imageURL: nil, playedAt: min(asOf, $0.playedAt.addingTimeInterval(Double.random(in: 0...(30 * day), using: &random)))) }
            }).sorted { $0.playedAt < $1.playedAt }
            print("HEAVY \(heavy.count) plays: \(tally(PlayPatternEngine.stats(scrobbles: heavy, now: asOf).values))")
            exit(0)
        }
    }

    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_PATTERN_CHECK"] != nil else { return }
        HeadlessTask.run("pattern") {
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            func expect(_ label: String, _ daysAgo: [Double], _ pattern: PlayPattern?) {
                let s = stats(daysAgo)
                check(label, s != nil && s?.pattern == pattern, "\(s?.pattern?.label ?? "none") usual \(s?.usualLevel ?? -1) steadiness \(s?.steadiness ?? -1)")
            }

            // The busiest stretch, and that Fading Favorites still reads the same one.
            let peak = PeakWindow.find(in: [300, 150, 149, 148, 61, 60].map(ago), seconds: 90 * day)
            check("the busiest stretch has the most plays in under 90 days", peak == PeakWindow(count: 4, start: ago(150), end: ago(61)), "\(peak as Any)")
            check("plays exactly 90 days apart are not one stretch; a tie goes to the earlier", PeakWindow.find(in: [190, 100].map(ago), seconds: 90 * day) == PeakWindow(count: 1, start: ago(190), end: ago(190)))
            check("no plays, no stretch", PeakWindow.find(in: [], seconds: 90 * day) == nil && PlayPatternStats(times: [], now: now) == nil)

            let burst = spread(30, 1400, 1340)
            expect("a big burst long ago, then little: faded", burst + spread(8, 1200, 40), .faded)
            expect("a big burst and then nothing at all: faded", burst, .faded)
            expect("the same burst, still played well above a quiet year: not faded", burst + spread(8, 1200, 400) + spread(20, 350, 5), .steady)
            expect("evenly played for years: steady", spread(40, 1500, 10), .steady)
            expect("20 plays is a lot", spread(20, 1500, 10), .steady)
            expect("19 plays is not: in rotation", spread(19, 1500, 10), .inRotation)
            expect("five plays, years apart: in rotation", spread(5, 1500, 10), .inRotation)
            expect("came back often, but not heard for over a year: not in rotation", spread(9, 1500, 370), nil)
            expect("the same with one play within the year: in rotation", spread(9, 1500, 364), .inRotation)
            expect("four plays: no pattern", spread(4, 1500, 10), nil)
            expect("six plays in two days, never since: no pattern", spread(6, 1000, 998), nil)
            expect("known for years, then a peak in the last months: rediscovered", spread(4, 1500, 500) + spread(15, 200, 130) + spread(4, 80, 10), .rediscovered)
            expect("a peak right after the first play is not a rediscovery", spread(15, 1500, 1430) + spread(5, 1200, 400) + spread(12, 350, 100), .steady)
            expect("new, 12 plays lately: obsession", spread(12, 60, 2), .obsession)
            expect("new, past its height: new favorite", spread(20, 300, 240) + spread(3, 100, 10), .newFavorite)
            expect("new, 7 plays: too early", spread(7, 60, 2), nil)
            expect("an old song at its height now: obsession", spread(5, 1500, 200) + spread(14, 60, 2), .obsession)
            expect("one play today", [0], nil)
            check("plays after the moment asked about are ignored", PlayPatternStats(times: [ago(500), ago(10), ago(-5)], now: now)?.plays == 2)

            let faded = stats(burst + spread(8, 1200, 40))
            check("the shares add up", faded.map { abs($0.peakShare - 30.0 / 38) < 1e-9 && abs($0.usualLevel - 8.0 / ((1400.0 - 90) / 90) / 30) < 1e-9 } == true)
            check("every pattern explains itself", PlayPattern.allCases.allSatisfy { !(faded?.explanation(for: $0).isEmpty ?? true) && !$0.summary.isEmpty })
            var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
            func on(_ y: Int, _ m: Int) -> Date { utc.date(from: DateComponents(year: y, month: m, day: 15))! }
            let ranges = [PlayPatternStats.monthRange(on(2022, 9), on(2022, 9), calendar: utc), PlayPatternStats.monthRange(on(2022, 9), on(2022, 12), calendar: utc), PlayPatternStats.monthRange(on(2022, 12), on(2023, 2), calendar: utc)]
            check("a peak's months are said once where they can be", Set(ranges).count == 3 && !ranges[0].contains(" to ") && ranges[1].components(separatedBy: "2022").count == 2 && ranges[2].contains("2022") && ranges[2].contains("2023"), "\(ranges)")

            // Query and the page, over the same plays in a database.
            let songs: [(String, [Double])] = [("Faded", burst + spread(8, 1200, 40)), ("Steady", spread(40, 1500, 10)), ("Rotation", spread(9, 1500, 10)), ("New", spread(3, 50, 10))]
            let context = ModelContext(container)
            for (name, days) in songs {
                for d in days { context.insert(Scrobble(artistName: "Artist A", albumName: "Album", trackName: name, imageURL: nil, playedAt: ago(d), lastConfirmedAt: now)) }
            }
            try context.save()
            let plays = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            func query(_ change: (inout QuerySpec) -> Void) -> [String: QueryCell] {
                var spec = QuerySpec(target: .track)
                spec.columns = [QueryFieldRef("playPattern")]
                spec.asOf = now
                change(&spec)
                guard let validated = try? spec.validate(against: .standard) else { return [:] }
                let run = QueryRun(target: .track, asOf: now, scrobbles: spec.countedPlays(plays), allTimeScrobbles: plays)
                let result = QueryEngine.evaluate(validated, run: run)
                return Dictionary(uniqueKeysWithValues: result.rows.map { ($0.entity.id.name, $0.cells[validated.columns[0].cacheKey] ?? .missing) })
            }
            let cells = query { _ in }
            for (name, _) in songs {
                let page = await PlayPatternEngine.load(container: container, artist: "artist a", track: name.lowercased(), now: now)
                check("the page and Query agree on \(name)", cells[name] == (page?.pattern.map { .value(.text($0.label)) } ?? .missing) && page != nil, "\(cells[name] as Any)")
            }
            let recent = query { $0.period = QueryPeriod(from: ago(90), to: now) }
            check("the query's period doesn't change a pattern", recent["Faded"] == .value(.text("Peaked and faded")) && recent["Steady"] == .value(.text("Steady")), "\(recent)")
            check("a condition on the pattern keeps only those songs", Set(query { $0.groups = [[QueryCondition("playPattern", .textIs, [.text("Steady")])]] }.keys) == ["Steady"])

            // Overview's cards, over made-up songs of every pattern.
            var made: [ScrobbleSnapshot] = []
            func add(_ name: String, _ days: [Double]) { made += days.map { ScrobbleSnapshot(artistName: "Artist A", albumName: "Album", trackName: name, imageURL: nil, playedAt: ago($0)) } }
            for n in 0..<80 {
                add("Steady \(n)", spread(30, 1500, 20 + Double(n)))
                add("Faded \(n)", spread(10 + n, 1400, 1340))
            }
            for n in 0..<8 {
                add("Rotation \(n)", spread(9, 1500, 10 + Double(n) * 30))
                add("Back \(n)", spread(4, 1500, 500) + spread(15, 200 - Double(n), 130) + spread(4, 80, 10))
                add("New \(n)", spread(20, 300 - Double(n), 240) + spread(3, 100, 10))
            }
            add("Now 0", spread(12, 60, 2)); add("Now 1", spread(20, 60, 2)); add("Once", [5])
            made.sort { $0.playedAt < $1.playedAt }
            var layout = OverviewLayout.standard
            check("a standard page works out no patterns", !OverviewPatternCards.wanted(layout.needs))
            for i in layout.cards.indices { layout.cards[i].shown = layout.cards[i].id == "patternSteady" }
            let one = OverviewPatternCards.compute(needs: layout.needs, scrobbles: made, imageLookup: [:], lastShown: [:], now: now)
            check("one pattern's card on its own draws only that pattern", Set(one.picks.keys) == [.steady] && one.picks[.steady]?.count == 3)
            for i in layout.cards.indices { layout.cards[i].shown = true }
            func compute(_ last: [String: [String]] = [:]) -> OverviewPatternCards {
                OverviewPatternCards.compute(needs: layout.needs, scrobbles: made, imageLookup: [:], lastShown: last, now: now)
            }
            let all = compute()
            check("the counts are the songs of each pattern", all.counts == [.steady: 80, .faded: 80, .inRotation: 8, .rediscovered: 8, .newFavorite: 8, .obsession: 2] && all.unlabelled == 1, "\(all.counts) \(all.unlabelled)")
            check("a card lists each pattern once, and has a card of its own", Set(OverviewPatternCards.order) == Set(PlayPattern.allCases) && OverviewPatternCards.order.count == 6 && Set(layout.needs.patterns) == Set(PlayPattern.allCases))
            check("a group of two shows both, best first", all.picks[.obsession]?.map(\.track) == ["Now 1", "Now 0"], "\(all.picks[.obsession]?.map(\.track) ?? [])")
            check("every song on a card has that pattern and its album", all.picks.allSatisfy { p, songs in songs.allSatisfy { $0.stats.pattern == p && $0.album == "Album" } })
            func everySong(_ pattern: PlayPattern) -> [OverviewPatternSong] {
                OverviewPatternCards.ranked(PlayPatternEngine.stats(scrobbles: made, now: now).filter { $0.value.pattern == pattern }.map { OverviewPatternSong(artist: $0.key.artist, track: $0.key.name, stats: $0.value, chip: "") }, pattern: pattern, now: now)
            }
            check("steady songs come most overdue first, faded ones biggest peak first, the others newest first",
                  everySong(.steady).first?.track == "Steady 79" && everySong(.steady).last?.track == "Steady 0" && everySong(.faded).first?.track == "Faded 79"
                  && everySong(.inRotation).first?.track == "Rotation 7" && everySong(.newFavorite).first?.track == "New 7" && everySong(.rediscovered).first?.track == "Back 7")
            let steadySongs = everySong(.steady)
            let pool = OverviewPatternCards.pool(steadySongs)
            check("a card draws from the top half of its group, from at least 30 songs and at most 150",
                  pool.count == 40 && pool.first == steadySongs.first && OverviewPatternCards.pool(Array(steadySongs.prefix(10))).count == 10 && OverviewPatternCards.pool(Array(repeating: steadySongs[0], count: 1000)).count == 150)
            var random = SystemRandomNumberGenerator()
            var last: Set<String> = [], tally: [String: Int] = [:], repeated = false, ordered = true
            for _ in 0..<3000 {
                let drawn = OverviewPatternCards.draw(from: pool, avoiding: last, using: &random)
                repeated = repeated || drawn.contains { last.contains($0.id) }
                ordered = ordered && drawn.count == 3 && drawn.compactMap { pool.firstIndex(of: $0) } == drawn.compactMap { pool.firstIndex(of: $0) }.sorted()
                last = Set(drawn.map(\.id))
                for song in drawn { tally[song.id, default: 0] += 1 }
            }
            let top = pool.prefix(10).reduce(0) { $0 + (tally[$1.id] ?? 0) }, bottom = pool.suffix(10).reduce(0) { $0 + (tally[$1.id] ?? 0) }
            check("no song comes up twice in a row, and each draw keeps the order", !repeated && ordered)
            check("every song of the pool gets its turn, the first ones more often", tally.count == pool.count && Double(top) / Double(bottom) > 1.5 && Double(top) / Double(bottom) < 3.5, "\(tally.count) \(top) \(bottom)")
            let few = Array(pool.prefix(4))
            check("with too few others left, the last ones may come up again", OverviewPatternCards.draw(from: few, avoiding: Set(few.prefix(3).map(\.id)), using: &random).count == 3 && OverviewPatternCards.draw(from: [], avoiding: [], using: &random).isEmpty)
            let again = compute(all.picks.reduce(into: [:]) { $0[$1.key.rawValue] = $1.value.map(\.id) })
            check("the page's next load shows other songs", Set(again.picks[.steady]?.map(\.id) ?? []).isDisjoint(with: all.picks[.steady]?.map(\.id) ?? []) && Set(again.picks[.newFavorite]?.map(\.id) ?? []).isDisjoint(with: all.picks[.newFavorite]?.map(\.id) ?? []))
            let suite = "pattern-check-\(UUID().uuidString)"
            if let defaults = UserDefaults(suiteName: suite) {
                OverviewPatternCards.saveLastShown(all.picks, defaults: defaults)
                OverviewPatternCards.saveLastShown([.steady: again.picks[.steady] ?? []], defaults: defaults)
                let saved = OverviewPatternCards.loadLastShown(defaults: defaults)
                check("what was shown is remembered per pattern", saved["Steady"] == again.picks[.steady]?.map(\.id) && saved["Peaked and faded"] == all.picks[.faded]?.map(\.id))
                defaults.removePersistentDomain(forName: suite)
            }
            check("waits and gaps are said in plain words",
                  [0.5, 1, 13, 14, 59, 61, 800].map { OverviewPatternCards.ago(days: $0) } == ["Today", "1 day ago", "13 days ago", "2 weeks ago", "8 weeks ago", "2 months ago", "26 months ago"]
                  && [0.2, 3, 7.4, 11, 22, 46, 90].map { OverviewPatternCards.every(days: $0) } == ["every day", "every 3 days", "every 7 days", "every 2 weeks", "every 3 weeks", "every 2 months", "every 3 months"],
                  "\([0.5, 1, 13, 14, 59, 61, 800].map { OverviewPatternCards.ago(days: $0) }) \([0.2, 3, 7.4, 11, 22, 46, 90].map { OverviewPatternCards.every(days: $0) })")
            for pattern in PlayPattern.allCases.map(Optional.some) + [nil] {
                var spec = OverviewPatternCards.querySpec(pattern)
                spec.asOf = now
                let rows = (try? spec.validate(against: .standard)).map { QueryEngine.evaluate($0, run: QueryRun(target: .track, asOf: now, scrobbles: made, allTimeScrobbles: made)).rows } ?? []
                let expected = pattern.map { all.counts[$0] ?? 0 } ?? all.counts.values.reduce(0, +)
                // Steady and In rotation open longest unheard first; with even gaps that is the card's order too.
                let firstMatches = pattern.map { everySong($0).first?.track == rows.first?.entity.id.name } ?? true
                check("a click on \(pattern?.label ?? "the card's title") opens exactly those songs, the card's first one first", rows.count == expected && firstMatches, "\(rows.count) of \(expected), \(rows.first?.entity.id.name ?? "none")")
            }
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
#endif
