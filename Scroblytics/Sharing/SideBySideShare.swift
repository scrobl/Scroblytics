import AppKit
import SwiftUI

/// The comparison tool as a shared card: its chart as it is on screen (what it shows, how it is lined up, the average, the swaps and the
/// line brought forward), a sentence about it, and a row for each item with its picture and numbers.
enum SideBySideShare {
    static let picturesFlag = "sidebyside.pictures"

    /// What each item's row can say, in this order.
    enum Fact: String, CaseIterable {
        case plays, won, lastYear, pace, first, busiest

        var id: String { "sidebyside." + rawValue }
        var label: String {
            switch self {
            case .plays: "Plays"
            case .won: "Months won"
            case .lastYear: "Last 12 months"
            case .pace: "Pace a month"
            case .first: "First play"
            case .busiest: "Busiest month"
            }
        }
        var isOnByDefault: Bool { self == .plays || self == .won || self == .first || self == .busiest }
        func isOn(_ options: ShareOptions) -> Bool { options.flag(id, isOnByDefault) }
    }

    /// One item's row, worked out when the card is made.
    struct Row: Sendable {
        let item: SideBySide.Item
        let imageURL: String?
        /// The plays, large at the end of the row.
        let plays: String
        /// The other facts, as short phrases.
        let details: [Fact: String]

        func detail(_ options: ShareOptions) -> String {
            Fact.allCases.compactMap { $0.isOn(options) ? details[$0] : nil }.joined(separator: " · ")
        }
    }

    /// Whether there is a comparison on screen to share: at least two items with plays, a chart with a line in it, and not one still being
    /// read after something was added or removed.
    static func canShare(_ comparison: SideBySide.Comparison?, items: [SideBySide.Item], options: SideBySideView.Options) -> Bool {
        guard let comparison, comparison.series.count >= SideBySide.fewest,
              Set(comparison.series.map(\.id) + comparison.missing.map(\.id)) == Set(items.map(\.id)) else { return false }
        return options.showing == .total || comparison.series.contains { SideBySide.monthly($0, in: comparison, smoothing: options.smoothing).count > 1 }
    }

    static func card(_ comparison: SideBySide.Comparison, options: SideBySideView.Options, focus: String?) -> ShareCard? {
        guard canShare(comparison, items: comparison.series.map(\.item) + comparison.missing, options: options) else { return nil }
        let swaps = options.showsSwaps(comparison) ? SideBySide.mostSwaps(comparison, focus: focus) : nil
        let focus = comparison.series.contains { $0.id == focus } ? focus : nil
        let score = options.showing == .months ? SideBySide.score(comparison, alignment: options.alignment) : nil
        let rows = comparison.series.map { row($0, in: comparison, score: score) }
        let names = comparison.series.map(\.item.name)
        let controls = [ShareNativeControl(id: "sidebyside.heading", label: "Beside each name", kind: .heading),
                        ShareNativeControl(id: picturesFlag, label: "Picture", kind: .toggle(defaultValue: true))]
            + Fact.allCases.filter { $0 != .won || score != nil }.map { ShareNativeControl(id: $0.id, label: $0.label, kind: .toggle(defaultValue: $0.isOnByDefault)) }
        let notes = SideBySide.notes(comparison, options: options, focus: focus, onScreen: false)
        let native = ShareNativeChart(
            id: SideBySide.toolId, caption: caption(comparison, swaps: swaps, focus: focus), footnote: notes.isEmpty ? nil : notes.joined(separator: " "),
            preferredSize: .square, controls: controls, imageURLs: rows.map(\.imageURL), keepsSubtitle: true,
            linesForOptions: { chosen in
                rows.map { row in
                    let facts = [Fact.plays.isOn(chosen) ? row.plays : "", row.detail(chosen)].filter { !$0.isEmpty }.joined(separator: " · ")
                    let name = row.item.kind == .artist ? row.item.name : "\(row.item.name) by \(row.item.artist)"
                    return facts.isEmpty ? name : "\(name): \(facts)"
                }
            },
            drawnImageURLs: { $0.flag(picturesFlag, true) ? rows.map(\.imageURL) : [] },
            fullCard: { card, chosen, identity, images in
                AnyView(SideBySideShareCardView(card: card, options: chosen, identity: identity, images: images, comparison: comparison, view: options, swaps: swaps, focus: focus, rows: rows))
            },
            make: { _, _, _ in AnyView(EmptyView()) }
        )
        let first = comparison.series.map(\.first).min() ?? comparison.historyStart
        return ShareCard(
            title: names.count <= 3 ? names.joined(separator: " vs ") : SideBySide.toolName,
            period: "\(SideBySide.monthText(first)) – \(SideBySide.monthText(comparison.now))", measure: measure(options),
            rows: [], valueLabel: "", hasMovement: false, generatedAt: comparison.now, kindID: SideBySide.toolId, native: native
        )
    }

    /// What the chart shows, for the line under the title.
    static func measure(_ options: SideBySideView.Options) -> String {
        let what = options.showing == .total ? "Plays so far" : options.smoothing == .none ? "Plays each month" : "Plays each month, \(options.smoothing.label)"
        return options.alignment == .date ? what : what + ", from each one’s first play"
    }

    /// The most telling thing there is to say: the swaps when they are on, else the latest one to pass another (about the line brought
    /// forward, if there is one), else who has the most plays.
    static func caption(_ comparison: SideBySide.Comparison, swaps: SideBySide.SwapPair?, focus: String?) -> String {
        if let swaps { return swaps.text(months: comparison.monthStarts) }
        let changes = SideBySide.leadChanges(comparison.series).filter { focus == nil || $0.leader.id == focus || $0.passed.id == focus }
        if let latest = changes.first { return latest.text }
        let ranked = comparison.series.sorted { $0.times.count > $1.times.count }
        guard ranked.count > 1 else { return "" }
        let ahead = ranked[0].times.count - ranked[1].times.count
        if ahead == 0 { return "\(ranked[0].item.name) and \(ranked[1].item.name) are level, with \(SideBySide.counted(ranked[0].times.count, "play")) each." }
        return "\(ranked[0].item.name) \(ranked.count == 2 ? "is" : "leads,") \(SideBySide.counted(ahead, "play")) ahead of \(ranked[1].item.name)."
    }

    private static func row(_ series: SideBySide.Series, in comparison: SideBySide.Comparison, score: SideBySide.Score?) -> Row {
        var details: [Fact: String] = [
            .lastYear: "\(series.playsLastYear.formatted()) in last 12 months",
            .first: "first play \(SideBySide.monthText(series.first))",
            .busiest: "busiest \(SideBySide.monthText(comparison.monthStarts[series.busiestMonth])) (\(series.months[series.busiestMonth].formatted()))",
        ]
        if let score { details[.won] = "\(SideBySide.counted(score.wins(series.id), "month")) won" }
        if let pace = SideBySide.pace(series, in: comparison) { details[.pace] = "\(pace.nowText) a month lately" }
        return Row(item: series.item, imageURL: series.imageURL, plays: SideBySide.counted(series.times.count, "play"), details: details)
    }
}

/// The whole card. The rows under (or beside) the chart are also its key, so no name is written on the chart.
struct SideBySideShareCardView: View {
    let card: ShareCard
    let options: ShareOptions
    let identity: ShareIdentity
    let images: [String: NSImage]
    let comparison: SideBySide.Comparison
    let view: SideBySideView.Options
    let swaps: SideBySide.SwapPair?
    let focus: String?
    let rows: [SideBySideShare.Row]

    @Environment(\.sharePalette) private var palette

    private var size: CGSize { options.size.points }
    private var isWide: Bool { options.size == .wide }
    /// A square card with more than two rows has the least height to give each part.
    private var isTight: Bool { options.size == .square && rows.count > 2 }
    /// Smaller print under the names: also in a wide card's narrower column.
    private var hasSmallPrint: Bool { isTight || isWide }
    private let margin: CGFloat = 64

    var body: some View {
        ZStack {
            ShareCardBackground(size: size, imageURL: nil, images: [:])
            VStack(alignment: .leading, spacing: 0) {
                if isWide { wideBody } else { narrowBody }
                if options.showsFootnote, let footnote = card.native?.footnote {
                    Text(footnote)
                        .font(.system(size: 21)).foregroundStyle(palette.text(0.62))
                        .lineLimit(4).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                }
                if ShareCardFooter.isShown(identity) { ShareCardFooter(identity: identity).padding(.top, 18) }
            }
            .padding(margin)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .environment(\.colorScheme, palette.colorScheme)
    }

    // MARK: Layouts

    private var narrowBody: some View {
        VStack(alignment: .leading, spacing: isTight ? 18 : 26) {
            kicker
            heading(titleSize: isTight ? 60 : 72)
            caption(size: isTight ? 26 : 30)
            chartPanel
            VStack(spacing: isTight ? 10 : 16) { ForEach(rows, id: \.item.id) { itemRow($0, picture: isTight ? 52 : 76) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var wideBody: some View {
        HStack(alignment: .top, spacing: 56) {
            VStack(alignment: .leading, spacing: 26) {
                kicker
                heading(titleSize: 72)
                caption(size: 30)
                Spacer(minLength: 0)
                VStack(spacing: rows.count > 3 ? 12 : 20) { ForEach(rows, id: \.item.id) { itemRow($0, picture: 72) } }
            }
            .frame(width: (size.width - margin * 2) * 0.44, alignment: .topLeading)
            chartPanel
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Pieces

    private var kicker: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(card.period.uppercased())
                .font(.system(size: 26, weight: .bold)).tracking(3)
                .foregroundStyle(palette.accent).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 16)
            if options.showDate {
                Text(card.generatedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 26, weight: .semibold)).foregroundStyle(palette.text(0.62)).lineLimit(1)
            }
        }
    }

    private func heading(titleSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.displayTitle(for: options))
                .font(.system(size: titleSize, weight: .heavy, design: .rounded))
                .foregroundStyle(palette.ink).lineLimit(isWide ? 3 : 2).minimumScaleFactor(0.5)
                .fixedSize(horizontal: false, vertical: true)
            Text(card.displaySubtitle(for: options))
                .font(.system(size: 28, weight: .medium)).foregroundStyle(palette.text(0.68)).lineLimit(1).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func caption(size: CGFloat) -> some View {
        let text = card.native?.displayCaption(for: options) ?? ""
        if options.showsCaption, !text.isEmpty {
            Text(text)
                .font(.system(size: size, weight: .semibold)).foregroundStyle(palette.text(0.9))
                .lineLimit(isWide ? 5 : 3).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Whether an item is one the chart keeps in colour.
    private func isForward(_ item: SideBySide.Item) -> Bool { swaps?.ids.contains(item.id) ?? (focus == nil || focus == item.id) }

    private func itemRow(_ row: SideBySideShare.Row, picture side: CGFloat) -> some View {
        let detail = row.detail(options)
        // A second line starts with a whole phrase: the spaces inside one, and before a dot, don't break.
        let under = [row.item.kind == .artist ? "" : row.item.artist, detail].filter { !$0.isEmpty }.joined(separator: " · ")
            .components(separatedBy: " · ").map { $0.count > 40 ? $0 : $0.replacingOccurrences(of: " ", with: "\u{A0}") }.joined(separator: "\u{A0}· ")
        let color = SideBySideColors.color(row.item.slot, scheme: palette.colorScheme)
        return HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 5).fill(isForward(row.item) ? color : palette.text(0.3)).frame(width: 12, height: side)
            if options.flag(SideBySideShare.picturesFlag, true) { picture(row, side: side) }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.name)
                    .font(.system(size: isTight ? 27 : 32, weight: .bold)).foregroundStyle(palette.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if !under.isEmpty {
                    Text(under)
                        .font(.system(size: hasSmallPrint ? 19 : 22, weight: .medium)).foregroundStyle(palette.text(0.65))
                        .lineLimit(isTight ? 1 : 3).minimumScaleFactor(isTight ? 0.6 : 1)
                }
            }
            Spacer(minLength: 8)
            if SideBySideShare.Fact.plays.isOn(options) {
                Text(row.plays)
                    .font(.system(size: isTight ? 27 : 34, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(palette.ink)
                    .fixedSize()
            }
        }
        // The chart gives way to the rows, never the rows to the chart, which would shrink the text of some of them.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func picture(_ row: SideBySideShare.Row, side: CGFloat) -> some View {
        Group {
            if let url = row.imageURL, let image = images[url] {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    palette.fill(0.10)
                    Text(row.item.name.prefix(1).uppercased()).font(.system(size: side * 0.45, weight: .bold, design: .rounded)).foregroundStyle(palette.text(0.4))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.14, style: .continuous))
    }

    private var showsLibrary: Bool { view.library(in: comparison) != nil }

    /// The rows are the key to the other lines; the full library has none.
    private var chartPanel: some View {
        VStack(alignment: .leading, spacing: isTight ? 10 : 14) {
            plotPanel
            let library = SideBySide.libraryLine(comparison, options: view), hasStrip = view.showing == .months && SideBySide.score(comparison, alignment: view.alignment)?.cells.isEmpty == false
            if library != nil || hasStrip {
                HStack(spacing: 12) {
                    if hasStrip {
                        HStack(spacing: 0) { ForEach(rows.prefix(3), id: \.item.id) { SideBySideColors.color($0.item.slot, scheme: palette.colorScheme).frame(width: 15, height: 10) } }
                        keyText("Who won each month")
                    }
                    if let library {
                        SideBySideDash(width: 46, thickness: 3, color: palette.text(0.62)).padding(.leading, hasStrip ? 16 : 0)
                        keyText("Everything I played" + (library.divisor > 1 ? ", at 1/\(library.divisor.formatted()) of its height" : ""))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func keyText(_ text: String) -> some View {
        Text(text).font(.system(size: hasSmallPrint ? 21 : 24, weight: .medium)).foregroundStyle(palette.text(0.68)).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var plotPanel: some View {
        GeometryReader { geometry in
            let zoom: CGFloat = isWide ? 1.8 : 1.9
            let inset: CGFloat = 22
            let inner = CGSize(width: max(40, geometry.size.width - inset * 2), height: max(40, geometry.size.height - inset * 2))
            let logical = CGSize(width: inner.width / zoom, height: inner.height / zoom)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(palette.fill(0.06))
                RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(palette.fill(0.10), lineWidth: 1)
                charts(height: logical.height)
                    .frame(width: logical.width, height: logical.height, alignment: .topLeading)
                    .scaleEffect(zoom, anchor: .topLeading)
                    .frame(width: inner.width, height: inner.height, alignment: .topLeading)
                    .padding(inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func charts(height: CGFloat) -> some View {
        if view.showing == .total {
            chart(SideBySide.totalsPlot(comparison, alignment: view.alignment, library: showsLibrary))
        } else if view.separateRows {
            // The same height for every row, with room under the last for the dates.
            let gap: CGFloat = 6, dates: CGFloat = 18, count = CGFloat(comparison.series.count)
            let each = max(10, (height - dates - gap * (count - 1)) / count)
            VStack(spacing: gap) {
                ForEach(comparison.series) { series in
                    chart(SideBySide.monthsPlot(comparison, alignment: view.alignment, smoothing: view.smoothing, only: series.id, bars: true, swaps: swaps, library: showsLibrary),
                          showsTimes: series.id == comparison.series.last?.id)
                        .frame(height: each + (series.id == comparison.series.last?.id ? dates : 0))
                }
            }
        } else {
            chart(SideBySide.monthsPlot(comparison, alignment: view.alignment, smoothing: view.smoothing, swaps: swaps, library: showsLibrary))
        }
    }

    private func chart(_ plot: SideBySideChart.Plot, showsTimes: Bool = true) -> some View {
        SideBySideChart(plot: plot, focus: focus, paired: swaps?.ids, namesLines: false, isPicture: true, showsTimes: showsTimes, describe: { _ in "" }, read: { _, _ in nil })
    }
}
