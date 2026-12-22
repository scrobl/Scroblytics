import SwiftUI

/// Where each day's tile is, so the hover card can sit beside the one under the pointer.
struct CalendarTileBounds: PreferenceKey {
    static let defaultValue: [Date: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Date: Anchor<CGRect>], nextValue: () -> [Date: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Where the pointer really is over the days, asked of the window rather than taken from hover reports, which a fast move can skip.
@MainActor
final class CalendarPointer {
    fileprivate weak var view: NSView?
    /// Each day's tile, in the view's coordinates.
    fileprivate var tiles: [Date: CGRect] = [:]

    private var location: CGPoint? {
        guard let view, let window = view.window else { return nil }
        return view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    func isOver(_ date: Date) -> Bool { Self.isOver(date, at: location, tiles: tiles) }
    var isOverTiles: Bool { Self.isOverTiles(at: location, tiles: tiles) }

    static func isOver(_ date: Date, at location: CGPoint?, tiles: [Date: CGRect]) -> Bool {
        guard let location, let tile = tiles[date] else { return false }
        return tile.contains(location)
    }

    /// The narrow gaps between tiles count as over them, so a card doesn't close while the pointer crosses one.
    static func isOverTiles(at location: CGPoint?, tiles: [Date: CGRect]) -> Bool {
        guard let location else { return false }
        return tiles.values.contains { $0.insetBy(dx: -4, dy: -4).contains(location) }
    }
}

/// An invisible view over the grid that tells `CalendarPointer` where the tiles are.
struct CalendarPointerProbe: NSViewRepresentable {
    let pointer: CalendarPointer
    let tiles: [Date: CGRect]

    final class ProbeView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        pointer.view = view
        pointer.tiles = tiles
    }
}

/// Puts the hover card next to a tile: right of it, else left, else (a narrow grid) below or above; never past the grid's sides or top.
struct CalendarHoverCardPlacement: Layout {
    let tile: CGRect
    static let gap: CGFloat = 8

    static func origin(card: CGSize, tile: CGRect, in area: CGSize) -> CGPoint {
        let right = tile.maxX + gap, left = tile.minX - gap - card.width
        if right + card.width <= area.width || left >= 0 {
            return CGPoint(x: right + card.width <= area.width ? right : left, y: max(0, min(tile.minY, area.height - card.height)))
        }
        let x = max(0, min(tile.midX - card.width / 2, area.width - card.width))
        let below = tile.maxY + gap, above = tile.minY - gap - card.height
        // Neither side has room: below, over whatever follows the grid, so the tile itself stays visible.
        return CGPoint(x: x, y: below + card.height > area.height && above >= 0 ? above : below)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let origin = Self.origin(card: view.sizeThatFits(.unspecified), tile: tile, in: bounds.size)
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }
}

/// What a day of the calendar says when the pointer rests on it: the date and its count, the day against the year's busiest, its top
/// album and artist (when played more than once), and what made it stand out, each in its own section.
struct CalendarHoverCard: View {
    let date: Date
    let day: CalendarDay?
    /// Where the day was spent, when it was on a trip.
    var away: String? = nil
    let metric: TopChartsMetric
    let yearMax: Int

    private static let shownHighlights = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let away {
                Label("Away: \(away)", systemImage: CalendarDayContext.awaySymbol)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            if let day {
                if yearMax > 0 { share(day) }
                if !day.repeatedAlbums.isEmpty || !day.repeatedArtists.isEmpty {
                    Divider()
                    if let album = day.repeatedAlbums.first { item(album, label: "Top album") }
                    if let artist = day.repeatedArtists.first { item(artist, label: "Top artist") }
                }
                if !day.highlights.isEmpty {
                    Divider()
                    highlights(day.highlights)
                }
            }
        }
        .padding(12)
        .frame(width: 256, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(date.formatted(.dateTime.weekday(.wide))).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(date.formatted(.dateTime.month(.abbreviated).day().year())).font(.system(size: 15, weight: .semibold))
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                if let day {
                    Text(metric == .timeListened ? CalendarGridLayout.compactDuration(day.value) : day.plays.formatted())
                        .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    Text(metric == .timeListened ? "listened" : (day.plays == 1 ? "play" : "plays"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                } else {
                    Text("No plays").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
        }
        .lineLimit(1)
    }

    private func share(_ day: CalendarDay) -> some View {
        let fraction = min(1, Double(day.value) / Double(yearMax))
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(Color.accentColor).frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 4)
            Text("\(Int((fraction * 100).rounded()))% of the year's busiest day").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func item(_ item: TimelineTopItem, label: String) -> some View {
        HStack(spacing: 9) {
            EntityThumbnail(url: item.imageURL, entity: item.entity)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: item.entity == .artist ? 18 : 5, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let artist = item.artist { Text(artist).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Text(item.amountText(metric: metric)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
        }
    }

    private func highlights(_ all: [CalendarHighlight]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(all.prefix(Self.shownHighlights).enumerated()), id: \.offset) { _, highlight in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: highlight.kind.symbol).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor).frame(width: 16)
                    Text(highlight.title).font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if all.count > Self.shownHighlights {
                Text("and \(all.count - Self.shownHighlights) more").font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 24)
            }
        }
    }
}

extension TimelineTopItem {
    /// Its plays, or its time listened: "14 plays", "53m".
    func amountText(metric: TopChartsMetric) -> String {
        if metric == .timeListened { return CalendarGridLayout.compactDuration(timeListenedSeconds ?? 0) }
        return playsText
    }

    var playsText: String { "\(playcount.formatted()) \(playcount == 1 ? "play" : "plays")" }
}
