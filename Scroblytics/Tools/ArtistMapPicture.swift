import SwiftUI

/// Everything the map's drawing needs, as plain values: the dots, the lines, the colors, who is selected and the pictures. The Artist Map
/// screen and a shared card draw the map with this one piece of code, so a card looks like the screen.
struct ArtistMapPicture {
    var nodes: [ArtistMapGraph.Node]
    var edges: [ArtistMapGraph.Edge]
    /// Where each dot sits, from 0 to 1 across the usable area.
    var positions: [CGPoint]
    /// The color of each dot (its group's, or its country's).
    var colors: [Color]
    /// Each dot's size on screen at zoom 1, in points.
    var radii: [CGFloat]
    var seedKey: String?
    var selectedKey: String?
    /// The artists joined to the selected one by a line, and the eight it is closest to (those get a name).
    var neighbors: Set<String>
    var topLinked: Set<String>
    var hoveredKey: String?
    /// The pictures drawn on the dots; empty draws plain colored dots.
    var artwork: [String: NSImage]
    /// What a never-played dot is filled with, so the lines behind it do not show through.
    var ghostFill: Color = Color(nsColor: .windowBackgroundColor).opacity(0.55)
    /// The room round the edge of the drawing area that the positions leave free.
    var padding: CGFloat
    /// The size of the names, in points (11 on the screen); a card draws them larger.
    var labelSize: CGFloat = 11
    /// Dots that were dragged and stay where they were put; each is marked with a small pin.
    var pinned: Set<String> = []

    /// Where a dot at `position` is on a drawing area of `size`, zoomed by `scale`, moved by `offset` and `expansion` of the way out from
    /// the middle (1 = in place).
    static func point(_ position: CGPoint, size: CGSize, padding: CGFloat, scale: CGFloat, offset: CGSize, expansion: CGFloat) -> CGPoint {
        let usableW = max(size.width - padding * 2, 1), usableH = max(size.height - padding * 2, 1)
        return CGPoint(
            x: size.width / 2 + (position.x - 0.5) * usableW * scale * expansion + offset.width,
            y: size.height / 2 + (position.y - 0.5) * usableH * scale * expansion + offset.height
        )
    }

    /// The position (0 to 1 across the usable area) of a point on the drawing area: the reverse of `point`.
    static func unit(forScreen p: CGPoint, size: CGSize, padding: CGFloat, scale: CGFloat, offset: CGSize, expansion: CGFloat) -> CGPoint {
        let usableW = max(size.width - padding * 2, 1), usableH = max(size.height - padding * 2, 1)
        let sx = max(scale * expansion, 0.0001)
        return CGPoint(
            x: (p.x - size.width / 2 - offset.width) / (usableW * sx) + 0.5,
            y: (p.y - size.height / 2 - offset.height) / (usableH * sx) + 0.5
        )
    }

    /// How much the map can be enlarged about its middle, in a window that shows the whole of it, before a dot (or the name under one)
    /// would leave the drawing area, keeping `margin` clear at the edges. 1 when it already fills the area; at most `limit`.
    static func fillFactor(positions: [CGPoint], radii: [CGFloat], labelHalfWidths: [CGFloat], size: CGSize, padding: CGFloat, margin: CGFloat = 14, limit: CGFloat = 1.4) -> CGFloat {
        guard !positions.isEmpty, positions.count == radii.count else { return 1 }
        let usableW = max(size.width - padding * 2, 1), usableH = max(size.height - padding * 2, 1)
        let halfW = size.width / 2 - margin, halfH = size.height / 2 - margin
        // A dot grows with the square root of the zoom, so allow for the largest zoom there can be.
        let grow = limit.squareRoot()
        let nameHeight = CGFloat(ArtistMapLayout.labelOffset + ArtistMapLayout.labelHeight)
        var factor = limit
        for (index, position) in positions.enumerated() {
            let r = radii[index] * grow
            let dx = abs(position.x - 0.5) * usableW, dy = (position.y - 0.5) * usableH
            let reachX = max(r, index < labelHalfWidths.count ? labelHalfWidths[index] : 0)
            if dx > 0.5 { factor = min(factor, max(halfW - reachX, 0) / dx) }
            let below = dy > 0 ? r + nameHeight : r
            if abs(dy) > 0.5 { factor = min(factor, max(halfH - below, 0) / abs(dy)) }
        }
        return max(1, min(limit, factor))
    }

    /// A dot's radius at a zoom: it grows with the square root of the zoom, between a little smaller and a little over half as big again.
    static func displayRadius(_ radius: CGFloat, scale: CGFloat) -> CGFloat { radius * min(max(scale, 0.8).squareRoot(), 1.6) }

    /// Long names are cut for the map; the side panel and the tooltip carry the whole name.
    private static func shortName(_ name: String) -> String { ArtistMapLayout.shortName(name) }

    /// About how wide a label is in 11-point type (characters in other scripts are wider).
    private static func estimatedWidth(_ text: String) -> CGFloat { CGFloat(ArtistMapLayout.estimatedLabelWidth(text)) }

    func draw(_ context: inout GraphicsContext, size: CGSize, scale: CGFloat, offset: CGSize, expansion opening: CGFloat) {
        // While the map opens out, everything fades in with it, and the names come in last.
        context.opacity = Double(min(1, opening * 1.6))
        guard nodes.count == positions.count, nodes.count == radii.count, nodes.count == colors.count else { return }
        func place(_ index: Int) -> CGPoint { Self.point(positions[index], size: size, padding: padding, scale: scale, offset: offset, expansion: opening) }
        let selected = selectedKey
        let selectedIndex = selected.flatMap { key in nodes.firstIndex { $0.key == key } }
        let linked = neighbors
        for edge in edges {
            let a = place(edge.a), b = place(edge.b)
            let hot = selectedIndex == edge.a || selectedIndex == edge.b
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            let ghostLine = nodes[edge.a].isGhost || nodes[edge.b].isGhost
            let strength = edge.weight
            let color: Color = hot ? .accentColor : Color.secondary
            let opacity = hot ? 0.9 : (selected == nil ? 0.2 + strength * 0.4 : 0.08)
            context.stroke(path, with: .color(color.opacity(opacity)), style: StrokeStyle(lineWidth: 0.6 + strength * 4.2, lineCap: .round, dash: ghostLine ? [4, 4] : []))
        }
        var labelled: [(index: Int, priority: Int)] = []
        let byPlays = nodes.indices.sorted { nodes[$0].plays != nodes[$1].plays ? nodes[$0].plays > nodes[$1].plays : $0 < $1 }
        let everyone = scale >= 2.5
        for (index, node) in nodes.enumerated() {
            var priority = 99
            if node.key == selected || node.key == seedKey { priority = 0 }
            else if node.key == hoveredKey { priority = 1 }
            else if topLinked.contains(node.key) { priority = 2 }
            else if everyone { priority = 4 }
            else if let rank = byPlays.firstIndex(of: index), rank < 14, !node.isGhost { priority = 3 + rank }
            if priority < 99 { labelled.append((index, priority)) }
        }
        labelled.sort { $0.priority != $1.priority ? $0.priority < $1.priority : $0.index < $1.index }
        var placed: [CGRect] = []
        var labelAt: [Int: CGPoint] = [:]
        for item in labelled {
            let node = nodes[item.index]
            let p = place(item.index)
            let r = Self.displayRadius(radii[item.index], scale: scale)
            let text = Self.shortName(node.name)
            let width = Self.estimatedWidth(text) * labelSize / 11 + 6
            let frame = CGRect(x: p.x - width / 2, y: p.y + r + CGFloat(ArtistMapLayout.labelOffset) * labelSize / 11, width: width, height: CGFloat(ArtistMapLayout.labelHeight) * labelSize / 11)
            if item.priority > 1, placed.contains(where: { $0.intersects(frame) }) { continue }
            placed.append(frame)
            labelAt[item.index] = CGPoint(x: p.x, y: frame.midY)
        }
        for (index, node) in nodes.enumerated() {
            let p = place(index)
            let r = Self.displayRadius(radii[index], scale: scale)
            let isSelected = node.key == selected
            let dim = selected != nil && !isSelected && !linked.contains(node.key)
            let color = colors[index]
            let circle = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            if node.isGhost {
                // Partly see-through, so a never-played dot over a wash is not a black hole; still enough to hide the lines behind it.
                context.fill(circle, with: .color(ghostFill))
                context.stroke(circle, with: .color(.secondary.opacity(dim ? 0.4 : 0.9)), style: StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
            } else {
                let ring: Color = isSelected ? Color.primary : (node.key == seedKey ? Color.accentColor : color)
                if let image = artwork[node.key] {
                    var layer = context
                    layer.clip(to: circle)
                    layer.opacity = dim ? 0.35 : 1
                    layer.draw(Image(nsImage: image), in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                    context.stroke(circle, with: .color(ring.opacity(dim ? 0.5 : 1)), lineWidth: isSelected ? 3 : (node.key == seedKey ? 3.5 : 2.2))
                    // The outer ring marks the selection (or the seed), so the group's color goes just inside it.
                    if (isSelected || node.key == seedKey), r > 7 {
                        let inset = r - 3.6
                        context.stroke(Path(ellipseIn: CGRect(x: p.x - inset, y: p.y - inset, width: inset * 2, height: inset * 2)), with: .color(color), lineWidth: 2.4)
                    }
                } else {
                    context.fill(circle, with: .color(color.opacity(dim ? 0.3 : 0.85)))
                    context.stroke(circle, with: .color(ring), lineWidth: isSelected ? 2.5 : (node.key == seedKey ? 3 : 1))
                }
            }
        }
        for (index, node) in nodes.enumerated() where pinned.contains(node.key) && !node.isGhost {
            let p = place(index)
            let r = Self.displayRadius(radii[index], scale: scale)
            let mark = CGRect(x: p.x + r * 0.62 - 3.5, y: p.y - r * 0.62 - 3.5, width: 7, height: 7)
            context.fill(Path(ellipseIn: mark), with: .color(.primary))
            context.stroke(Path(ellipseIn: mark), with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 1.5)
        }
        for (index, point) in labelAt {
            let node = nodes[index]
            let isSelected = node.key == selected
            let dim = selected != nil && !isSelected && !linked.contains(node.key)
            let label = Text(Self.shortName(node.name)).font(.system(size: labelSize, weight: isSelected ? .semibold : .regular)).foregroundColor(dim ? .secondary : .primary)
            var labelContext = context
            labelContext.opacity = Double(opening * opening * opening)
            labelContext.draw(labelContext.resolve(label), at: point, anchor: .center)
        }
    }
}

extension ArtistMapPicture {
    /// The map as the model has it now. `selectedKey` is who is picked out (nil for nobody), `canvas` the drawing area the dots are sized
    /// for (the screen's own when nil), and `artwork` whether the dots carry pictures.
    @MainActor
    static func make(from model: ArtistMapModel, selectedKey: String?, hoveredKey: String? = nil, canvas: CGSize? = nil, artwork: Bool, showsPins: Bool = false) -> ArtistMapPicture {
        let nodes = model.shown.nodes
        let scale = canvas.map { ArtistMapModel.dotScale(for: $0) } ?? model.dotScale
        let top = model.maxPlays
        let groupOfNode = model.groups.groupOfNode
        return ArtistMapPicture(
            nodes: nodes, edges: model.shown.edges, positions: model.positions,
            colors: nodes.indices.map { model.color(forKey: nodes[$0].key, group: $0 < groupOfNode.count ? groupOfNode[$0] : -1) },
            radii: nodes.map { ArtistMapModel.radius(of: $0, maxPlays: top, scale: scale) },
            seedKey: model.seedKey, selectedKey: selectedKey,
            neighbors: selectedKey.map { model.neighborKeys(of: $0) } ?? [],
            topLinked: Set(model.selection(forKey: selectedKey)?.links.prefix(8).map(\.key) ?? []),
            hoveredKey: hoveredKey, artwork: artwork ? model.artwork : [:], padding: ArtistMapModel.canvasPadding,
            pinned: showsPins ? Set(model.pinned.keys) : []
        )
    }
}
