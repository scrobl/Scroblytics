import Charts
import SwiftUI

/// The running-total and monthly charts of the comparison tool. Values sit on a plain number axis (seconds, or months), so the same chart
/// lines histories up by date or by each one's first play.
struct SideBySideChart: View {
    struct Point: Hashable, Sendable {
        let x: Double
        let y: Double
    }

    struct Line: Identifiable, Sendable {
        let id: String
        let name: String
        let slot: Int
        let points: [Point]
        /// Marked with a dot on the line.
        var marks: [Point] = []
    }

    /// A tinted stretch behind the lines, in one item's colour.
    struct Band: Hashable, Sendable {
        let from: Double
        let through: Double
        let slot: Int
    }

    struct Tick: Hashable, Sendable {
        let x: Double
        let label: String
    }

    struct Plot: Sendable {
        let lines: [Line]
        let domain: ClosedRange<Double>
        let ticks: [Tick]
        var bars = false
        /// The top of the scale; nil for the highest value drawn. Separate rows share one.
        var top: Double?
        var bands: [Band] = []

        var highest: Double { lines.flatMap(\.points).map(\.y).max() ?? 0 }
    }

    /// What the pointer reads at a position: a heading, a value for each line, and anything reached there.
    struct Reading {
        struct Row: Identifiable {
            let id: String
            let name: String
            let slot: Int
            let value: String
        }
        /// Where the reading is taken, which may be the nearest month rather than the pointer.
        let x: Double
        let title: String
        let rows: [Row]
        var notes: [String] = []
    }

    let plot: Plot
    /// The line brought forward; the others turn grey.
    var focus: String?
    /// The lines the bands are about: only they keep their colour. nil when there are no bands.
    var paired: Set<String>?
    /// Whether each line's name is written at its end, where there is room for it.
    var namesLines = true
    /// Drawn once into a picture (a share card), with nothing following the pointer.
    var isPicture = false
    /// Off for a chart in a stack, where only the last one writes the dates the whole stack shares.
    var showsTimes = true
    let describe: (String) -> String
    /// `tolerance` is a few points of the chart's width, as an amount of x.
    let read: (_ x: Double, _ tolerance: Double) -> Reading?

    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 0

    private static let nameWidth: CGFloat = 128
    private var showsNames: Bool { namesLines && width >= 620 }
    private var scaleTop: Double { max(1, (plot.top ?? plot.highest) * 1.05) }

    var body: some View {
        Chart {
            ForEach(plot.bands, id: \.self) { band in
                let color = SideBySideColors.color(band.slot, scheme: colorScheme)
                RectangleMark(xStart: .value("When", band.from + 0.08), xEnd: .value("When", band.through - 0.08), yStart: .value("Plays", 0), yEnd: .value("Plays", scaleTop))
                    .foregroundStyle(color.opacity(colorScheme == .dark ? 0.26 : 0.18))
                RectangleMark(xStart: .value("When", band.from + 0.08), xEnd: .value("When", band.through - 0.08), yStart: .value("Plays", scaleTop * (plot.bars ? 0.95 : 0.985)), yEnd: .value("Plays", scaleTop))
                    .foregroundStyle(color)
            }
            ForEach(ordered) { line in
                let color = color(line)
                ForEach(line.points, id: \.x) { point in
                    if plot.bars {
                        // A width given as a share draws nothing on a number axis, so each bar has its own edges.
                        RectangleMark(xStart: .value("When", point.x - 0.38), xEnd: .value("When", point.x + 0.38), yStart: .value("Plays", 0), yEnd: .value("Plays", point.y)).foregroundStyle(color)
                    } else {
                        LineMark(x: .value("When", point.x), y: .value("Plays", point.y), series: .value("Item", line.id))
                            .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: focus == line.id ? 3 : 2, lineJoin: .round))
                    }
                }
                ForEach(line.marks, id: \.self) { mark in
                    PointMark(x: .value("When", mark.x), y: .value("Plays", mark.y)).foregroundStyle(color).symbolSize(48)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: plot.domain)
        .chartYScale(domain: 0...scaleTop)
        .chartXAxis {
            AxisMarks(values: showsTimes ? plot.ticks.map(\.x) : []) { value in
                AxisTick().foregroundStyle(.quaternary)
                AxisValueLabel(anchor: value.index == 0 && isAtStart(plot.ticks.first) ? .topLeading : .top) { if let tick = plot.ticks[safe: value.index] { Text(tick.label) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: plot.bars ? 2 : 5)) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel { if let plays = value.as(Double.self) { Text(plays.formatted(.number.precision(.fractionLength(0...1)))) } }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let frame = geo[anchor]
                    ZStack(alignment: .topLeading) {
                        if showsNames { names(proxy, frame) }
                        if !isPicture { SideBySideHover(frame: frame, bounds: geo.size, proxy: proxy, read: read) }
                    }
                }
            }
        }
        .padding(.trailing, showsNames ? Self.nameWidth : 0)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plot.lines.map { describe($0.id) }.joined(separator: ". "))
    }

    private func isAtStart(_ tick: Tick?) -> Bool { tick.map { $0.x <= plot.domain.lowerBound } ?? false }

    private func isForward(_ line: Line) -> Bool { paired?.contains(line.id) ?? (focus == nil || focus == line.id) }

    /// Lines in the background first, and the one brought forward last, over the others.
    private var ordered: [Line] { plot.lines.filter { !isForward($0) } + plot.lines.filter { isForward($0) && $0.id != focus } + plot.lines.filter { isForward($0) && $0.id == focus } }

    private func color(_ line: Line) -> Color {
        isForward(line) ? SideBySideColors.color(line.slot, scheme: colorScheme) : Color.secondary.opacity(0.35)
    }

    private func names(_ proxy: ChartProxy, _ frame: CGRect) -> some View {
        let ends = plot.lines.compactMap { line -> (line: Line, x: CGFloat, y: CGFloat)? in
            guard let last = line.points.last, let x = proxy.position(forX: last.x), let y = proxy.position(forY: last.y) else { return nil }
            return (line, frame.minX + x, frame.minY + y)
        }.sorted { $0.y < $1.y }
        let heights = Self.spread(ends.map(\.y), gap: 16, within: frame.minY...frame.maxY)
        return ForEach(Array(ends.enumerated()), id: \.element.line.id) { index, end in
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(color(end.line)).frame(width: 8, height: 8)
                Text(end.line.name).font(AppTypography.compactMetadata).foregroundStyle(isForward(end.line) ? .primary : .secondary).lineLimit(1).truncationMode(.tail)
            }
            .frame(width: Self.nameWidth - 10, height: 16, alignment: .leading)
            .offset(x: end.x + 9, y: heights[index] - 8)
        }
        .allowsHitTesting(false)
    }

    /// Ascending positions moved apart so none is closer than `gap` to the next, staying inside `range` where they fit.
    static func spread(_ values: [CGFloat], gap: CGFloat, within range: ClosedRange<CGFloat>) -> [CGFloat] {
        var out = values
        for i in out.indices.dropFirst() { out[i] = max(out[i], out[i - 1] + gap) }
        var limit = range.upperBound
        for i in out.indices.reversed() {
            out[i] = min(out[i], limit)
            limit = out[i] - gap
        }
        return out
    }
}

/// The pointer's line and tooltip, on their own so that moving the pointer doesn't draw the chart again.
private struct SideBySideHover: View {
    let frame: CGRect
    let bounds: CGSize
    let proxy: ChartProxy
    let read: (Double, Double) -> SideBySideChart.Reading?

    @State private var reading: SideBySideChart.Reading?
    @State private var tipSize = CGSize.zero
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.clear).contentShape(Rectangle())
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                .onContinuousHover { phase in
                    guard case .active(let place) = phase, frame.contains(place) || frame.width > 0 else { reading = nil; return }
                    guard let x: Double = proxy.value(atX: place.x), let near: Double = proxy.value(atX: place.x + 5) else { reading = nil; return }
                    reading = read(x, abs(near - x))
                }
            if let reading, let position = proxy.position(forX: reading.x) {
                let x = frame.minX + position
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: frame.height).offset(x: x, y: frame.minY)
                    .allowsHitTesting(false)
                tip(reading)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { tipSize = $0 }
                    // Beside the pointer, on whichever side has room.
                    .offset(x: x + 12 + tipSize.width <= bounds.width ? x + 12 : max(0, x - 12 - tipSize.width), y: frame.minY)
                    .allowsHitTesting(false)
            }
        }
    }

    private func tip(_ reading: SideBySideChart.Reading) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(reading.title).font(AppTypography.metadata.weight(.semibold))
            ForEach(reading.rows) { row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(SideBySideColors.color(row.slot, scheme: colorScheme)).frame(width: 8, height: 8)
                    Text(row.name).font(AppTypography.compactMetadata).lineLimit(1)
                    Spacer(minLength: 10)
                    Text(row.value).font(AppTypography.compactMetadata.monospacedDigit())
                }
            }
            ForEach(reading.notes, id: \.self) { Text($0).font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: 260, alignment: .leading)
        .fixedSize()
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(.separator.opacity(0.5)) }
    }
}

/// Five of the ranking chart's colours, chosen so that no two of them are close.
enum SideBySideColors {
    private static let slots = [0, 2, 1, 3, 6]
    static func color(_ slot: Int, scheme: ColorScheme) -> Color { RankBumpColors.color(slots[slot % slots.count], scheme: scheme) }
}

// MARK: - Making the plots

extension SideBySide {
    enum Alignment: String, Codable, CaseIterable, Identifiable, Sendable {
        case date, firstPlay
        var id: Self { self }
        var label: String { self == .date ? "By date" : "Since first play" }
    }

    private static let day = 86400.0
    private static let samples = 260

    /// Running totals. Each line is drawn from evenly spaced readings (a long history has far more plays than the chart has points);
    /// the dots sit on the exact play each milestone was reached.
    static func totalsPlot(_ comparison: Comparison, alignment: Alignment, calendar: Calendar = AppCalendars.listening) -> SideBySideChart.Plot {
        let now = comparison.now
        func x(_ date: Date, _ series: Series) -> Double { alignment == .date ? date.timeIntervalSinceReferenceDate : date.timeIntervalSince(series.first) }
        let lines = comparison.series.map { series -> SideBySideChart.Line in
            let span = max(1, now.timeIntervalSince(series.first))
            var points = (0...samples).map { step -> SideBySideChart.Point in
                let date = series.first.addingTimeInterval(span * Double(step) / Double(samples))
                return .init(x: x(date, series), y: Double(series.total(at: date)))
            }
            // The last reading is the whole total, whatever rounding did to its time.
            points[samples] = .init(x: x(now, series), y: Double(series.times.count))
            return .init(id: series.id, name: series.item.name, slot: series.item.slot, points: points,
                         marks: series.milestones.map { .init(x: x($0.date, series), y: Double($0.plays)) })
        }
        let first = comparison.series.map(\.first).min() ?? now
        let span = max(day, now.timeIntervalSince(first))
        if alignment == .date {
            return .init(lines: lines, domain: first.timeIntervalSinceReferenceDate...(first.timeIntervalSinceReferenceDate + span), ticks: dateTicks(from: first, to: now, calendar: calendar))
        }
        return .init(lines: lines, domain: 0...span, ticks: ageTicks(days: span / day).map { .init(x: $0.x * day, label: $0.label) })
    }

    /// Plays each month. `only` draws one item, for a row of its own, on the scale and stretch of time all of them share.
    static func monthsPlot(
        _ comparison: Comparison, alignment: Alignment, smoothing: Smoothing, only: String? = nil, bars: Bool = false, swaps: SwapPair? = nil,
        calendar: Calendar = AppCalendars.listening
    ) -> SideBySideChart.Plot {
        let all = comparison.series.map { series in
            SideBySideChart.Line(id: series.id, name: series.item.name, slot: series.item.slot, points: monthly(series, in: comparison, smoothing: smoothing).map {
                .init(x: Double($0.month - (alignment == .date ? 0 : series.firstMonth)), y: $0.plays)
            })
        }
        let xs = all.flatMap(\.points).map(\.x)
        let low = xs.min() ?? 0, high = max(xs.max() ?? 1, low + 1)
        let edge = bars ? 0.5 : 0
        let ticks: [SideBySideChart.Tick] = alignment == .date
            ? monthTicks(comparison.monthStarts, from: Int(low), through: Int(high), calendar: calendar)
            : ageTicks(days: high * 30.44).map { .init(x: ($0.x / 30.44).rounded(), label: $0.label) }.filter { $0.x >= low && $0.x <= high }
        // Swaps are stretches of the calendar, so they fit only a chart by date, and only the rows of the two they are about.
        let isShown = alignment == .date && (only.map { swaps?.ids.contains($0) == true } ?? true)
        let bands = (isShown ? swaps?.swaps ?? [] : []).compactMap { swap -> SideBySideChart.Band? in
            let from = max(low, Double(swap.from)), through = min(high, Double(swap.through))
            return from < through ? .init(from: from, through: through, slot: swap.riser.slot) : nil
        }
        return .init(lines: only.map { id in all.filter { $0.id == id } } ?? all, domain: (low - edge)...(high + edge), ticks: ticks, bars: bars, top: all.flatMap(\.points).map(\.y).max(), bands: bands)
    }

    /// Each January 1, or months when there are fewer than three to show.
    static func dateTicks(from start: Date, to end: Date, calendar: Calendar) -> [SideBySideChart.Tick] {
        var months: [Date] = []
        if let first = calendar.dateInterval(of: .month, for: start)?.start {
            while let next = calendar.date(byAdding: .month, value: months.count, to: first), next <= end { months.append(next) }
        }
        return monthTicks(months, from: 0, through: months.count - 1, calendar: calendar)
            .map { .init(x: months[Int($0.x)].timeIntervalSinceReferenceDate, label: $0.label) }
            .filter { $0.x >= start.timeIntervalSinceReferenceDate }
    }

    private static func monthTicks(_ months: [Date], from low: Int, through high: Int, calendar: Calendar) -> [SideBySideChart.Tick] {
        guard low <= high, months.indices.contains(low), months.indices.contains(high) else { return [] }
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        let years = (low...high).filter { calendar.component(.month, from: months[$0]) == 1 }
        if years.count >= 3 {
            let step = (years.count + 9) / 10
            return years.enumerated().filter { $0.offset % step == 0 }.map { .init(x: Double($0.element), label: months[$0.element].formatted(style.year())) }
        }
        let step = max(1, (high - low) / 6)
        return stride(from: low, through: high, by: step).map { .init(x: Double($0), label: months[$0].formatted(style.month(.abbreviated).year(.twoDigits))) }
    }

    /// Days since the first play, in years, months or days. x is in days.
    static func ageTicks(days: Double) -> [SideBySideChart.Tick] {
        let (unit, word): (Double, String) = days >= 730 ? (365.2425, "year") : days >= 90 ? (30.44, "month") : (1, "day")
        let step = max(1, (days / unit / 8).rounded(.up))
        return stride(from: 0, through: days / unit, by: step).map { .init(x: $0 * unit, label: $0 == 0 ? "First play" : counted(Int($0), word)) }
    }

    static func counted(_ n: Int, _ word: String) -> String { "\(n.formatted()) \(word)\(n == 1 ? "" : "s")" }

    // MARK: - Reading a plot

    static func totalsReading(_ comparison: Comparison, alignment: Alignment, x: Double, tolerance: Double) -> SideBySideChart.Reading? {
        var rows: [(plays: Int, row: SideBySideChart.Reading.Row)] = [], notes: [String] = []
        for series in comparison.series {
            let date = alignment == .date ? Date(timeIntervalSinceReferenceDate: x) : series.first.addingTimeInterval(x)
            guard date <= comparison.now.addingTimeInterval(1), date >= series.first else { continue }
            let plays = series.total(at: date)
            rows.append((plays, .init(id: series.id, name: series.item.name, slot: series.item.slot, value: plays.formatted())))
            for reached in series.milestones where abs(reached.date.timeIntervalSince(date)) <= tolerance {
                notes.append("\(series.item.name) reached \(reached.plays.formatted()) on \(dayText(reached.date))")
            }
        }
        guard !rows.isEmpty else { return nil }
        let title = alignment == .date ? dayText(Date(timeIntervalSinceReferenceDate: x)) : ageText(days: x / day)
        return .init(x: x, title: title, rows: rows.sorted { $0.plays > $1.plays }.map(\.row), notes: notes)
    }

    static func monthsReading(_ comparison: Comparison, alignment: Alignment, smoothing: Smoothing, only: String? = nil, swaps: SwapPair? = nil, x: Double) -> SideBySideChart.Reading? {
        let column = Int(x.rounded())
        var rows: [(plays: Double, row: SideBySideChart.Reading.Row)] = []
        for series in comparison.series where only == nil || only == series.id {
            let month = alignment == .date ? column : column + series.firstMonth
            guard let point = monthly(series, in: comparison, smoothing: smoothing).first(where: { $0.month == month }) else { continue }
            let value = smoothing == .none ? Int(point.plays).formatted() : point.plays.formatted(.number.precision(.fractionLength(1)))
            rows.append((point.plays, .init(id: series.id, name: series.item.name, slot: series.item.slot, value: value)))
        }
        guard !rows.isEmpty else { return nil }
        let title: String
        if alignment == .firstPlay {
            title = smoothing == .none ? "Month \(column + 1)" : "Months \(max(1, column + 2 - smoothing.rawValue)) to \(column + 1)"
        } else {
            let running = column == comparison.monthStarts.count - 1 ? " so far" : ""
            title = smoothing == .none ? monthText(comparison.monthStarts[column]) + running
                : "\(monthText(comparison.monthStarts[column - smoothing.rawValue + 1])) to \(monthText(comparison.monthStarts[column]))"
        }
        let swap = alignment == .date ? swaps?.swaps.first { Double($0.from) <= x && x <= Double($0.through) } : nil
        return .init(x: Double(column), title: title, rows: rows.sorted { $0.plays > $1.plays }.map(\.row), notes: swap.map { ["\($0.riser.name) rising, \($0.faller.name) falling"] } ?? [])
    }

    private static func style() -> Date.FormatStyle {
        let calendar = AppCalendars.listening
        return Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
    }
    static func dayText(_ date: Date) -> String { date.formatted(style().month(.abbreviated).day().year()) }
    static func monthText(_ date: Date) -> String { date.formatted(style().month(.abbreviated).year()) }

    static func ageText(days: Double) -> String {
        if days < 1 { return "The first day" }
        let whole = Int(days)
        if whole < 60 { return "\(counted(whole, "day")) after the first play" }
        let months = Int(days / 30.44)
        if months < 24 { return "\(counted(months, "month")) after the first play" }
        return "\(counted(months / 12, "year"))\(months % 12 == 0 ? "" : ", \(counted(months % 12, "month"))") after the first play"
    }
}
