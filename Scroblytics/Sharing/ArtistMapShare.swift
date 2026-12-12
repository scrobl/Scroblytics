import AppKit
import SwiftUI

/// The Artist Map as a shared card: the map as it is on screen (its dots, lines, colors and pictures, and the artist picked out if there
/// is one), drawn at the card's own size by the same drawing the screen uses, with a sentence about it and the lines to copy as text.
enum ArtistMapShare {
    /// What the card draws, taken when Share is pressed so the card stays as it was then.
    final class Snapshot: @unchecked Sendable {
        /// The map with nobody picked out, and with the selected artist picked out (nil when nobody is selected).
        let plain: ArtistMapPicture
        let picked: ArtistMapPicture?
        let maxPlays: Int
        /// The shape of the drawing area the positions were laid out for, so the map is drawn in the same proportions on any card.
        let aspect: CGSize

        init(plain: ArtistMapPicture, picked: ArtistMapPicture?, maxPlays: Int, aspect: CGSize) {
            self.plain = plain
            self.picked = picked
            self.maxPlays = maxPlays
            self.aspect = aspect
        }
    }

    /// The card for the map as it is now; nil when there is nothing on it to share.
    @MainActor
    static func card(model: ArtistMapModel) -> ShareCard? {
        guard model.shown.nodes.contains(where: { !$0.isGhost }), model.positions.count == model.shown.nodes.count else { return nil }
        let selection = model.selection
        let snapshot = tightened(
            plain: ArtistMapPicture.make(from: model, selectedKey: nil, artwork: true),
            picked: selection.map { _ in ArtistMapPicture.make(from: model, selectedKey: model.selectedKey, artwork: true) },
            maxPlays: model.maxPlays, canvas: model.canvasSize
        )
        var controls: [ShareNativeControl] = []
        if !model.artwork.isEmpty {
            controls.append(ShareNativeControl(id: "artwork", label: "Show the artists’ pictures", kind: .toggle(defaultValue: model.options.showArtwork)))
        }
        // The colors behind the map, taken from the artists' pictures as on the screen (worked out now: a card is drawn in one frame).
        let wash = ColorWashPalette.make(from: model.washSource.images)
        if wash != nil {
            controls.append(ShareNativeControl(id: "wash", label: "Color wash behind the map", kind: .toggle(defaultValue: model.options.colorWash)))
        }
        if let selection {
            controls.append(ShareNativeControl(id: "highlight", label: "Pick out \(selection.node.name) and its closest links", kind: .toggle(defaultValue: true)))
        }
        let played = model.shown.nodes.filter { !$0.isGhost }.count
        let seeded = model.options.mode == .seed ? model.options.seedArtist : nil
        let caption = seeded.map { "The artists I play that Last.fm says are most similar to \($0)." }
            ?? "My \(played) most played artists, joined where Last.fm says they are similar."
        let colorsMean = model.options.colorBy == .country ? "the country the artist is from" : "a group of artists that point at each other"
        let native = ShareNativeChart(
            id: "artistmap", caption: caption,
            footnote: "Dot size is plays in the period; line thickness is how strongly Last.fm says two artists are similar; color is \(colorsMean)."
                + (model.shown.nodes.contains { $0.isGhost } ? " Dashed dots are artists I haven’t played." : ""),
            preferredSize: .wide, controls: controls, textLines: textLines(model: model, selection: selection),
            zoomForShape: { $0 == .wide ? 1.7 : 1.9 },
            panelBackground: { options, size in
                guard let wash, options.flag("wash", model.options.colorWash) else { return AnyView(EmptyView()) }
                return AnyView(ColorWashLayers(palette: wash, strength: 0.85, size: size))
            }
        ) { _, options, _ in
            AnyView(ArtistMapShareChart(snapshot: snapshot, showsArtwork: options.flag("artwork", model.options.showArtwork), picksOut: options.flag("highlight", true)))
        }
        let period = model.rangeOptions.first { $0.id == model.options.periodId }?.label ?? "Artist Map"
        let strength = "links of at least \(model.options.minMatchPercent)% match"
        let measure = seeded.map { "From \($0) · \(model.options.reach == 1 ? "one step out" : "two steps out") · \(strength)" }
            ?? "Top \(model.options.count) artists · \(strength)"
        return ShareCard(title: "Artist Map", period: period, measure: measure, rows: [], valueLabel: "", hasMovement: false, kindID: "artistmap", native: native)
    }

    /// Room round the map on a card for a dot's edge and the name under it.
    static let margin: CGFloat = 70

    /// The map with its dots spread over the whole drawing area, not only the part of the screen's canvas they happened to fill: the
    /// positions are stretched to the box that holds them (the same on both axes, so the layout keeps its shape), and the drawing area is
    /// given that box's shape plus a margin.
    static func tightened(plain: ArtistMapPicture, picked: ArtistMapPicture?, maxPlays: Int, canvas: CGSize) -> Snapshot {
        let xs = plain.positions.map(\.x), ys = plain.positions.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
        let usable = CGSize(width: max(canvas.width, 1), height: max(canvas.height, 1))
        let boxWidth = max((maxX - minX) * usable.width, 1), boxHeight = max((maxY - minY) * usable.height, 1)
        func tight(_ picture: ArtistMapPicture) -> ArtistMapPicture {
            var picture = picture
            picture.positions = picture.positions.map {
                CGPoint(x: maxX > minX ? ($0.x - minX) / (maxX - minX) : 0.5, y: maxY > minY ? ($0.y - minY) / (maxY - minY) : 0.5)
            }
            picture.padding = margin
            return picture
        }
        return Snapshot(plain: tight(plain), picked: picked.map(tight), maxPlays: maxPlays, aspect: CGSize(width: boxWidth + margin * 2, height: boxHeight + margin * 2))
    }

    /// The text copies: the groups, and the closest links of the artist picked out.
    @MainActor
    static func textLines(model: ArtistMapModel, selection: ArtistMapModel.Selection?) -> [String] {
        var lines: [String] = []
        if let selection {
            lines.append("\(selection.node.name): " + ArtistMapModel.groupDescription(selected: selection.node.name, leader: selection.groupName, size: selection.groupSize))
            for link in selection.links.prefix(6) { lines.append("\(link.name): \(Int((link.weight * 100).rounded()))% match with \(selection.node.name)") }
        }
        let groups = model.groups
        let ranked = groups.names.indices.sorted { groups.sizes[$0] != groups.sizes[$1] ? groups.sizes[$0] > groups.sizes[$1] : $0 < $1 }
        for index in ranked.prefix(8) { lines.append("Group of \(groups.sizes[index]) led by \(groups.names[index])") }
        return lines
    }

    /// The largest rectangle of `aspect`'s shape that fits in `size`, centered.
    static func fit(aspect: CGSize, in size: CGSize) -> CGRect {
        guard aspect.width > 0, aspect.height > 0, size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: size) }
        let factor = min(size.width / aspect.width, size.height / aspect.height)
        let fitted = CGSize(width: aspect.width * factor, height: aspect.height * factor)
        return CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
    }
}

/// The map on a card.
private struct ArtistMapShareChart: View {
    let snapshot: ArtistMapShare.Snapshot
    let showsArtwork: Bool
    let picksOut: Bool

    @Environment(\.sharePalette) private var palette

    var body: some View {
        Canvas { context, size in
            let fit = ArtistMapShare.fit(aspect: snapshot.aspect, in: size)
            var picture = (picksOut ? snapshot.picked : nil) ?? snapshot.plain
            if !showsArtwork { picture.artwork = [:] }
            picture.ghostFill = palette.fill(0.2)
            // The margin, the dots and the names grow with the picture, so a card made big looks like the screen made big.
            let grow = fit.width / max(snapshot.aspect.width, 1)
            picture.padding = ArtistMapShare.margin * grow
            let scale = min(2.4, max(1, grow))
            picture.radii = picture.nodes.map { ArtistMapModel.radius(of: $0, maxPlays: snapshot.maxPlays, scale: scale) }
            picture.labelSize = 11 * min(2, max(1, grow))
            context.translateBy(x: fit.minX, y: fit.minY)
            picture.draw(&context, size: fit.size, scale: 1, offset: .zero, expansion: 1)
        }
    }
}
