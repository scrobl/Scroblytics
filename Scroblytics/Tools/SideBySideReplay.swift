import SwiftUI

/// A run through the comparison from its beginning: the lines draw themselves, and what they are called rides on their ends.
struct SideBySideReplay: Equatable {
    var start = Date()
    /// Moves in steps instead of gliding, for those who asked the Mac for less motion.
    var isStepped = false
    /// Held at one point, for a picture of it.
    var frozen: Double?

    static let seconds = 10.0
    /// How long the end stays up before the chart is itself again.
    static let rest = 1.5

    /// How far along, from 0; past 1 while the end stays up.
    func progress(at date: Date) -> Double {
        if let frozen { return frozen }
        let along = max(0, date.timeIntervalSince(start) / Self.seconds)
        return isStepped ? (along * 12).rounded(.down) / 12 : along
    }

    static func x(_ progress: Double, in domain: ClosedRange<Double>) -> Double {
        domain.lowerBound + (domain.upperBound - domain.lowerBound) * min(1, max(0, progress))
    }
}

/// Everything that moves during a replay, drawn over a chart that shows only its axes: Swift Charts isn't made to draw 60 times a second.
struct SideBySideReplayLayer: View {
    let replay: SideBySideReplay
    let plot: SideBySideChart.Plot
    let frame: CGRect
    /// The scale's ends, as the chart has them.
    let floor: Double
    let top: Double
    let leads: [SideBySide.Lead]
    let isTotal: Bool
    let when: (Double) -> String
    let color: (SideBySideChart.Line) -> Color
    let ribbonColor: (SideBySideChart.Run) -> Color
    let glows: (SideBySideChart.Line) -> Bool
    let label: (SideBySideChart.Line, String?) -> AnyView
    let ordered: [SideBySideChart.Line]

    @Environment(\.colorScheme) private var colorScheme

    private func px(_ x: Double) -> CGFloat { frame.minX + frame.width * (x - plot.domain.lowerBound) / (plot.domain.upperBound - plot.domain.lowerBound) }
    private func py(_ y: Double) -> CGFloat { frame.maxY - frame.height * (y - floor) / (top - floor) }

    var body: some View {
        // Made once; each frame only shows more of them.
        let lines = ordered.map { (line: $0, path: path($0.points)) }, library = plot.library.map { path($0.points) }
        SwiftUI.TimelineView(.animation(paused: replay.frozen != nil)) { context in
            let progress = replay.progress(at: context.date), x = SideBySideReplay.x(progress, in: plot.domain)
            ZStack(alignment: .topLeading) {
                Canvas { canvas, _ in draw(lines, library, through: x, in: &canvas) }
                if !plot.bars {
                    ForEach(ends(progress), id: \.line.id) { end in
                        label(end.line, value(end.value)).offset(x: px(end.x) + 7, y: end.y)
                    }
                }
                callout(x)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func value(_ y: Double) -> String { Int(y.rounded()).formatted() }

    private func path(_ points: [SideBySideChart.Point]) -> Path {
        Path { path in path.addLines(points.map { CGPoint(x: px($0.x), y: py($0.y)) }) }
    }

    private func draw(_ lines: [(line: SideBySideChart.Line, path: Path)], _ library: Path?, through x: Double, in canvas: inout GraphicsContext) {
        canvas.clip(to: Path(CGRect(x: frame.minX - 4, y: frame.minY - 4, width: px(x) - frame.minX + 4, height: frame.height + 8)))
        func fill(_ from: Double, _ to: Double, _ bottom: Double, _ height: Double, _ color: Color) {
            canvas.fill(Path(CGRect(x: px(from), y: py(height), width: px(to) - px(from), height: py(bottom) - py(height))), with: .color(color))
        }
        for band in plot.bands {
            let color = SideBySideColors.color(band.slot, scheme: colorScheme)
            fill(band.from + 0.08, band.through - 0.08, 0, top, color.opacity(colorScheme == .dark ? 0.26 : 0.18))
            fill(band.from + 0.08, band.through - 0.08, top * (plot.bars ? 0.95 : 0.985), top, color)
        }
        for run in plot.ribbon ?? [] { fill(run.from, run.through, floor, floor * SideBySideChart.ribbonGap, ribbonColor(run)) }
        let dashes = StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 4])
        if let library, !plot.bars { canvas.stroke(library, with: .color(SideBySideColors.library), style: dashes) }
        for (line, path) in lines {
            if plot.bars {
                for point in line.points { fill(point.x - 0.38, point.x + 0.38, 0, point.y, color(line)) }
                continue
            }
            if glows(line), let first = line.points.first, let last = line.points.last {
                var area = path
                area.addLine(to: CGPoint(x: px(last.x), y: py(0)))
                area.addLine(to: CGPoint(x: px(first.x), y: py(0)))
                canvas.fill(area, with: .linearGradient(SideBySideColors.glow(color(line)), startPoint: CGPoint(x: 0, y: frame.minY), endPoint: CGPoint(x: 0, y: py(0))))
            }
            canvas.stroke(path, with: .color(color(line)), style: StrokeStyle(lineWidth: glows(line) ? 3 : 2, lineJoin: .round))
            for mark in line.marks { canvas.fill(Path(ellipseIn: CGRect(x: px(mark.x) - 4, y: py(mark.y) - 4, width: 8, height: 8)), with: .color(color(line))) }
        }
        if let library, plot.bars { canvas.stroke(library, with: .color(SideBySideColors.library), style: dashes) }
    }

    private struct End {
        let line: SideBySideChart.Line
        let x: Double
        let value: Double
        /// The top of its label.
        let y: CGFloat
    }

    /// Where each line has got to. Labels are kept apart as at the end of the chart; two that change places do so over a moment, by taking
    /// the average of where they were in the last few hundredths.
    private func ends(_ progress: Double) -> [End] {
        func tips(_ progress: Double) -> [(line: SideBySideChart.Line, x: Double, value: Double)] {
            let x = SideBySideReplay.x(progress, in: plot.domain)
            return plot.lines.compactMap { line in
                guard let first = line.points.first, let last = line.points.last, x >= first.x else { return nil }
                return line.height(at: min(x, last.x)).map { (line, min(x, last.x), $0) }
            }
        }
        var moved: [String: (sum: CGFloat, count: CGFloat)] = [:]
        for step in 0..<8 {
            let there = tips(progress - Double(step) * 0.004).sorted { $0.value > $1.value }
            let spread = SideBySideChart.spread(there.map { py($0.value) }, gap: SideBySideChart.nameHeight, within: frame.minY...frame.maxY)
            for (index, tip) in there.enumerated() {
                let known = moved[tip.line.id] ?? (0, 0)
                moved[tip.line.id] = (known.sum + spread[index] - py(tip.value), known.count + 1)
            }
        }
        return tips(progress).map { tip in
            let move = moved[tip.line.id].map { $0.sum / $0.count } ?? 0
            return End(line: tip.line, x: tip.x, value: tip.value, y: py(tip.value) + move - SideBySideChart.nameHeight / 2)
        }
    }

    /// Low down, since whoever it is about is at the top.
    @ViewBuilder
    private func callout(_ x: Double) -> some View {
        let shown = (plot.domain.upperBound - plot.domain.lowerBound) * 0.16
        if !plot.bars, let lead = leads.last(where: { $0.x <= x }), x - lead.x < shown, let line = plot.lines.first(where: { $0.id == lead.id }) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(SideBySideColors.color(line.slot, scheme: colorScheme)).frame(width: 10, height: 10)
                Text("\(line.name) \(isTotal ? "takes the lead" : "moves to the top"), \(when(lead.x))").font(AppTypography.compactTitle).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().stroke(SideBySideColors.color(line.slot, scheme: colorScheme).opacity(0.7)) }
            .frame(width: frame.width).offset(x: frame.minX, y: py(0) - 38)
        }
    }
}

/// Above the chart: the months each has won, and the button that plays it all from the beginning. During a replay the score counts up.
struct SideBySideScoreboard: View {
    let comparison: SideBySide.Comparison
    /// nil where months aren't what the chart shows.
    let score: SideBySide.Score?
    let domain: ClosedRange<Double>
    let replay: SideBySideReplay?
    let when: (Double) -> String
    let onReplay: () -> Void
    let onStop: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let replay {
                SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 20, paused: replay.frozen != nil)) { context in
                    let x = SideBySideReplay.x(replay.progress(at: context.date), in: domain)
                    HStack(alignment: .center, spacing: 14) {
                        tally(through: x)
                        Text(when(x)).font(AppTypography.statValue.weight(.semibold)).fixedSize()
                    }
                }
                Button(action: onStop) { Label("Stop", systemImage: "stop.fill") }.help("Stop the replay and show the whole chart")
            } else {
                tally(through: .infinity)
                Button(action: onReplay) { Label("Replay", systemImage: "play.fill") }
                    .help("Watch the lines draw themselves from the beginning, with each change at the top called out")
            }
        }
    }

    @ViewBuilder
    private func tally(through x: Double) -> some View {
        if let score, !score.cells.isEmpty {
            AskFlowLayout(spacing: 14) {
                Text("Months won").font(AppTypography.metadata).foregroundStyle(.secondary).frame(height: 24)
                ForEach(comparison.series) { series in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(SideBySideColors.color(series.item.slot, scheme: colorScheme)).frame(width: 10, height: 10)
                        Text(series.item.name).font(AppTypography.metadata).lineLimit(1).frame(maxWidth: 170, alignment: .leading).fixedSize()
                        Text(score.wins(series.id, through: x).formatted()).font(AppTypography.statValue.bold())
                    }
                    .frame(height: 24)
                }
                let ties = score.ties()
                if ties > 0 {
                    HStack(spacing: 5) {
                        Text("Tied").font(AppTypography.metadata).foregroundStyle(.secondary)
                        Text(score.ties(through: x).formatted()).font(AppTypography.statValue).foregroundStyle(.secondary)
                    }
                    .frame(height: 24)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("How many months each was the one you played most, by exact plays. The month under way isn’t counted.")
        } else {
            Spacer(minLength: 0)
        }
    }
}
