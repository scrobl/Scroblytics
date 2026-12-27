#if DEBUG
import AppKit
import SwiftData
import SwiftUI

/// `SCROBLYTICS_SIDEBYSIDE_CHECK=1`: the comparison tool's counts, lines, lead changes and choices. Made-up names, on an empty scratch database.
enum SideBySideChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_SIDEBYSIDE_PICTURES"] { pictures(into: folder); return }
        if ProcessInfo.processInfo.environment["SCROBLYTICS_SIDEBYSIDE_REAL"] != nil { runReal(container: container); return }
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_SIDEBYSIDE_CHECK"] != nil else { return }
        HeadlessTask.run("sidebyside") {
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            typealias S = SideBySide
            let calendar = AppCalendars.listening
            func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
            func play(_ artist: String, _ album: String, _ track: String, _ at: Date) -> ScrobbleSnapshot { ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: at) }
            func run(_ artist: String, _ n: Int, from: Date, every hours: Double, album: String = "Album One", track: String = "Song One") -> [ScrobbleSnapshot] {
                (0..<n).map { play(artist, album, track, from.addingTimeInterval(Double($0) * hours * 3600)) }
            }
            func item(_ artist: String, _ slot: Int = 0) -> S.Item { S.Item(kind: .artist, artist: artist, name: artist, slot: slot) }
            func sorted(_ plays: [ScrobbleSnapshot]) -> [ScrobbleSnapshot] { plays.sorted { $0.playedAt < $1.playedAt } }

            // Artist A: 120 plays, one a day from Jan 10, 2024. Artist B: 150 plays, two a day from Mar 1. Artist C: 3 plays in June.
            let now = day(2024, 7, 20)
            let history = sorted(run("Artist A", 120, from: day(2024, 1, 10), every: 24) + run("Artist B", 150, from: day(2024, 3, 1), every: 12)
                + [day(2024, 6, 2), day(2024, 6, 3), day(2024, 7, 4)].map { play("Artist C", "Album Two", "Song Two", $0) })
            guard let made = S.compare([item("artist a"), item("Artist B", 1), item("Artist C", 2), item("Nobody", 3)], history: history, now: now), made.series.count == 3 else {
                check("the comparison is made", false); HeadlessTask.finish(failures)
            }
            let (a, b, c) = (made.series[0], made.series[1], made.series[2])
            check("each line has the item's plays, whatever the capitals; one never played is named apart", [a, b, c].map(\.times.count) == [120, 150, 3] && made.missing.map(\.name) == ["Nobody"])
            let holdsEveryPlay = made.series.allSatisfy { (one: S.Series) -> Bool in
                let total: Int = one.months.reduce(0, +)
                return one.months.count == 7 && total == one.times.count
            }
            check("months run from the first month of the history to now, and hold every play", made.monthStarts.count == 7 && holdsEveryPlay)
            check("a play is in the month it was made", a.months == [22, 29, 31, 30, 8, 0, 0] && c.months == [0, 0, 0, 0, 0, 2, 1], "\(a.months) \(c.months)")
            check("first and busiest months", b.firstMonth == 2 && a.busiestMonth == 2 && c.busiestMonth == 5)
            check("milestones are dated by the play that reached them", a.milestones == [S.Milestone(plays: 100, date: day(2024, 1, 10).addingTimeInterval(99 * 86400))] && c.milestones.isEmpty)
            check("the running total counts plays up to and including the moment", a.total(at: day(2024, 1, 10)) == 1 && a.total(at: day(2024, 1, 10, 11)) == 0 && a.total(at: now) == 120)
            let old = S.compare([item("Artist A")], history: history, now: day(2025, 2, 1))?.series.first
            check("last 12 months counts back a year from now", a.playsLastYear == 120 && old?.playsLastYear == 97, "\(old?.playsLastYear ?? -1)")

            // Averages.
            check("exact months start at the first play and keep the month under way", S.monthly(b, in: made, smoothing: .none).map(\.month) == [2, 3, 4, 5, 6])
            let three = S.monthly(a, in: made, smoothing: .three)
            check("an average uses whole months only: not the first, begun part-way, nor the one under way", made.firstWholeMonth == 1 && three.map(\.month) == [3, 4, 5], "\(three)")
            check("…and is the mean of its months", three.map(\.plays) == [30, 23, Double(38) / 3])
            check("months before an item's first play count as none", S.monthly(c, in: made, smoothing: .three) == [S.MonthPoint(month: 5, plays: Double(2) / 3)])
            check("too short a history gives no average line", S.monthly(a, in: made, smoothing: .twelve).isEmpty)
            let whole = S.compare([item("Artist A")], history: run("Artist A", 100, from: day(2024, 1, 1, 9), every: 24), now: now)
            check("a history begun on the 1st has a whole first month", whole?.firstWholeMonth == 0)

            // Who passed whom.
            let passes = S.leadChanges(made.series)
            check("the last lead change of each pair, once", passes.count == 1 && passes.first?.leader.name == "Artist B" && passes.first?.passed.name == "artist a", "\(passes)")
            if let pass = passes.first {
                let before = pass.date.addingTimeInterval(-1)
                check("…on the very play that did it", b.total(at: pass.date) == a.total(at: pass.date) + 1 && b.total(at: before) <= a.total(at: before))
            }
            let opening = S.compare([item("Artist A"), item("Artist B")], history: sorted(run("Artist A", 1, from: day(2024, 1, 1), every: 1) + run("Artist B", 200, from: day(2024, 1, 2), every: 5) + run("Artist A", 100, from: day(2024, 1, 3), every: 24)), now: now)
            check("a lead that changed only in the opening plays isn't mentioned", opening.map { S.leadChanges($0.series).isEmpty } == true)
            let level = S.compare([item("Artist A"), item("Artist B")], history: sorted(run("Artist A", 20, from: day(2024, 1, 1), every: 24) + run("Artist B", 20, from: day(2024, 2, 1), every: 24)), now: now)
            check("drawing level is not passing", level.map { S.leadChanges($0.series).isEmpty } == true)

            // Pace, and who is catching whom. Plays in each of 14 whole months, then the month under way.
            func monthly(_ artist: String, _ counts: [Int]) -> [ScrobbleSnapshot] {
                counts.enumerated().flatMap { index, n in run(artist, n, from: day(2023 + index / 12, index % 12 + 1, 1, 0), every: 1) }
            }
            func race(_ a: [Int], _ b: [Int]) -> S.Comparison {
                S.compare([item("Artist A"), item("Artist B", 1)], history: sorted(monthly("Artist A", a) + monthly("Artist B", b)), now: day(2024, 3, 20))!
            }
            let year = [Int](repeating: 10, count: 11)
            let chase = race([Int](repeating: 20, count: 8) + [10, 10, 10, 10, 10, 10, 40], year + [30, 30, 30, 0])
            let (ahead, behind) = (S.pace(chase.series[0], in: chase), S.pace(chase.series[1], in: chase))
            check("pace is the last 3 whole months against the 3 before, without the month under way", ahead == S.Pace(now: 10, before: 10) && behind == S.Pace(now: 30, before: 10), "\(String(describing: ahead)) \(String(describing: behind))")
            check("…and says which way it went", ahead?.changeText == "same as before" && behind?.changeText == "up from 10" && S.Pace(now: 1.32, before: 2).changeText == "down from 2" && S.Pace(now: 41.6, before: 42.3).changeText == "same as before")
            func paceOfA(on now: Date) -> S.Pace? { S.compare([item("Artist A")], history: history, now: now).flatMap { S.pace($0.series[0], in: $0) } }
            check("a history of under 3 whole months has no pace, and under 6 nothing to compare with", paceOfA(on: day(2024, 4, 2)) == nil && paceOfA(on: day(2024, 5, 20)) == S.Pace(now: 30, before: nil), "\(String(describing: paceOfA(on: day(2024, 5, 20))))")
            let steady = race([Int](repeating: 20, count: 2) + [Int](repeating: 10, count: 12) + [0], [0, 0] + [Int](repeating: 12, count: 9) + [20, 20, 20, 0])
            let caught = S.catchUps(steady)
            // A: 160 plays. B: 168, already ahead.
            check("one already ahead isn't catching up", caught.isEmpty, "\(caught)")
            let trailing = race([80, 20] + [Int](repeating: 10, count: 12) + [0], [0, 0] + [Int](repeating: 12, count: 9) + [20, 20, 20, 0])
            let chased = S.catchUps(trailing)
            // A 220, B 168: 52 behind. B gains 10 a month over 3 months and 4 over 12: the slower counts, 53 / 4 = 13.25 months, over a year.
            check("more than a year away is left out", chased.isEmpty, "\(chased)")
            let near = S.catchUps(race([60, 0] + [Int](repeating: 10, count: 12) + [0], [0, 0] + [Int](repeating: 12, count: 9) + [20, 20, 20, 0]))
            // A 180, B 168: 12 behind, 13 / 4 = 3.25 months.
            check("the slower of the two gains sets the date", near.count == 1 && near[0].chaser.name == "Artist B" && near[0].behind == 12 && abs(near[0].gain - 4) < 0.001 && abs(near[0].date.timeIntervalSince(day(2024, 3, 20)) / 86400 - 3.25 * 30.44) < 0.01, "\(near)")
            check("a burst after a quieter year isn't catching up", S.catchUps(race([Int](repeating: 20, count: 14) + [0], [Int](repeating: 15, count: 11) + [30, 30, 30, 0])).isEmpty)
            check("a gain of two plays in three months isn't either", S.catchUps(race([5] + [Int](repeating: 1, count: 13) + [0], [0] + [Int](repeating: 1, count: 1) + [Int](repeating: 2, count: 9) + [2, 2, 1, 0])).isEmpty)

            // Swaps. Each number is a month's plays; the last month is under way.
            let rising = [10, 10, 10, 10, 10, 10, 20, 30, 40, 40, 40, 40, 40, 0], falling = [40, 40, 40, 40, 40, 40, 30, 20, 10, 10, 10, 10, 10, 0]
            let crossing = race(rising, falling), crossed = S.mostSwaps(crossing)
            let one = crossed?.swaps.first
            check("one rising while the other falls is a swap, named the right way round", crossed?.swaps.count == 1 && one?.riser.name == "Artist A" && one?.faller.name == "Artist B", "\(String(describing: crossed))")
            check("…over the months the averages moved, with the averages at each end", one?.from == 5 && one?.through == 10 && one?.rose == 10...40 && one?.fell == 10...40, "\(String(describing: one))")
            let there = [10, 10, 10, 20, 30, 40, 40, 40, 40, 30, 20, 10, 10, 10]
            check("…and back again is a second swap", S.mostSwaps(race(there + [0], there.map { 50 - $0 } + [0]))?.swaps.map(\.riser.name) == ["Artist A", "Artist B"])
            check("rising together, or one steady, is not a swap", S.mostSwaps(race(rising, rising)) == nil && S.mostSwaps(race(rising, [Int](repeating: 20, count: 14))) == nil)
            // One climbs from month 4 to 8, the other drops from month 8: they share only the tail of one and the start of the other.
            let brushing = S.mostSwaps(race([40, 40, 40, 40, 60, 80, 100, 100, 100, 104, 104, 104, 104, 0], [100, 100, 100, 100, 100, 100, 100, 96, 70, 40, 40, 40, 40, 0]))
            check("two turns that only brush past each other are not a swap", brushing == nil, "\(String(describing: brushing))")
            check("in every swap both changed by at least a quarter within the stretch", (S.mostSwaps(race(there + [0], there.map { 50 - $0 } + [0]))?.swaps ?? []).allSatisfy { $0.rose.lowerBound <= 0.75 * $0.rose.upperBound && $0.fell.lowerBound <= 0.75 * $0.fell.upperBound })
            check("wobbles are not swaps", S.mostSwaps(race([20, 22, 20, 22, 20, 22, 20, 22, 20, 22, 20, 22, 0], [22, 20, 22, 20, 22, 20, 22, 20, 22, 20, 22, 20, 0])) == nil)
            let evenly = [Int](repeating: 20, count: 14)
            check("the month under way never makes a swap", S.mostSwaps(race(evenly + [90], evenly + [0])) == nil && S.mostSwaps(race([Int](evenly.dropLast()) + [90, 0], [Int](evenly.dropLast()) + [0, 0])) != nil)
            let trio = S.compare([item("Artist A"), item("Artist B", 1), item("Artist C", 2)], history: sorted(monthly("Artist A", rising) + monthly("Artist B", falling) + monthly("Artist C", [Int](repeating: 20, count: 14))), now: day(2024, 2, 20))!
            check("with more than two, it is the pair that swapped most, or none for one that never did", S.mostSwaps(trio)?.ids == [trio.series[0].id, trio.series[1].id] && S.mostSwaps(trio, focus: trio.series[2].id) == nil && S.mostSwaps(trio, focus: trio.series[1].id) != nil)
            let tinted = S.monthsPlot(trio, alignment: .date, smoothing: .three, swaps: S.mostSwaps(trio))
            check("a swap is tinted in the riser's colour, inside the chart", tinted.bands == [.init(from: 5, through: 10, slot: 0)] && tinted.domain.contains(5) && tinted.domain.contains(10), "\(tinted.bands)")
            check("…only by date, and only in the rows of the two", S.monthsPlot(trio, alignment: .firstPlay, smoothing: .three, swaps: S.mostSwaps(trio)).bands.isEmpty
                && S.monthsPlot(trio, alignment: .date, smoothing: .three, only: trio.series[2].id, bars: true, swaps: S.mostSwaps(trio)).bands.isEmpty && S.monthsPlot(trio, alignment: .date, smoothing: .three, only: trio.series[1].id, bars: true, swaps: S.mostSwaps(trio)).bands.count == 1)
            check("…and cut short where a longer average starts later", S.monthsPlot(trio, alignment: .date, smoothing: .six, swaps: S.mostSwaps(trio)).bands.allSatisfy { $0.from >= 5 && $0.through <= 12 && $0.from < $0.through })
            check("pointing at a swap says who was rising", S.monthsReading(trio, alignment: .date, smoothing: .three, swaps: S.mostSwaps(trio), x: 7)?.notes.contains("Artist A rising, Artist B falling") == true && S.monthsReading(trio, alignment: .date, smoothing: .three, swaps: S.mostSwaps(trio), x: 12)?.notes.contains { $0.contains("rising") } == false)
            check("the biggest swap is put in words", crossed?.text(months: crossing.monthStarts) == "Artist A and Artist B swapped once. From Jun 2023 to Nov 2023, Artist A rose from 10 to 40 a month while Artist B fell from 40 to 10.", crossed?.text(months: crossing.monthStarts) ?? "")
            var switched = SideBySideView.Options()
            switched.highlightsSwaps = true
            let byDate = switched.alignment
            let kept = try? JSONDecoder().decode(SideBySideView.Options.self, from: JSONEncoder().encode(switched))
            switched.alignment = .firstPlay
            check("highlighting swaps goes by date, is remembered, and ends with Since first play", byDate == .date && kept?.highlightsSwaps == true && kept?.alignment == .date && !switched.highlightsSwaps && !SideBySideView.Options().highlightsSwaps)

            // Charts.
            let totals = S.totalsPlot(made, alignment: .date), aged = S.totalsPlot(made, alignment: .firstPlay)
            check("a running total ends at the item's plays, whichever way it is lined up", [totals, aged].allSatisfy { plot in zip(plot.lines, made.series).allSatisfy { $0.points.last?.y == Double($1.times.count) } })
            check("since first play, every line starts at zero days", aged.lines.allSatisfy { $0.points.first?.x == 0 } && aged.domain.lowerBound == 0)
            check("lines and dots stay inside the chart", [totals, aged].allSatisfy { plot in plot.lines.allSatisfy { ($0.points + $0.marks).allSatisfy { plot.domain.contains($0.x) && $0.y <= plot.highest } } })
            check("a milestone's dot sits on its play", totals.lines[0].marks == [.init(x: a.milestones[0].date.timeIntervalSinceReferenceDate, y: 100)])
            for alignment in S.Alignment.allCases {
                for smoothing in [S.Smoothing.none, .three] {
                    let plot = S.monthsPlot(made, alignment: alignment, smoothing: smoothing), row = S.monthsPlot(made, alignment: alignment, smoothing: smoothing, only: c.id, bars: true)
                    check("\(alignment.label), \(smoothing.label): a row of its own shares the scale and the stretch of time", row.top == plot.top && row.lines.count == 1 && row.domain.lowerBound + 0.5 == plot.domain.lowerBound && row.domain.upperBound - 0.5 == plot.domain.upperBound)
                    check("…and labels are in order, inside the chart", !plot.ticks.isEmpty && plot.ticks.allSatisfy { plot.domain.contains($0.x) } && plot.ticks.map(\.x) == Array(Set(plot.ticks.map(\.x))).sorted())
                }
            }
            let long = S.dateTicks(from: day(2021, 3, 21), to: day(2026, 12, 26), calendar: calendar)
            check("a long history is labelled by year", long.map(\.label) == ["2022", "2023", "2024", "2025", "2026"], "\(long.map(\.label))")
            check("a very long one is thinned out", S.dateTicks(from: day(2003, 1, 1), to: day(2026, 12, 26), calendar: calendar).count <= 10)
            check("ages are labelled in years, months or days", S.ageTicks(days: 800).map(\.label) == ["First play", "1 year", "2 years"] && S.ageTicks(days: 100).last?.label == "3 months" && S.ageTicks(days: 5).last?.label == "5 days")
            let reading = S.totalsReading(made, alignment: .date, x: a.milestones[0].date.timeIntervalSinceReferenceDate, tolerance: 3600)
            check("pointing at the chart gives exact totals, highest first, and the milestone there", reading?.rows.map(\.value) == [S.count(in: b.times, through: a.milestones[0].date), 100].sorted(by: >).map { $0.formatted() } && reading?.notes.count == 1, "\(String(describing: reading))")
            check("…and nothing before the first play", S.totalsReading(made, alignment: .date, x: day(2023, 12, 1).timeIntervalSinceReferenceDate, tolerance: 1) == nil)
            check("the month under way says so", S.monthsReading(made, alignment: .date, smoothing: .none, x: 6)?.title.hasSuffix("so far") == true && S.monthsReading(made, alignment: .date, smoothing: .none, x: 5)?.title.hasSuffix("so far") == false)
            check("an average names the months it covers", S.monthsReading(made, alignment: .date, smoothing: .three, x: 3)?.title == "\(S.monthText(made.monthStarts[1])) to \(S.monthText(made.monthStarts[3]))")
            check("only items known from the start of the history are noted", S.knownFromTheStart(made).map(\.name) == ["artist a"])
            check("names at the ends of lines are moved apart and kept inside", SideBySideChart.spread([10, 12, 95, 99], gap: 16, within: 0...100) == [10, 26, 84, 100])

            // The full library.
            let every = made.library
            check("the full library is every play, once each, and isn't one of the items", every?.times == history.map(\.playedAt) && every?.months.reduce(0, +) == history.count && made.series.count == 3 && !passes.contains { $0.leader.id == every?.id || $0.passed.id == every?.id })
            let without = S.monthsPlot(made, alignment: .date, smoothing: .none), withLibrary = S.monthsPlot(made, alignment: .date, smoothing: .none, library: true)
            check("its line leaves the scale, the dates and the other lines as they were", without.library == nil && withLibrary.top == without.top && withLibrary.domain == without.domain && withLibrary.lines.map(\.points) == without.lines.map(\.points))
            for smoothing in [S.Smoothing.none, .three] {
                let plot = S.monthsPlot(made, alignment: .date, smoothing: smoothing, library: true), real = every.map { S.monthly($0, in: made, smoothing: smoothing).map(\.plays) } ?? []
                let line = plot.library, divisor = Double(line?.divisor ?? 0), top = plot.top ?? 0
                check("\(smoothing.label): it is the real figures over one whole number, the smallest that fits", line?.points.map { ($0.y * divisor * 1000).rounded() } == real.map { ($0 * 1000).rounded() } && (real.max() ?? 0) / divisor <= top + 1e-6 && (divisor == 1 || (real.max() ?? 0) / (divisor - 1) > top))
                check("…and the same in a row of its own", S.monthsPlot(made, alignment: .date, smoothing: smoothing, only: c.id, bars: true, library: true).library?.divisor == line?.divisor)
            }
            let alone = S.compare([item("Artist A")], history: run("Artist A", 100, from: day(2024, 1, 1, 9), every: 24), now: now)!
            check("one that fits is drawn at its real height", S.totalsPlot(alone, alignment: .date, library: true).library?.divisor == 1 && S.monthsPlot(alone, alignment: .date, smoothing: .three, library: true).library?.divisor == 1)
            let late = S.compare([item("Artist C")], history: history, now: now)!, lateTotals = S.totalsPlot(late, alignment: .date, library: true)
            let playedByThen = S.count(in: history.map(\.playedAt), through: day(2024, 6, 2)), lateEnds = [lateTotals.library?.points.first?.y, lateTotals.library?.points.last?.y].map { Int((($0 ?? 0) * Double(lateTotals.library?.divisor ?? 0)).rounded()) }
            check("a running total starts with what had been played by then, and ends at every play", lateEnds == [playedByThen, history.count] && lateTotals.library?.points.allSatisfy { lateTotals.domain.contains($0.x) } == true, "\(lateEnds)")
            check("since first play has no full library", S.totalsPlot(made, alignment: .firstPlay, library: true).library == nil && S.monthsPlot(made, alignment: .firstPlay, smoothing: .none, library: true).library == nil)
            let pointed = S.monthsReading(made, alignment: .date, smoothing: .none, library: true, x: 2)?.rows, pointedTotal = S.totalsReading(made, alignment: .date, library: true, x: now.timeIntervalSinceReferenceDate, tolerance: 1)?.rows
            check("pointing at the chart gives its real figure, last", pointed?.last?.name == S.libraryName && pointed?.last?.value == every?.months[2].formatted() && pointedTotal?.last?.value == history.count.formatted() && pointedTotal?.count == 4, "\(String(describing: pointed))")
            var full = SideBySideView.Options()
            full.showsLibrary = true
            let fullByDate = full.alignment, fullKept = try? JSONDecoder().decode(SideBySideView.Options.self, from: JSONEncoder().encode(full)), fullNote = S.notes(made, options: full, focus: nil).first
            check("the note under the chart says how much smaller it is", S.libraryLine(made, options: full).map { fullNote?.contains("1/\($0.divisor) of its height") == true } == true, fullNote ?? "")
            full.alignment = .firstPlay
            check("the full library goes by date, is remembered, starts off, and ends with Since first play", fullByDate == .date && fullKept?.showsLibrary == true && fullKept?.alignment == .date && !full.showsLibrary && !SideBySideView.Options().showsLibrary && S.libraryLine(made, options: full) == nil)

            // Months won. By date A has 22, 29, 31, 30, 8, 0 whole months of plays, B 0, 0, 62, 60, 28, 0, C 2 in June.
            let won = S.score(made, alignment: .date)
            check("each whole month goes to the one played most, and the one under way isn't counted", won?.cells.map(\.column) == [0, 1, 2, 3, 4, 5] && won?.cells.map(\.winner) == [a.id, a.id, b.id, b.id, b.id, c.id], "\(won?.cells ?? [])")
            check("…and the score is their count, part-way too", won.map { score in [a, b, c].map { score.wins($0.id) } == [2, 3, 1] && score.ties() == 0 && score.wins(b.id, through: 3) == 2 && score.wins(b.id, through: 3.5) == 2 } == true)
            let wonByAge = S.score(made, alignment: .firstPlay)
            // Since first play: A 22, 29, 31, 30, 8, 0; B 62, 60, 28, 0 (from March); C 2 (from June), all in whole months.
            check("since first play, months are compared by age, while at least two got that far", wonByAge?.cells.map(\.column) == [0, 1, 2, 3] && wonByAge?.cells.map(\.winner) == [b.id, b.id, a.id, a.id], "\(wonByAge?.cells ?? [])")
            let evenRace = S.compare([item("Artist A"), item("Artist B", 1)], history: sorted(monthly("Artist A", [5, 0, 3, 1]) + monthly("Artist B", [5, 0, 2, 9])), now: day(2023, 4, 20))!, evenScore = S.score(evenRace, alignment: .date)
            check("a month played equally is a tie, and one with no plays is nobody's", evenScore?.cells == [.init(column: 0, winner: nil, plays: 5), .init(column: 2, winner: evenRace.series[0].id, plays: 3)], "\(evenScore?.cells ?? [])")
            check("one item has nobody to beat", S.score(alone, alignment: .date) == nil && S.monthsPlot(alone, alignment: .date, smoothing: .none).ribbon == nil)
            let strip = S.monthsPlot(made, alignment: .date, smoothing: .none), averaged = S.monthsPlot(made, alignment: .date, smoothing: .three)
            check("the strip joins neighbouring months won by the same one, inside the chart", strip.ribbon?.map(\.id) == [a.id, b.id, c.id] && strip.ribbon?.map(\.from) == [0, 1.5, 4.5] && strip.ribbon?.map(\.through) == [1.5, 4.5, 5.5], "\(strip.ribbon ?? [])")
            check("…is cut where an average starts, with the same winners", averaged.ribbon?.allSatisfy { averaged.domain.contains($0.from) && averaged.domain.contains($0.through) } == true && averaged.ribbon?.map(\.id) == [b.id, c.id], "\(averaged.ribbon ?? [])")
            check("…and in rows shows only that row's months", S.monthsPlot(made, alignment: .date, smoothing: .none, only: b.id, bars: true).ribbon?.map(\.id) == [b.id])
            check("pointing at a month says who won it", S.monthsReading(made, alignment: .date, smoothing: .three, x: 3)?.notes == ["Artist B won Apr 2024 with 60 plays"], "\(S.monthsReading(made, alignment: .date, smoothing: .three, x: 3)?.notes ?? [])")

            // The replay.
            let changes = S.totalsLeads(made, alignment: .date, plot: totals), agedChanges = S.totalsLeads(made, alignment: .firstPlay, plot: aged)
            check("a replay calls out a new leader on the play that did it", changes.map(\.id) == [b.id] && passes.first.map { abs(changes[0].x - $0.date.timeIntervalSinceReferenceDate) < 1 } == true, "\(changes)")
            check("…but not the one that starts out ahead", agedChanges.isEmpty, "\(agedChanges)")
            func plotted(_ lines: [[Double]]) -> SideBySideChart.Plot {
                .init(lines: lines.enumerated().map { index, ys in .init(id: "\(index)", name: "\(index)", slot: index, points: ys.enumerated().map { .init(x: Double($0), y: $1) }) }, domain: 0...20, ticks: [])
            }
            let flat = [Double](repeating: 10, count: 21)
            let blip = plotted([flat, (0...20).map { $0 == 5 ? 10.2 : 9 }]), late1 = plotted([flat, (0...20).map { Double($0) }]), ended = plotted([Array(flat.prefix(8)), flat.map { $0 - 5 }])
            check("a brief touch of the top isn't called out, a lasting one is, and outliving the leader isn't", S.leads(blip).isEmpty && S.leads(late1).map(\.id) == ["1"] && abs((S.leads(late1).first?.x ?? 0) - 10) < 0.2 && S.leads(ended).isEmpty, "\(S.leads(blip)) \(S.leads(late1)) \(S.leads(ended))")
            check("a line's height is read between its points, and not beyond its ends", late1.lines[1].height(at: 7.25) == 7.25 && late1.lines[1].height(at: 20) == 20 && ended.lines[0].height(at: 8) == nil)
            let begun = Date(timeIntervalSince1970: 1000), gliding = SideBySideReplay(start: begun), stepped = SideBySideReplay(start: begun, isStepped: true)
            check("a replay runs from the first moment to the last, in steps when less motion is asked for", gliding.progress(at: begun) == 0 && gliding.progress(at: begun.addingTimeInterval(SideBySideReplay.seconds / 2)) == 0.5 && SideBySideReplay.x(1.2, in: 0...20) == 20
                && Set((0..<100).map { stepped.progress(at: begun.addingTimeInterval(Double($0) / 100 * SideBySideReplay.seconds)) }).count == 12)
            check("its date is short", S.whenText(2, made, showing: .months, alignment: .date) == "Mar 2024" && S.whenText(now.timeIntervalSinceReferenceDate, made, showing: .total, alignment: .date) == "Jul 2024" && S.whenText(14, made, showing: .months, alignment: .firstPlay) == "year 2, month 3")

            // Shared days.
            let evening = day(2024, 5, 1, 23)
            let mixed = sorted([
                play("Artist A", "", "One", day(2024, 3, 1, 9)), play("Artist B", "", "Two", day(2024, 3, 1, 15)),
                play("Artist A", "", "One", day(2024, 4, 1, 9)), play("Artist C", "", "Between", day(2024, 4, 1, 9).addingTimeInterval(200)), play("Artist B", "", "Two", day(2024, 4, 1, 9).addingTimeInterval(400)), play("Artist B", "", "Two", day(2024, 4, 1, 20)), play("Artist A", "", "One", day(2024, 4, 1, 22)),
                play("Artist B", "", "Two", evening.addingTimeInterval(3500)), play("Artist A", "", "One", evening.addingTimeInterval(3700)),
            ])
            let together = S.compare([item("Artist A"), item("Artist B", 1), item("Artist D", 2)], history: mixed, now: now)?.shared.first
            check("shared days are those with both, and the biggest has the most of both", together?.days == 2 && together?.biggest == .init(date: calendar.startOfDay(for: day(2024, 4, 1)), a: 2, b: 2), "\(String(describing: together))")
            check("back to back is one right after the other: nothing between, within half an hour, even past midnight", together?.backToBack == evening.addingTimeInterval(3700), "\(String(describing: together?.backToBack))")
            check("…in words", together?.text == "Artist A and Artist B were both played on 2 days. The biggest was Apr 1, 2024, with 2 plays each. They were first played back to back on May 2, 2024.", together?.text ?? "")
            let apart = S.compare([item("Artist A"), item("Artist B", 1)], history: sorted(run("Artist A", 5, from: day(2024, 1, 1), every: 24) + run("Artist B", 5, from: day(2024, 2, 1), every: 24)), now: now)!
            check("a pair never played together says so", apart.shared.first?.text == "Artist A and Artist B have never been played on the same day.")
            check("only pairs with the one brought forward are listed, and three at most", S.sharedToShow(made, focus: nil).count == 3 && S.sharedToShow(made, focus: c.id).count == 2 && S.sharedToShow(made, focus: c.id).allSatisfy { $0.ids.contains(c.id) })

            // Surprise Me.
            let closeRace = S.stories(S.compare([item("Artist A"), item("Artist B", 1), item("Artist C", 2)], history: sorted(run("Artist A", 100, from: day(2022, 1, 1), every: 24) + run("Artist B", 99, from: day(2022, 1, 1, 5), every: 24) + run("Artist C", 20, from: day(2022, 1, 1), every: 24)), now: now)!)
            check("the best story is the close finish, and says why", closeRace.count == 3 && closeRace[0].text == "Artist A and Artist B are only 1 play apart." && closeRace.dropFirst().allSatisfy { $0.points < 1 }, "\(closeRace)")
            let turning = [10, 10, 10, 20, 30, 40, 40, 40, 40, 30, 20, 10, 10, 10, 10, 20, 30, 40, 40, 40]
            let turned = S.stories(S.compare([item("Artist A"), item("Artist B", 1)], history: sorted(monthly("Artist A", turning) + monthly("Artist B", turning.map { 90 - $0 })), now: day(2024, 9, 20))!)
            check("taking turns is a story too", turned.first?.text.contains("took turns 3 times") == true, "\(turned)")

            // What counts as an item's play is what its page counts.
            let context = ModelContext(container)
            let library = [
                play("Artist A", "Harbour Lights", "One", day(2024, 1, 1)), play("Artist A", "harbour  lights", "ONE", day(2024, 1, 2)), play("Artist A & Artist B", "Harbour Lights", "Two", day(2024, 1, 3)),
                play("Artist B", "Harbour Lights", "One", day(2024, 1, 4)), play("Artist A", "Harbour Lights (Live)", "One", day(2024, 1, 5)), play("Artist C", "Film Songs", "Three", day(2024, 1, 6)), play("Artist D", "Film Songs", "Four", day(2024, 1, 7)), play("Artist C", "Album Two", "Five", day(2024, 1, 8)),
            ]
            for one in library { context.insert(Scrobble(artistName: one.artistName, albumName: one.albumName, trackName: one.trackName, imageURL: nil, playedAt: one.playedAt, lastConfirmedAt: one.playedAt)) }
            try context.save()
            let everything = DateRange(from: .distantPast, to: .distantFuture)
            for (item, expected) in [
                (S.Item(kind: .artist, artist: "Artist A", name: "Artist A"), 3), (S.Item(kind: .album, artist: "Artist A", name: "Harbour Lights"), 3),
                (S.Item(kind: .album, artist: TextNormalization.variousArtistsLabel, name: "Film Songs"), 2), (S.Item(kind: .track, artist: "Artist A", name: "One"), 3),
            ] {
                let page: Int = switch item.kind {
                case .artist: try EntityStatsEngine.fetchArtistStats(context: context, artist: item.artist, range: everything).plays
                case .album: try EntityStatsEngine.fetchAlbumStats(context: context, artist: item.artist, album: item.name, range: everything).plays
                case .track: try EntityStatsEngine.fetchTrackStats(context: context, artist: item.artist, track: item.name, range: everything).plays
                }
                let here = S.plays(of: item, in: library).count
                check("\(item.kind.rawValue) “\(item.name)” by \(item.artist) counts the plays its page counts", here == expected && page == expected, "here \(here), page \(page)")
            }

            let nobody = try await S.surprise(.artist, container: container)
            check("too few played enough for a surprise is no surprise", nobody == nil)
            let top = await S.topItems(.artist, count: 2, container: container)
            check("starting from the top takes the most played, in order", top.map(\.name).first == "Artist A" && top.map(\.slot) == [0, 1], "\(top.map(\.name))")

            // Other ways to start.
            func found(_ kind: S.Kind, _ artist: String, _ name: String, _ plays: Int) -> SearchResult {
                SearchResult(kind: kind.searchKind, title: name, subtitle: kind == .artist ? nil : artist, playCount: plays, imageURL: nil, artist: kind == .artist ? ArtistIdentity(name: artist) : nil,
                             album: kind == .album ? AlbumIdentity(artist: artist, name: name) : nil, track: kind == .track ? TrackIdentity(artist: artist, name: name) : nil)
            }
            let shelf = GlobalSearchEngine.Candidates(
                artists: [("Seed", 900), ("The Artist A", 40), ("Artist B", 3), ("Artist C & D", 15), ("Artist E", 200), ("Artist F", 700)].map { found(.artist, $0.0, $0.0, $0.1) },
                albums: [("Seed", "Own", 90), ("The Artist A", "Lesser", 12), ("The Artist A", "Greater", 28), ("Artist B", "Few", 3), ("Artist E", "Several", 60)].map { found(.album, $0.0, $0.1, $0.2) },
                tracks: [("Seed", "Song", 50), ("Seed", "Other Song", 30), ("Artist E", "Near", 20), ("Artist E", "Far", 25), ("The Artist A", "Hit", 11)].map { found(.track, $0.0, $0.1, $0.2) }
            )
            struct Down: Error {}
            let alike = [SimilarArtist(name: "Never Played", match: 1), SimilarArtist(name: "artist a", match: 0.9), SimilarArtist(name: "Artist B", match: 0.8), SimilarArtist(name: "Seed", match: 0.75), SimilarArtist(name: "Artist E", match: 0.6), SimilarArtist(name: "Artist C and D", match: 0.7)]
            let closest = S.Closest(similarArtists: { _ in alike }, similarTracks: { _, _ in [SimilarTrack(name: "Song", artist: "Seed", match: 1), SimilarTrack(name: "Near (Remastered)", artist: "Artist E", match: 0.5), SimilarTrack(name: "Other Song", artist: "Seed", match: 0.9), SimilarTrack(name: "Unheard", artist: "Artist E", match: 0.95)] })
            func names(_ closest: S.Closest, _ kind: S.Kind, _ name: String, artist: String = "Seed", count: Int = 3) async -> [String]? {
                try? await closest.items(to: S.Item(kind: kind, artist: artist, name: name), count: count, library: shelf).map(\.name)
            }
            let (likeArtist, likeMore, likeAlbum, likeTrack) = (await names(closest, .artist, "Seed"), await names(closest, .artist, "Seed", count: 4), await names(closest, .album, "Own"), await names(closest, .track, "Song"))
            check("closest artists: in the history, nearest first, however the name is written, never the one asked about", likeArtist == ["The Artist A", "Artist C & D", "Artist E"], "\(likeArtist ?? [])")
            check("…and one hardly played only makes up the number", likeMore == ["The Artist A", "Artist C & D", "Artist E", "Artist B"], "\(likeMore ?? [])")
            check("closest albums are the most played of each similar artist", likeAlbum == ["Greater", "Several", "Few"], "\(likeAlbum ?? [])")
            check("closest tracks are Last.fm's similar tracks, then similar artists' most played", likeTrack == ["Other Song", "Near", "Hit"], "\(likeTrack ?? [])")
            let noTracks = S.Closest(similarArtists: { _ in alike }, similarTracks: { _, _ in throw Down() }), down = S.Closest(similarArtists: { _ in throw Down() }, similarTracks: { _, _ in throw Down() })
            let none = S.Closest(similarArtists: { _ in [] }, similarTracks: { _, _ in throw Down() })
            let (filled, failed, halfFailed, nothing, compilation) = (await names(noTracks, .track, "Song"), await names(down, .artist, "Seed"), await names(none, .track, "Song"), await names(none, .artist, "Seed"), await names(down, .album, "Film Songs", artist: TextNormalization.variousArtistsLabel))
            check("a failed lookup is an error, never “nothing similar”", filled == ["Hit", "Far"] && failed == nil && halfFailed == nil && nothing == [], "\(filled ?? [])")
            check("a compilation has no closest matches and asks nothing", compilation == [])
            let store = SimilarityCacheStore(modelContainer: container)
            let savedOnly = ArtistMapSavedProvider(store: store)
            let unknown = try? await S.Closest.answer(for: "Seed", from: savedOnly)
            await store.write(ArtistMapAnswers.cacheKey("Seed"), payload: Data(#"[{"name":"Artist E","match":0.5}]"#.utf8), now: Date().addingTimeInterval(-90 * 86400))
            let old90 = try? await S.Closest.answer(for: "Seed", from: savedOnly)
            check("without an account, an old saved answer is used, and none at all is an error", unknown == nil && old90?.map(\.name) == ["Artist E"])
            var random = SeededRandom(seed: 7), seen = Set<String>(), alwaysGood = true
            for _ in 0..<60 {
                let picked = S.randomItems(from: shelf.artists, count: 3, using: &random)
                alwaysGood = alwaysGood && picked.count == 3 && Set(picked.map(\.id)).count == 3 && picked.map(\.slot) == [0, 1, 2] && !picked.contains { $0.name == "Artist B" }
                seen.formUnion(picked.map(\.name))
            }
            check("random picks are different items, each played enough, and all get a turn", alwaysGood && seen.count == 5, "\(seen)")
            check("a small history still gets its random picks", S.randomItems(from: Array(shelf.artists[1...2]), count: 3, using: &random).count == 2)

            // Choosing.
            var chosen: [S.Item] = []
            for name in ["A", "B", "C", "a", "D", "E", "F"] { chosen = S.adding(item(name), to: chosen) }
            check("at most five, each once, each in its own colour", chosen.map(\.name) == ["A", "B", "C", "D", "E"] && chosen.map(\.slot) == [0, 1, 2, 3, 4])
            chosen.removeAll { $0.name == "B" }
            check("removing one leaves the others' colours, and the next takes the free one", S.adding(item("G"), to: chosen).map(\.slot) == [0, 2, 3, 4, 1])
            check("an album or track of one name by two artists is two items", S.Item(kind: .track, artist: "A", name: "One").id != S.Item(kind: .track, artist: "B", name: "One").id)
            check("Various Artists and plays with no album can't be compared", S.Item(ImageTarget(kind: .artist, artist: TextNormalization.variousArtistsLabel, album: nil, track: nil)) == nil && S.Item(ImageTarget(kind: .album, artist: "A", album: "", track: nil)) == nil)
            var options = SideBySideView.Options()
            options.items = [item("A")]
            options.kind = .album
            check("each kind keeps its own list", options.items.isEmpty && options.artists.count == 1)
            ToolFilterSettingsStore.save(options, toolId: S.toolId, context: context)
            check("the choices are remembered", ToolFilterSettingsStore.load(SideBySideView.Options.self, toolId: S.toolId, context: context, default: .init()) == options)
            let fresh = SideBySideView.Options()
            check("it opens on artists, each month, since first play, overlaid, as a 3-month average", fresh.kind == .artist && fresh.showing == .months && fresh.alignment == .firstPlay && fresh.smoothing == .three && !fresh.separateRows)
            let partly = try? JSONDecoder().decode(SideBySideView.Options.self, from: Data(#"{"kind":"album","artists":[{"kind":"artist","artist":"A","name":"A","slot":0}],"showing":"total"}"#.utf8))
            check("saved lists are kept when some choices weren't saved, and those have their defaults", partly?.kind == .album && partly?.artists.count == 1 && partly?.showing == .months && partly?.smoothing == .three)
            let router = SideBySideRouter()
            router.show(item("A"))
            check("a request from a menu is taken once", router.take()?.name == "A" && router.take() == nil)
            check("the tool is in the Tools grid under its one name, with a symbol no other tool has", ToolDescriptor.all.filter { $0.systemImage == S.symbol }.map(\.name) == [S.toolName] && NSImage(systemSymbolName: S.symbol, accessibilityDescription: nil) != nil)

            // The share card.
            typealias Share = SideBySideShare
            let shareNow = day(2026, 6, 15)
            let shareHistory = sorted(run("Artist A", 40, from: day(2024, 1, 5), every: 24) + run("Artist B", 60, from: day(2025, 1, 5), every: 24) + run("Artist C", 10, from: day(2025, 3, 5), every: 24))
            let duel = S.compare([item("Artist A"), item("Artist B", 1)], history: shareHistory, now: shareNow)!
            let sharedThree = S.compare([item("Artist A"), item("Artist B", 1), item("Artist C", 2), item("Nobody", 3)], history: shareHistory, now: shareNow)!
            let duelItems = duel.series.map(\.item)
            let shared = Share.card(duel, options: .init(), focus: nil)
            check("the card is named after what it compares", shared?.title == "Artist A vs Artist B" && shared?.period == "Jan 2024 – Jun 2026", "\(shared?.title ?? "") \(shared?.period ?? "")")
            check("…and says how it is counted", shared?.displaySubtitle(for: ShareOptions()) == "Plays each month, 3-month average, from each one’s first play", shared?.displaySubtitle(for: ShareOptions()) ?? "")
            check("its sentence is the latest one to pass another", shared?.native?.caption == S.leadChanges(duel.series).first?.text && shared?.native?.caption.hasPrefix("Artist B passed Artist A") == true, shared?.native?.caption ?? "")
            check("with a line brought forward it is about that one", Share.caption(sharedThree, swaps: nil, focus: item("Artist C").id) == "Artist B leads, 20 plays ahead of Artist A.", Share.caption(sharedThree, swaps: nil, focus: item("Artist C").id))
            let tied = S.compare([item("Artist A"), item("Artist D", 1)], history: sorted(run("Artist A", 20, from: day(2025, 1, 5), every: 24) + run("Artist D", 20, from: day(2025, 1, 5), every: 24)), now: shareNow)!
            check("a tie is called level", Share.caption(tied, swaps: nil, focus: nil) == "Artist A and Artist D are level, with 20 plays each.", Share.caption(tied, swaps: nil, focus: nil))
            var chosenFacts = ShareOptions()
            check("each row says the plays, first play and busiest month", shared?.native?.lines(for: chosenFacts) == ["Artist A: 40 plays · 0 months won · first play Jan 2024 · busiest Jan 2024 (27)", "Artist B: 60 plays · 2 months won · first play Jan 2025 · busiest Feb 2025 (28)"], "\(shared?.native?.lines(for: chosenFacts) ?? [])")
            for fact in Share.Fact.allCases { chosenFacts.flags[fact.id] = fact == .lastYear }
            check("…or what is chosen instead", shared?.native?.lines(for: chosenFacts) == duel.series.map { "\($0.item.name): \($0.playsLastYear) in last 12 months" }, "\(shared?.native?.lines(for: chosenFacts) ?? [])")
            for fact in Share.Fact.allCases { chosenFacts.flags[fact.id] = false }
            check("…or only the names", shared?.native?.lines(for: chosenFacts) == ["Artist A", "Artist B"])
            let song = S.compare([S.Item(kind: .track, artist: "Artist A", name: "Song One"), S.Item(kind: .track, artist: "Artist B", name: "Song One", slot: 1)], history: shareHistory, now: shareNow)!
            check("a song's line names its artist", Share.card(song, options: .init(), focus: nil)?.native?.lines(for: chosenFacts) == ["Song One by Artist A", "Song One by Artist B"])
            check("nothing to share: one item, a comparison still being read, or an average with no line", !Share.canShare(S.compare([item("Artist A")], history: shareHistory, now: shareNow), items: [item("Artist A")], options: .init())
                && !Share.canShare(nil, items: duelItems, options: .init()) && !Share.canShare(duel, items: duelItems + [item("Artist C", 2)], options: .init())
                && !Share.canShare(S.compare([item("Artist A"), item("Artist B", 1)], history: sorted(run("Artist A", 9, from: day(2026, 5, 20), every: 24) + run("Artist B", 9, from: day(2026, 5, 20), every: 24)), now: shareNow), items: duelItems, options: .init()))
            check("one with no plays doesn't stop the others", Share.canShare(sharedThree, items: sharedThree.series.map(\.item) + sharedThree.missing, options: .init()) && Share.card(sharedThree, options: .init(), focus: nil)?.native?.lines(for: ShareOptions()).count == 3)
            var swapping = SideBySideView.Options()
            swapping.highlightsSwaps = true
            let screenNotes = S.notes(sharedThree, options: swapping, focus: nil), cardNotes = S.notes(sharedThree, options: swapping, focus: nil, onScreen: false)
            check("the card's notes don't ask anyone to click", screenNotes.contains { $0.contains("click") } && !cardNotes.contains { $0.contains("click") } && cardNotes.count == screenNotes.count - 1 && screenNotes[0].contains("strip"))
            HeadlessTask.finish(failures)
        }
    }

    /// `SCROBLYTICS_SIDEBYSIDE_REAL=<an artist>` (with `SCROBLYTICS_STORE_PATH` on a COPY of a real library and `SCROBLYTICS_OFFLINE=1`): prints what the
    /// tool says of the most played items, to compare with an independent count. The output holds the library's own names: never save it in the project.
    @MainActor
    private static func runReal(container: ModelContainer) {
        HeadlessTask.run("sidebyside-real") {
            // The closest matches of the artist named in the variable, from saved answers only.
            let library = await GlobalSearchIndex.shared.current(container: container)
            let named = ProcessInfo.processInfo.environment["SCROBLYTICS_SIDEBYSIDE_REAL"] ?? ""
            for kind in SideBySide.Kind.allCases {
                guard let seed = library.values(kind.searchKind).filter({ SideBySide.Item($0)?.artist == named }).max(by: { $0.playCount < $1.playCount }).flatMap({ SideBySide.Item($0) }) else { continue }
                let store = SimilarityCacheStore(modelContainer: container)
                let closest = SideBySide.Closest(similarArtists: { try await SideBySide.Closest.answer(for: $0, from: ArtistMapSavedProvider(store: store)) }, similarTracks: { _, _ in [] })
                let items = try await closest.items(to: seed, count: SideBySide.starters, library: library)
                print("CLOSEST\t\(kind.rawValue)\t\(seed.name)\t\(items.map { "\($0.name) (\($0.artist))" }.joined(separator: "; "))")
                print("RANDOM\t\(kind.rawValue)\t\(await SideBySide.randomItems(kind, count: SideBySide.starters, container: container).map { "\($0.name) (\($0.artist))" }.joined(separator: "; "))")
            }
            // Every pair of the 25 most played, for the swaps.
            for kind in SideBySide.Kind.allCases {
                let played = await GlobalSearchIndex.shared.current(container: container).values(kind.searchKind).sorted { $0.playCount > $1.playCount }.lazy.compactMap { SideBySide.Item($0) }.prefix(25)
                guard let made = SideBySide.compare(Array(played), history: try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container), now: Date()) else { continue }
                if kind == .artist, let all = made.library { print("LIBRARY\t\(all.times.count)\t\(all.months.map(String.init).joined(separator: ","))") }
                for one in made.series { print("MONTHS\t\(kind.rawValue)\t\(made.firstWholeMonth)\t\(one.item.name)\t\(one.months.map(String.init).joined(separator: ","))") }
                for (index, a) in made.series.enumerated() {
                    for b in made.series.dropFirst(index + 1) {
                        let two = SideBySide.Comparison(historyStart: made.historyStart, now: made.now, monthStarts: made.monthStarts, firstWholeMonth: made.firstWholeMonth, series: [a, b], missing: [])
                        let pair = SideBySide.mostSwaps(two)
                        let list = (pair?.swaps ?? []).map { "\($0.from)-\($0.through)-\($0.riser.id == a.id ? 1 : -1)" }.joined(separator: ",")
                        print("SWAPS\t\(kind.rawValue)\t\(a.item.name)\t\(b.item.name)\t\(list)\t\(pair?.text(months: made.monthStarts) ?? "")")
                    }
                }
            }
            // `SCROBLYTICS_SIDEBYSIDE_CARDS=<folder>`: the share cards of the most played, outside the project.
            if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_SIDEBYSIDE_CARDS"] {
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                for kind in SideBySide.Kind.allCases {
                    for count in [2, 3, 5] {
                        let top = await SideBySide.topItems(kind, count: count, container: container)
                        guard let made = try await SideBySide.load(top, container: container) else { continue }
                        for swaps in [false, true] {
                            var view = SideBySideView.Options()
                            view.highlightsSwaps = swaps
                            guard let card = SideBySideShare.card(made, options: view, focus: nil) else { continue }
                            var chosen = card.defaultOptions
                            chosen.size = count == 5 ? .portrait : count == 3 ? .wide : .square
                            let images = await ShareArtwork.load(card.pictureURLs(for: chosen))
                            print("CARD\t\(kind.rawValue)\t\(count)\t\(card.title)\t\(images.count) pictures\n" + ShareText.plain(card, options: chosen))
                            try? ShareRenderer.png(card: card, options: chosen, identity: .anonymous, images: images, scale: 0.5)?.write(to: URL(fileURLWithPath: folder).appending(path: "real-\(kind.rawValue)-\(count)-\(swaps).png"))
                        }
                    }
                }
                exit(0)
            }
            for kind in SideBySide.Kind.allCases {
                let items = await SideBySide.topItems(kind, count: 5, container: container)
                for round in 1...2 {
                    let started = Date()
                    guard let made = try await SideBySide.load(items, container: container) else { continue }
                    let seconds = Date().timeIntervalSince(started)
                    let drawing = Date()
                    _ = SideBySide.totalsPlot(made, alignment: .date); _ = SideBySide.leadChanges(made.series)
                    print("TIME\t\(kind.rawValue)\tround \(round)\tload \(String(format: "%.2f", seconds))\tplot \(String(format: "%.3f", Date().timeIntervalSince(drawing)))")
                    guard round == 1 else { continue }
                    for s in made.series {
                        print(["ROW", kind.rawValue, s.item.artist, s.item.name, String(s.times.count), String(Int(s.first.timeIntervalSince1970)), s.months.map(String.init).joined(separator: ","),
                               s.milestones.map { "\($0.plays):\(Int($0.date.timeIntervalSince1970))" }.joined(separator: ","), s.imageURL == nil ? "nopicture" : "picture"].joined(separator: "\t"))
                    }
                    for s in made.series { if let pace = SideBySide.pace(s, in: made) { print("PACE\t\(kind.rawValue)\t\(s.item.artist)\t\(s.item.name)\t\(pace.now)\t\(pace.before ?? -1)\t\(pace.nowText) \(pace.changeText ?? "")") } }
                    for chase in SideBySide.catchUps(made) { print("CHASE\t\(kind.rawValue)\t\(chase.chaser.name)\t\(chase.leader.name)\t\(chase.behind)\t\(chase.gain)\t\(Int(chase.date.timeIntervalSince1970))\t\(chase.text)") }
                    let score = SideBySide.score(made, alignment: .date)
                    print("SCORE\t\(kind.rawValue)\t\(made.series.map { String(score?.wins($0.id) ?? -1) }.joined(separator: ","))\t\(score?.ties() ?? -1)")
                    for pair in made.shared { print("SHARED\t\(kind.rawValue)\t\(pair.a.name)\t\(pair.b.name)\t\(pair.days)\t\(pair.biggest.map { "\(Int($0.date.timeIntervalSince1970)),\($0.a),\($0.b)" } ?? "")\t\(pair.backToBack.map { String(Int($0.timeIntervalSince1970)) } ?? "")\t\(pair.text)") }
                    for _ in 0..<4 { let began = Date(); let story = try await SideBySide.surprise(kind, container: container); print("SURPRISE\t\(kind.rawValue)\t\(String(format: "%.2f", Date().timeIntervalSince(began)))\t\(story?.text ?? "none")") }
                    for change in SideBySide.leadChanges(made.series) { print("PASS\t\(change.leader.name)\t\(change.passed.name)\t\(Int(change.date.timeIntervalSince1970))") }
                }
            }
            exit(0)
        }
    }

    /// A made-up comparison's share card, for the checks of every kind of card.
    static func sampleShareCard() -> ShareCard? {
        let now = Date(timeIntervalSince1970: 1_798_300_000)
        let plays = (0..<600).map { (index: Int) -> ScrobbleSnapshot in
            let artist = index % 3 == 0 ? "Artist A" : "Artist B"
            let playedAt = now.addingTimeInterval(TimeInterval(index - 600) * 86400)
            return ScrobbleSnapshot(artistName: artist, albumName: "", trackName: "Song", imageURL: nil, playedAt: playedAt)
        }
        let items = ["Artist A", "Artist B"].enumerated().map { SideBySide.Item(kind: .artist, artist: $1, name: $1, slot: $0) }
        return SideBySide.compare(items, history: plays, now: now).flatMap { SideBySideShare.card($0, options: .init(), focus: nil) }
    }

    /// `SCROBLYTICS_SIDEBYSIDE_PICTURES=<folder>`: the page's parts, light and dark, wide and narrow. Made-up names and plays.
    @MainActor
    private static func pictures(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let start = Date(timeIntervalSince1970: 1_616_340_000), now = Date(timeIntervalSince1970: 1_798_300_000)
            let names = ["Artist A", "The Orchestra of the Old Harbour Town", "Artist C", "Artist D", "Artist E"]
            var history: [ScrobbleSnapshot] = []
            for (index, name) in names.enumerated() {
                var date = start.addingTimeInterval(Double(index > 2 ? index * 200 : index) * 86400), step = 0
                while date < now {
                    history.append(ScrobbleSnapshot(artistName: name, albumName: "Album \(index)", trackName: "Song \(index)", imageURL: nil, playedAt: date))
                    step += 1
                    let wave = 1.4 + sin(date.timeIntervalSince(start) / 86400 / 90 + Double(index) * 1.7)
                    date.addTimeInterval(86400 * (0.5 + Double((step * 7 + index) % 5) / 6) / wave)
                }
            }
            history.sort { $0.playedAt < $1.playedAt }
            func comparison(_ kind: SideBySide.Kind, _ count: Int) -> SideBySide.Comparison {
                let items = (0..<count).map { SideBySide.Item(kind: kind, artist: names[$0], name: kind == .artist ? names[$0] : kind == .album ? "Album \($0)" : "Song \($0)", slot: $0) }
                return SideBySide.compare(items, history: history, now: now)!
            }
            typealias Options = SideBySideView.Options
            let cases: [(String, Options, Int, Bool)] = [
                ("defaults", Options(), 5, false), ("total", Options(showing: .total, alignment: .date), 4, false),
                ("months", Options(alignment: .date, smoothing: .six), 4, false),
                ("swaps-two", Options(alignment: .date, highlightsSwaps: true), 2, false), ("swaps-focus", Options(alignment: .date, highlightsSwaps: true), 5, true), ("swaps-rows", Options(alignment: .date, smoothing: .none, separateRows: true, highlightsSwaps: true), 3, false),
                ("rows", Options(showing: .months, smoothing: .none, separateRows: true), 4, false), ("albums", Options(kind: .album), 2, false), ("one", Options(kind: .track), 1, false),
                ("library", Options(alignment: .date, showsLibrary: true), 3, false), ("library-total", Options(showing: .total, alignment: .date, showsLibrary: true), 3, false),
                ("library-rows", Options(alignment: .date, smoothing: .none, separateRows: true, highlightsSwaps: true, showsLibrary: true), 3, false), ("library-focus", Options(alignment: .date, showsLibrary: true), 5, true),
            ]
            for (name, options, count, focused) in cases {
                let made = comparison(options.kind, count)
                let focus = focused ? made.series[1].id : nil
                // Stand-in pictures for all but the last, which shows what is drawn without one.
                var pictured = made.series, stand: [String: NSImage] = [:]
                for index in pictured.indices.dropLast() {
                    let url = "stand-in:\(index)", color = NSColor(hue: CGFloat(index) * 0.17 + 0.05, saturation: 0.5, brightness: 0.7, alpha: 1)
                    pictured[index].imageURL = url
                    stand[url] = NSImage(size: NSSize(width: 300, height: 200), flipped: false) { rect in color.setFill(); rect.fill(); NSColor.white.setFill(); NSBezierPath(ovalIn: rect.insetBy(dx: 90, dy: 40)).fill(); return true }
                }
                var withPictures = made
                withPictures.series = pictured
                if let card = SideBySideShare.card(withPictures, options: options, focus: focus) {
                    for size in ShareSize.allCases {
                        for theme in ShareTheme.allCases {
                            var chosen = card.defaultOptions
                            chosen.size = size
                            chosen.style.theme = theme
                            // The light ones carry everything that can be switched on, to see that it fits.
                            if theme == .light { chosen.flags["footnote"] = true; for fact in SideBySideShare.Fact.allCases { chosen.flags[fact.id] = true } }
                            let who = theme == .light ? ShareIdentity(name: "someone", showsFooter: true) : .anonymous
                            try? ShareRenderer.png(card: card, options: chosen, identity: who, images: stand, scale: 0.5)?.write(to: URL(fileURLWithPath: folder).appending(path: "card-\(name)-\(size.rawValue)-\(theme.rawValue).png"))
                        }
                    }
                }
                for (dark, width, frozen) in [(true, 1000, nil), (false, 1000, nil), (true, 520, nil), (true, 1000, 0.55), (false, 1000, 0.8), (true, 520, 0.4)] as [(Bool, CGFloat, Double?)] {
                    let view = VStack(alignment: .leading, spacing: 16) {
                        PageSettingsHeader(LocalizedStringKey(SideBySide.toolName)) { SideBySideControls(options: .constant(options)) }
                        SideBySideItemsBar(items: made.series.map(\.item), comparison: made, kind: options.kind, focus: .constant(focus), onAdd: {}, onRemove: { _ in }, onStartOver: {})
                        SideBySideResults(comparison: made, options: .constant(options), focus: focus, needsAnother: count < 2, onClosest: {}, onOpen: { _ in }, replay: frozen.map { SideBySideReplay(frozen: $0) })
                        if count == 1 { ContentUnavailableView { Label("Choose what to compare", systemImage: SideBySide.symbol) } actions: { SideBySideStarters(kind: options.kind, onSearch: {}, onTop: {}, onRandom: {}, onSurprise: {}, onClosest: {}) } }
                    }
                    .padding(16).frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(100)); host.layoutSubtreeIfNeeded() }
                    window.setContentSize(NSSize(width: width, height: host.fittingSize.height))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(dark ? "dark" : "light")-\(Int(width))\(frozen == nil ? "" : "-replay").png"))
                    }
                }
            }
            // How long one step of a replay takes to draw, the slowest way there is: a whole page, into a picture.
            let made = comparison(.artist, 5), blank = NSHostingView(rootView: AnyView(EmptyView()))
            blank.frame = NSRect(x: 0, y: 0, width: 1000, height: 420)
            var spent: [Double] = []
            for step in 0..<60 {
                let plot = SideBySide.monthsPlot(made, alignment: .date, smoothing: .three, library: true), began = Date()
                blank.rootView = AnyView(SideBySideChart(plot: plot, replay: .init(frozen: Double(step) / 60), leads: SideBySide.leads(plot), describe: { _ in "" }, read: { _, _ in nil }))
                blank.layoutSubtreeIfNeeded()
                if let rep = blank.bitmapImageRepForCachingDisplay(in: blank.bounds) { blank.cacheDisplay(in: blank.bounds, to: rep) }
                spent.append(Date().timeIntervalSince(began) * 1000)
            }
            print("FRAME\tmedian \(Int(spent.sorted()[30])) ms\tslowest \(Int(spent.max() ?? 0)) ms")
            exit(0)
        }
    }
}
#endif
