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
        /// Shown at the line's end.
        var imageURL: String?
        var entity = TopChartsEntity.artist

        /// Between two points, on the straight line that joins them; nil off either end.
        func height(at x: Double) -> Double? {
            guard let first = points.first, let last = points.last, x >= first.x, x <= last.x else { return nil }
            var low = 0, high = points.count - 1
            while high - low > 1 {
                let middle = (low + high) / 2
                if points[middle].x <= x { low = middle } else { high = middle }
            }
            let (a, b) = (points[low], points[high])
            return b.x > a.x ? a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) : a.y
        }
    }

    /// Neighbouring months won by the same one, on the strip under the chart.
    struct Run: Hashable, Sendable {
        let from: Double
        let through: Double
        /// nil for months that were tied.
        let id: String?
        let slot: Int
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

    /// Every play in the history, as a grey dashed line. It would flatten all the others on their scale, so its points are already divided
    /// by `divisor`, a whole number: one scale for everything, and a line whose shape is what counts.
    struct Library: Sendable {
        let points: [Point]
        let divisor: Int
    }

    struct Plot: Sendable {
        let lines: [Line]
        let domain: ClosedRange<Double>
        let ticks: [Tick]
        var bars = false
        /// The top of the scale; nil for the highest value drawn. Separate rows share one.
        var top: Double?
        var bands: [Band] = []
        var library: Library?
        /// Who won each month. nil where that isn't shown, so there is no strip; in rows, only the months that row's item won.
        var ribbon: [Run]?

        var highest: Double { lines.flatMap(\.points).map(\.y).max() ?? 0 }
    }

    /// What the pointer reads at a position: a heading, a value for each line, and anything reached there.
    struct Reading {
        struct Row: Identifiable {
            let id: String
            let name: String
            /// nil for the full library, which has no colour.
            let slot: Int?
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
    /// Playing from the beginning: the chart draws only its axes, and a layer over it everything that moves.
    var replay: SideBySideReplay?
    var leads: [SideBySide.Lead] = []
    var isTotal = false
    var when: (Double) -> String = { _ in "" }
    let describe: (String) -> String
    /// `tolerance` is a few points of the chart's width, as an amount of x.
    let read: (_ x: Double, _ tolerance: Double) -> Reading?

    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 0

    private static let nameWidth: CGFloat = 146
    private static let pictureWidth: CGFloat = 34
    static let nameHeight: CGFloat = 25
    /// The strip starts this far down the room under zero.
    static let ribbonGap = 0.3
    private static let libraryID = "library"
    private var showsNames: Bool { namesLines && width >= 620 }
    private var endWidth: CGFloat { !namesLines ? 0 : showsNames ? Self.nameWidth : Self.pictureWidth }
    private var floor: Double { plot.ribbon == nil ? 0 : -scaleTop * (plot.bars ? 0.2 : 0.07) }
    private var scaleTop: Double { max(1, (plot.top ?? plot.highest) * 1.05) }

    var body: some View {
        Chart {
            if replay == nil { marks } else { RectangleMark(xStart: .value("When", plot.domain.lowerBound), xEnd: .value("When", plot.domain.upperBound), yStart: .value("Plays", 0), yEnd: .value("Plays", scaleTop)).foregroundStyle(.clear) }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: plot.domain)
        .chartYScale(domain: floor...scaleTop)
        .chartXAxis {
            AxisMarks(values: showsTimes ? plot.ticks.map(\.x) : []) { value in
                AxisTick().foregroundStyle(.quaternary)
                AxisValueLabel(anchor: value.index == 0 && isAtStart(plot.ticks.first) ? .topLeading : .top) { if let tick = plot.ticks[safe: value.index] { Text(tick.label) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: plot.bars ? 2 : 5)) { value in
                // Below zero is only the strip.
                if let plays = value.as(Double.self), plays >= 0 {
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { Text(plays.formatted(.number.precision(.fractionLength(0...1)))) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let frame = geo[anchor]
                    ZStack(alignment: .topLeading) {
                        if let replay { replayLayer(replay, frame) } else if namesLines { names(proxy, frame) }
                        if !isPicture, replay == nil { SideBySideHover(frame: frame, bounds: geo.size, proxy: proxy, read: read) }
                    }
                }
            }
        }
        .padding(.trailing, endWidth)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((plot.lines.map { describe($0.id) } + (plot.library == nil ? [] : ["\(SideBySide.libraryName), as a dashed line"])).joined(separator: ". "))
    }

    @ChartContentBuilder
    private var marks: some ChartContent {
        ForEach(plot.bands, id: \.self) { band in
            let color = SideBySideColors.color(band.slot, scheme: colorScheme)
            RectangleMark(xStart: .value("When", band.from + 0.08), xEnd: .value("When", band.through - 0.08), yStart: .value("Plays", 0), yEnd: .value("Plays", scaleTop))
                .foregroundStyle(color.opacity(colorScheme == .dark ? 0.26 : 0.18))
            RectangleMark(xStart: .value("When", band.from + 0.08), xEnd: .value("When", band.through - 0.08), yStart: .value("Plays", scaleTop * (plot.bars ? 0.95 : 0.985)), yEnd: .value("Plays", scaleTop))
                .foregroundStyle(color)
        }
        ForEach(plot.ribbon ?? [], id: \.self) { run in
            RectangleMark(xStart: .value("When", run.from), xEnd: .value("When", run.through), yStart: .value("Plays", floor), yEnd: .value("Plays", floor * Self.ribbonGap)).foregroundStyle(ribbonColor(run))
        }
        if !plot.bars { libraryMarks }
        ForEach(ordered) { line in
            let color = color(line)
            if !plot.bars, glows(line) {
                ForEach(line.points, id: \.x) { point in
                    AreaMark(x: .value("When", point.x), yStart: .value("Plays", 0), yEnd: .value("Plays", point.y)).foregroundStyle(LinearGradient(gradient: SideBySideColors.glow(color), startPoint: .top, endPoint: .bottom))
                }
            }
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
        // Bars would hide it.
        if plot.bars { libraryMarks }
    }

    /// The line brought forward, unless the swaps have chosen their own.
    private func glows(_ line: Line) -> Bool { focus == line.id && paired == nil }

    private func ribbonColor(_ run: Run) -> Color {
        guard let id = run.id else { return Color.secondary.opacity(0.3) }
        return (paired?.contains(id) ?? (focus == nil || focus == id)) ? SideBySideColors.color(run.slot, scheme: colorScheme) : Color.secondary.opacity(0.18)
    }

    private var libraryMarks: some ChartContent {
        ForEach(plot.library?.points ?? [], id: \.x) { point in
            LineMark(x: .value("When", point.x), y: .value("Plays", point.y), series: .value("Item", Self.libraryID))
                .foregroundStyle(SideBySideColors.library).lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 4]))
        }
    }

    private func isAtStart(_ tick: Tick?) -> Bool { tick.map { $0.x <= plot.domain.lowerBound } ?? false }

    private func isForward(_ line: Line) -> Bool { paired?.contains(line.id) ?? (focus == nil || focus == line.id) }

    /// Lines in the background first, and the one brought forward last, over the others.
    private var ordered: [Line] { plot.lines.filter { !isForward($0) } + plot.lines.filter { isForward($0) && $0.id != focus } + plot.lines.filter { isForward($0) && $0.id == focus } }

    private func color(_ line: Line) -> Color {
        isForward(line) ? SideBySideColors.color(line.slot, scheme: colorScheme) : Color.secondary.opacity(0.35)
    }

    private func names(_ proxy: ChartProxy, _ frame: CGRect) -> some View {
        let library = plot.library.map { [Line(id: Self.libraryID, name: SideBySide.libraryName, slot: 0, points: $0.points)] } ?? []
        let ends = (plot.lines + library).compactMap { line -> (line: Line, x: CGFloat, y: CGFloat)? in
            guard let last = line.points.last, let x = proxy.position(forX: last.x), let y = proxy.position(forY: last.y) else { return nil }
            return (line, frame.minX + x, frame.minY + y)
        }.sorted { $0.y < $1.y }
        let heights = Self.spread(ends.map(\.y), gap: Self.nameHeight, within: frame.minY...frame.maxY)
        return ForEach(Array(ends.enumerated()), id: \.element.line.id) { index, end in
            endLabel(end.line).offset(x: end.x + 7, y: heights[index] - Self.nameHeight / 2)
        }
        .allowsHitTesting(false)
    }

    /// A line's picture, ringed in its colour, and its name where there is room. `value` is what a replay has got to.
    private func endLabel(_ line: Line, value: String? = nil) -> some View {
        let isLibrary = line.id == Self.libraryID, isForward = isForward(line), side: CGFloat = focus == line.id ? 25 : 21
        return HStack(spacing: 5) {
            Group {
                if isLibrary { SideBySideDash(width: 14) } else {
                    EntityThumbnail(url: line.imageURL, entity: line.entity).frame(width: side, height: side)
                        .background(Color(nsColor: .windowBackgroundColor)).clipShape(Circle())
                        .opacity(isForward ? 1 : 0.45)
                        .overlay { Circle().strokeBorder(color(line), lineWidth: 2) }
                }
            }
            .frame(width: 25)
            if let value { Text(value).font(AppTypography.compactMetadata.weight(.semibold).monospacedDigit()).foregroundStyle(isForward ? .primary : .secondary).fixedSize() }
            if showsNames { Text(line.name).font(AppTypography.compactMetadata).foregroundStyle(!isLibrary && isForward ? .primary : .secondary).lineLimit(1).truncationMode(.tail) }
        }
        .frame(width: showsNames ? Self.nameWidth - 8 : nil, height: Self.nameHeight, alignment: .leading)
    }

    private func replayLayer(_ replay: SideBySideReplay, _ frame: CGRect) -> some View {
        SideBySideReplayLayer(
            replay: replay, plot: plot, frame: frame, floor: floor, top: scaleTop, leads: leads, isTotal: isTotal, when: when, color: color, ribbonColor: ribbonColor, glows: glows,
            label: { AnyView(endLabel($0, value: $1)) }, ordered: ordered
        )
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
                    if let slot = row.slot { RoundedRectangle(cornerRadius: 2).fill(SideBySideColors.color(slot, scheme: colorScheme)).frame(width: 8, height: 8) } else { SideBySideDash(width: 8) }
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
    static let library = Color.secondary
    /// Under the line brought forward.
    static func glow(_ color: Color) -> Gradient { Gradient(colors: [color.opacity(0.32), color.opacity(0.02)]) }
}

/// The full library's mark beside its name: a piece of its dashed line.
struct SideBySideDash: View {
    var width: CGFloat = 12
    var thickness: CGFloat = 1.5
    var color = SideBySideColors.library

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: thickness / 2))
            path.addLine(to: CGPoint(x: width, y: thickness / 2))
        }
        .stroke(color, style: StrokeStyle(lineWidth: thickness, dash: [width * 0.4, width * 0.2]))
        .frame(width: width, height: thickness)
        .accessibilityHidden(true)
    }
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
    /// `library` adds the line of every play, by date only: since first play, one moment is a different date for each line.
    static func totalsPlot(_ comparison: Comparison, alignment: Alignment, library: Bool = false, calendar: Calendar = AppCalendars.listening) -> SideBySideChart.Plot {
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
                         marks: series.milestones.map { .init(x: x($0.date, series), y: Double($0.plays)) }, imageURL: series.imageURL, entity: series.item.kind.searchKind.entity)
        }
        let first = comparison.series.map(\.first).min() ?? now
        let span = max(day, now.timeIntervalSince(first))
        if alignment == .date {
            // From where the chart starts, with the plays there were by then.
            let every = library ? comparison.library.map { all in
                (0...samples).map { step -> SideBySideChart.Point in
                    let date = step == samples ? now : first.addingTimeInterval(span * Double(step) / Double(samples))
                    return .init(x: date.timeIntervalSinceReferenceDate, y: Double(all.total(at: date)))
                }
            } : nil
            let start = first.timeIntervalSinceReferenceDate
            return .init(lines: lines, domain: start...(start + span), ticks: dateTicks(from: first, to: now, calendar: calendar),
                         library: every.map { scaled($0, under: lines.flatMap(\.points).map(\.y).max() ?? 0) })
        }
        return .init(lines: lines, domain: 0...span, ticks: ageTicks(days: span / day).map { .init(x: $0.x * day, label: $0.label) })
    }

    /// The full library's points, made small enough for the highest of the others. Never made larger.
    static func scaled(_ points: [SideBySideChart.Point], under top: Double) -> SideBySideChart.Library {
        let divisor = max(1, ((points.map(\.y).max() ?? 0) / max(top, 1) - 1e-9).rounded(.up))
        return .init(points: points.map { .init(x: $0.x, y: $0.y / divisor) }, divisor: Int(divisor))
    }

    /// Plays each month. `only` draws one item, for a row of its own, on the scale and stretch of time all of them share.
    static func monthsPlot(
        _ comparison: Comparison, alignment: Alignment, smoothing: Smoothing, only: String? = nil, bars: Bool = false, swaps: SwapPair? = nil, library: Bool = false,
        calendar: Calendar = AppCalendars.listening
    ) -> SideBySideChart.Plot {
        let all = comparison.series.map { series in
            SideBySideChart.Line(id: series.id, name: series.item.name, slot: series.item.slot, points: monthly(series, in: comparison, smoothing: smoothing).map {
                .init(x: Double($0.month - (alignment == .date ? 0 : series.firstMonth)), y: $0.plays)
            }, imageURL: series.imageURL, entity: series.item.kind.searchKind.entity)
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
        let top = all.flatMap(\.points).map(\.y).max()
        let every = library && alignment == .date ? comparison.library.map { series in
            monthly(series, in: comparison, smoothing: smoothing).map { SideBySideChart.Point(x: Double($0.month), y: $0.plays) }.filter { $0.x >= low && $0.x <= high }
        } : nil
        return .init(lines: only.map { id in all.filter { $0.id == id } } ?? all, domain: (low - edge)...(high + edge), ticks: ticks, bars: bars, top: top, bands: bands,
                     library: every.map { scaled($0, under: top ?? 0) }, ribbon: score(comparison, alignment: alignment).map { ribbon($0, comparison, only: only, within: (low - edge)...(high + edge)) })
    }

    /// The score as runs of months, each month as wide as a month: half of it either side of its place on the chart.
    static func ribbon(_ score: Score, _ comparison: Comparison, only: String?, within domain: ClosedRange<Double>) -> [SideBySideChart.Run] {
        var runs: [SideBySideChart.Run] = []
        for cell in score.cells where only == nil || cell.winner == only {
            let from = max(domain.lowerBound, Double(cell.column) - 0.5), through = min(domain.upperBound, Double(cell.column) + 0.5)
            guard from < through else { continue }
            if let last = runs.last, last.id == cell.winner, last.through == from { runs[runs.count - 1] = .init(from: last.from, through: through, id: last.id, slot: last.slot); continue }
            runs.append(.init(from: from, through: through, id: cell.winner, slot: comparison.series.first { $0.id == cell.winner }?.item.slot ?? 0))
        }
        return runs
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

    static func totalsReading(_ comparison: Comparison, alignment: Alignment, library: Bool = false, x: Double, tolerance: Double) -> SideBySideChart.Reading? {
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
        // Last whatever it is, with its real figure.
        let every = library && alignment == .date ? comparison.library.map { libraryRow($0.total(at: Date(timeIntervalSinceReferenceDate: x)).formatted()) } : nil
        let title = alignment == .date ? dayText(Date(timeIntervalSinceReferenceDate: x)) : ageText(days: x / day)
        return .init(x: x, title: title, rows: rows.sorted { $0.plays > $1.plays }.map(\.row) + [every].compactMap(\.self), notes: notes)
    }

    private static func libraryRow(_ value: String) -> SideBySideChart.Reading.Row { .init(id: "library", name: libraryName, slot: nil, value: value) }

    static func monthsReading(_ comparison: Comparison, alignment: Alignment, smoothing: Smoothing, only: String? = nil, swaps: SwapPair? = nil, library: Bool = false, x: Double) -> SideBySideChart.Reading? {
        let column = Int(x.rounded())
        var rows: [(plays: Double, row: SideBySideChart.Reading.Row)] = []
        func text(_ plays: Double) -> String { smoothing == .none ? Int(plays).formatted() : plays.formatted(.number.precision(.fractionLength(1))) }
        for series in comparison.series where only == nil || only == series.id {
            let month = alignment == .date ? column : column + series.firstMonth
            guard let point = monthly(series, in: comparison, smoothing: smoothing).first(where: { $0.month == month }) else { continue }
            rows.append((point.plays, .init(id: series.id, name: series.item.name, slot: series.item.slot, value: text(point.plays))))
        }
        guard !rows.isEmpty else { return nil }
        let every = library && alignment == .date ? comparison.library.flatMap { all in monthly(all, in: comparison, smoothing: smoothing).first { $0.month == column } } : nil
        let title: String
        if alignment == .firstPlay {
            title = smoothing == .none ? "Month \(column + 1)" : "Months \(max(1, column + 2 - smoothing.rawValue)) to \(column + 1)"
        } else {
            let running = column == comparison.monthStarts.count - 1 ? " so far" : ""
            title = smoothing == .none ? monthText(comparison.monthStarts[column]) + running
                : "\(monthText(comparison.monthStarts[column - smoothing.rawValue + 1])) to \(monthText(comparison.monthStarts[column]))"
        }
        let swap = alignment == .date ? swaps?.swaps.first { Double($0.from) <= x && x <= Double($0.through) } : nil
        // By the exact plays, which an average on the chart doesn't show.
        let won = only == nil ? score(comparison, alignment: alignment)?.cells.first { $0.column == column } : nil
        let month = alignment == .date ? monthText(comparison.monthStarts[column]) : "month \(column + 1)"
        let wonText = won.map { cell in
            comparison.series.first { $0.id == cell.winner }.map { "\($0.item.name) won \(month) with \(counted(cell.plays, "play"))" } ?? "A tie in \(month), with \(counted(cell.plays, "play")) each"
        }
        return .init(x: Double(column), title: title, rows: rows.sorted { $0.plays > $1.plays }.map(\.row) + (every.map { [libraryRow(text($0.plays))] } ?? []), notes: [wonText, swap.map { "\($0.riser.name) rising, \($0.faller.name) falling" }].compactMap(\.self))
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
