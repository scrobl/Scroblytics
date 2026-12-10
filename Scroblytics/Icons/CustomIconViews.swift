import AppKit
import SwiftUI

/// One icon as it is drawn: its symbol in its colour.
struct CustomIconImage: View {
    let symbol: String
    let colorHex: String

    var body: some View {
        // A symbol this macOS doesn't have (an icon restored from a newer one) still shows as something.
        Image(systemName: CustomIconImage.exists(symbol) ? symbol : "tag.fill")
            .foregroundStyle(ShareColor(hex: colorHex)?.color ?? .secondary)
    }

    private static let known = NSCache<NSString, NSNumber>()

    static func exists(_ symbol: String) -> Bool {
        if let answer = known.object(forKey: symbol as NSString) { return answer.boolValue }
        let answer = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil
        known.setObject(NSNumber(value: answer), forKey: symbol as NSString)
        return answer
    }
}

/// The icons the person defined for a song, to sit in a row's `HStack` beside its heart and flag, in the list's order. Draws nothing,
/// and takes no space, for a song without any.
///
/// Where a line is too narrow the icons are cut first, from the right, and "…" stands for the rest; the song name is only shortened
/// after that. That takes `layoutPriority(-1)`, so a `Spacer` in the same `HStack` needs a lower priority still (-2), or it takes
/// the room first.
struct CustomTrackIcons: View {
    static let layoutPriority: Double = -1

    @Environment(CustomIconStore.self) private var store: CustomIconStore?

    let artist: String
    /// More than one where a row stands for a song under several titles.
    let titles: [String]
    let font: Font

    init(artist: String, track: String, font: Font) {
        self.init(artist: artist, titles: [track], font: font)
    }

    init(artist: String, titles: [String], font: Font) {
        self.artist = artist
        self.titles = titles
        self.font = font
    }

    var body: some View {
        let icons = store?.icons(for: .track, artist: artist, names: titles) ?? []
        if !icons.isEmpty {
            CustomIconStrip(icons: icons, font: font)
                .layoutPriority(Self.layoutPriority)
        }
    }
}

/// The same for an album or an artist, beside its name wherever it is listed as the item (not where it only says whose a song is).
/// Draws nothing for a song: those rows get theirs from `TrackLovedIndicator` or `TrackFlaggedIndicator`.
struct CustomItemIcons: View {
    @Environment(CustomIconStore.self) private var store: CustomIconStore?

    /// nil for a song.
    private let target: QueryTarget?
    private let artist: String
    private let name: String
    private let font: Font

    init(artist: String, font: Font) {
        self.init(target: .artist, artist: artist, name: artist, font: font)
    }

    init(album: String, artist: String, font: Font) {
        self.init(target: .album, artist: artist, name: album, font: font)
    }

    /// For lists that hold any kind. `artist` is an album's artist; an artist's own row goes by its name.
    init(entity: TopChartsEntity, name: String, artist: String?, font: Font) {
        switch entity {
        case .artist: self.init(target: .artist, artist: name, name: name, font: font)
        case .album: self.init(target: artist == nil ? nil : .album, artist: artist ?? "", name: name, font: font)
        case .track: self.init(target: nil, artist: artist ?? "", name: name, font: font)
        }
    }

    private init(target: QueryTarget?, artist: String, name: String, font: Font) {
        self.target = target
        self.artist = artist
        self.name = name
        self.font = font
    }

    var body: some View {
        if let target {
            let icons = store?.icons(for: target, artist: artist, name: name) ?? []
            if !icons.isEmpty {
                CustomIconStrip(icons: icons, font: font)
                    .layoutPriority(CustomTrackIcons.layoutPriority)
            }
        }
    }
}

/// As many of the icons as fit, from the first, then "…" when some don't. Pointing at an icon names it.
struct CustomIconStrip: View {
    let icons: [CustomIconDefinition]
    let font: Font

    var body: some View {
        TruncatingRun {
            ForEach(icons) { icon in
                CustomIconImage(symbol: icon.symbol, colorHex: icon.colorHex)
                    .font(font)
                    .help(icon.name)
                    .accessibilityLabel(icon.name)
            }
            // Last, and drawn only when something is cut. It names them all; VoiceOver already hears every icon.
            Text("…")
                .font(font)
                .foregroundStyle(.secondary)
                .help(icons.map(\.name).joined(separator: ", "))
                .accessibilityHidden(true)
        }
        // Keeps what is placed out of sight from being drawn.
        .clipped()
    }
}

/// A row that drops its items from the right when it is too narrow, showing its last subview (the "…") in their place. One pass,
/// with each size asked for once: this sits in every song row, so trying out alternative stacks (`ViewThatFits`) is far too slow.
private struct TruncatingRun: Layout {
    private static let spacing: CGFloat = 4
    /// Where what isn't shown is put: outside the row, which is clipped.
    private static let outOfSight: CGFloat = 100_000

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    /// How many items are shown in `width`, and how wide the row then is.
    private func fit(_ sizes: [CGSize], in width: CGFloat?) -> (shown: Int, width: CGFloat) {
        let items = sizes.dropLast()
        let all = items.reduce(0) { $0 + $1.width } + Self.spacing * CGFloat(max(items.count - 1, 0))
        guard let width, all > width + 0.5 else { return (items.count, all) }
        var used = sizes.last?.width ?? 0
        var shown = 0
        for size in items {
            guard used + size.width + Self.spacing <= width + 0.5 else { break }
            used += size.width + Self.spacing
            shown += 1
        }
        return (shown, used)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        CGSize(width: fit(cache, in: proposal.width).width, height: cache.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        let shown = fit(cache, in: bounds.width).shown
        let count = subviews.count - 1
        var x = bounds.minX
        for (index, view) in subviews.enumerated() {
            let visible = index < shown || (index == count && shown < count)
            view.place(at: CGPoint(x: visible ? x : bounds.minX + Self.outOfSight, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            if visible { x += cache[index].width + Self.spacing }
        }
    }
}
