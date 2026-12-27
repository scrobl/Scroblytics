import Foundation
import SwiftData

/// What makes a comparison a contest: who won each month, who took the lead and when, the days two were played together, and pairs with a
/// story to tell.
extension SideBySide {
    // MARK: - Months won

    struct Score: Sendable, Equatable {
        struct Cell: Sendable, Equatable {
            /// The month: an index in `Comparison.monthStarts`, or since first play, how many months after each one's first.
            let column: Int
            /// The one played most; nil for a tie.
            let winner: String?
            let plays: Int
        }
        /// Oldest first, without the months when none was played.
        let cells: [Cell]

        /// `through` stops part-way, for a replay.
        func wins(_ id: String, through column: Double = .infinity) -> Int { cells.count { $0.winner == id && Double($0.column) <= column } }
        func ties(through column: Double = .infinity) -> Int { cells.count { $0.winner == nil && Double($0.column) <= column } }
    }

    /// Who was played most in each month, by the exact plays whatever the average on the chart. The month under way isn't decided yet. Since
    /// first play, a month counts only where at least two have got that far. nil with nobody to beat.
    static func score(_ comparison: Comparison, alignment: Alignment) -> Score? {
        guard comparison.series.count > 1 else { return nil }
        let whole = comparison.monthStarts.count - 1
        let cells = (0..<max(0, whole)).compactMap { column -> Score.Cell? in
            let runners = comparison.series.compactMap { series -> (id: String, plays: Int)? in
                let month = alignment == .date ? column : column + series.firstMonth
                return month < whole ? (series.id, series.months[month]) : nil
            }
            guard runners.count > 1, let most = runners.map(\.plays).max(), most > 0 else { return nil }
            let first = runners.filter { $0.plays == most }
            return .init(column: column, winner: first.count == 1 ? first[0].id : nil, plays: most)
        }
        return Score(cells: cells)
    }

    // MARK: - Taking the lead

    struct Lead: Sendable, Equatable {
        /// Where on the chart.
        let x: Double
        let id: String
    }

    /// Each time another line becomes the highest and stays so for a while, for the replay to call out. The one that starts out highest isn't
    /// mentioned, nor one that is highest only because the line above it ended.
    static func leads(_ plot: SideBySideChart.Plot) -> [Lead] {
        let samples = 250, hold = 10
        let span = plot.domain.upperBound - plot.domain.lowerBound
        func x(_ step: Int) -> Double { plot.domain.lowerBound + span * Double(step) / Double(samples) }
        let highest = (0...samples).map { step -> String? in
            let heights = plot.lines.compactMap { line in line.height(at: x(step)).map { (id: line.id, y: $0) } }
            guard let top = heights.map(\.y).max(), top > 0 else { return nil }
            let first = heights.filter { $0.y == top }
            return first.count == 1 ? first[0].id : nil
        }
        var leads: [Lead] = [], leader: String?
        for step in highest.indices {
            guard let id = highest[step], id != leader, highest[step...min(samples, step + hold)].allSatisfy({ $0 == id }) else { continue }
            if let leader, plot.lines.first(where: { $0.id == leader })?.height(at: x(step)) != nil { leads.append(Lead(x: x(step), id: id)) }
            leader = id
        }
        return leads
    }

    /// The same for running totals, moved from the chart's evenly spaced points to the very play that took the lead.
    static func totalsLeads(_ comparison: Comparison, alignment: Alignment, plot: SideBySideChart.Plot) -> [Lead] {
        let step = (plot.domain.upperBound - plot.domain.lowerBound) / 250
        return leads(plot).map { lead in
            guard let leader = comparison.series.first(where: { $0.id == lead.id }) else { return lead }
            func date(_ series: Series, _ x: Double) -> Date { alignment == .date ? Date(timeIntervalSinceReferenceDate: x) : series.first.addingTimeInterval(x) }
            func others(_ x: Double) -> Int { comparison.series.filter { $0.id != lead.id }.map { $0.total(at: date($0, x)) }.max() ?? 0 }
            // A chart's line cuts corners between its points, so look a little further back than one.
            let from = count(in: leader.times, through: date(leader, lead.x - step * 3)), through = count(in: leader.times, through: date(leader, lead.x + step))
            for index in (from..<max(from, through)).reversed() {
                let time = leader.times[index], x = alignment == .date ? time.timeIntervalSinceReferenceDate : time.timeIntervalSince(leader.first)
                if index + 1 > others(x), index <= others(x - 0.001) { return Lead(x: x, id: lead.id) }
            }
            return lead
        }
    }

    // MARK: - Shared days

    /// The days two of them were both played.
    struct Shared: Sendable, Equatable {
        struct Day: Sendable, Equatable {
            let date: Date
            let a: Int
            let b: Int
        }
        let a: Item
        let b: Item
        let days: Int
        /// The day with the most of both: the one played less that day counts first.
        let biggest: Day?
        /// The first time one was played right after the other, whichever came first.
        let backToBack: Date?

        var ids: Set<String> { [a.id, b.id] }
        var text: String {
            guard let biggest else { return "\(a.name) and \(b.name) have never been played on the same day." }
            // Once each is no day to single out.
            let most = biggest.a == biggest.b ? "\(SideBySide.counted(biggest.a, "play")) each" : "\(biggest.a.formatted()) and \(biggest.b.formatted()) plays"
            return "\(a.name) and \(b.name) were both played on \(SideBySide.counted(days, "day"))." + (biggest.a + biggest.b > 2 ? " The biggest was \(SideBySide.dayText(biggest.date)), with \(most)." : "")
                + (backToBack.map { " They were first played back to back on \(SideBySide.dayText($0))." } ?? "")
        }
    }

    /// One play follows another when it starts within this time of it, and nothing was played between.
    static let backToBackGap: TimeInterval = 30 * 60

    /// Every pair. `positions` are each item's plays as indices in `history`.
    static func shared(_ items: [(item: Item, positions: [Int])], history: [ScrobbleSnapshot], calendar: Calendar) -> [Shared] {
        let days = items.map { one -> [Date: Int] in
            var counts: [Date: Int] = [:], today: DateInterval?
            for position in one.positions {
                let time = history[position].playedAt
                // `DateInterval.contains` takes in its end, which is the next day's start.
                if today.map({ time >= $0.start && time < $0.end }) != true { today = calendar.dateInterval(of: .day, for: time) }
                if let today { counts[today.start, default: 0] += 1 }
            }
            return counts
        }
        var found: [Shared] = []
        for (i, a) in items.enumerated() {
            for (j, b) in items.enumerated().dropFirst(i + 1) {
                let both = days[i].compactMap { day, plays in days[j][day].map { Shared.Day(date: day, a: plays, b: $0) } }
                let biggest = both.max { (min($0.a, $0.b), $0.a + $0.b, $1.date) < (min($1.a, $1.b), $1.a + $1.b, $0.date) }
                let other = Set(b.positions), own = Set(a.positions)
                let first = a.positions.lazy.filter { !other.contains($0) }.compactMap { position -> Date? in
                    if other.contains(position - 1), !own.contains(position - 1), history[position].playedAt.timeIntervalSince(history[position - 1].playedAt) <= backToBackGap { return history[position].playedAt }
                    if other.contains(position + 1), !own.contains(position + 1), history[position + 1].playedAt.timeIntervalSince(history[position].playedAt) <= backToBackGap { return history[position + 1].playedAt }
                    return nil
                }.first
                found.append(Shared(a: a.item, b: b.item, days: both.count, biggest: biggest, backToBack: first))
            }
        }
        return found
    }

    /// The pairs worth a line: those with the most days in common, of `focus` when one is brought forward.
    static func sharedToShow(_ comparison: Comparison, focus: String?) -> [Shared] {
        Array(comparison.shared.filter { focus.map($0.ids.contains) ?? true }.sorted { ($0.days, $1.a.name) > ($1.days, $0.a.name) }.prefix(3))
    }

    // MARK: - Surprise Me

    /// A pair worth looking at, and why.
    struct Story: Sendable, Equatable {
        let a: Item
        let b: Item
        let text: String
        let points: Double
    }

    /// Every pair, the best story first: a close finish, one just past the other or about to be, or two that took turns.
    static func stories(_ comparison: Comparison) -> [Story] {
        var found: [Story] = []
        let recent = comparison.now.addingTimeInterval(-183 * 86400)
        for (index, a) in comparison.series.enumerated() {
            for b in comparison.series.dropFirst(index + 1) {
                var two = comparison
                two.series = [a, b]
                let names = "\(a.item.name) and \(b.item.name)", apart = abs(a.times.count - b.times.count), most = max(a.times.count, b.times.count)
                let level = apart == 0 ? "\(names) are level, with \(counted(most, "play")) each." : "\(names) are only \(counted(apart, "play")) apart."
                var parts: [(points: Double, text: String)] = []
                let limit = max(1, Double(most) * 0.03)
                if Double(apart) <= limit { parts.append((2 + 2 * (1 - Double(apart) / limit), level)) }
                if let swaps = mostSwaps(two)?.swaps.count, swaps >= 3 {
                    parts.append((1 + Double(min(swaps, 6)) * 0.5, "\(names) took turns \(swaps) times, one rising while the other fell. Try Highlight swaps."))
                }
                if let pass = leadChanges(two.series).first, pass.date >= recent { parts.append((3, pass.text)) }
                if let chase = catchUps(two).first { parts.append((2.5, chase.text)) }
                let best = parts.max { $0.points < $1.points }
                // With no story, the closest pairs come first, and none gets a whole point.
                found.append(Story(a: a.item, b: b.item, text: best?.text ?? "\(names) are \(counted(apart, "play")) apart.", points: parts.isEmpty ? 1 - Double(apart) / Double(most + 1) : parts.reduce(0) { $0 + $1.points }))
            }
        }
        return found.sorted { $0.points > $1.points }
    }

    /// One of the best stories among some of the most played, a different few each time. nil when there aren't two to compare.
    static func surprise(_ kind: Kind, container: ModelContainer) async throws -> Story? {
        let played = await GlobalSearchIndex.shared.current(container: container).values(kind.searchKind).filter { $0.playCount >= enoughPlays }.sorted { $0.playCount > $1.playCount }
        let some = played.lazy.compactMap { Item($0) }.prefix(60).shuffled().prefix(24)
        guard some.count >= fewest else { return nil }
        return try await offMain(priority: .userInitiated) {
            let history = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            return compare(Array(some), history: history, now: Date(), findsShared: false).flatMap { stories($0).prefix(6).randomElement() }
        }
    }
}
