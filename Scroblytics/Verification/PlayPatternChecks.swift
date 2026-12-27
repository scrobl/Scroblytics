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
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
#endif
