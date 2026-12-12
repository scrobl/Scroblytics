import Foundation

/// A small live physics model of the artist map, used while someone drags a dot: linked artists are joined by springs that remember
/// how far apart the map placed them, every dot is held lightly where the map placed it, and dots that meet push each other aside.
/// Grab a dot and the dots joined to it follow (the ones joined to them, a little less); let go and everything settles. A dot that has
/// been dragged stays where it was put (it is pinned) until it is put back.
///
/// The map's own layout is the resting state: with nothing pinned, a map that has not been touched is already at rest, so nothing moves.
/// Positions are in points on the drawing area; `unitPositions` gives them as the map stores them (0 to 1 across the area).
struct ArtistMapSimulation {
    struct Tuning {
        /// How hard a link pulls back to the length the map gave it: this much, plus `edgeWeightGain` times the match (0 to 1).
        var edgeStrength = 0.02
        var edgeWeightGain = 0.08
        /// How hard each dot is pulled back to where the map placed it.
        var homeStrength = 0.025
        /// The part of its speed a dot keeps each tick (1 would never slow down).
        var damping = 0.84
        /// How hard dots that overlap push apart.
        var collisionStrength = 0.3
        /// The fastest a dot may move in a tick, in points, so a wild drag cannot throw the map.
        var maxSpeed = 40.0
        /// Below this speed (points per tick) for `restTicks` ticks in a row the map is at rest.
        var restSpeed = 0.02
        var restTicks = 8
    }

    let tuning: Tuning
    private let width: Double, height: Double
    private let radii: [Double]
    private let gap: Double
    private let edges: [ArtistMapGraph.Edge]
    private let restLength: [Double]
    private let homeX: [Double], homeY: [Double]
    private(set) var x: [Double], y: [Double]
    private var vx: [Double], vy: [Double]
    /// Dots held still (the one under the pointer, and the ones dragged before), by node index, in points.
    private var pins: [Int: CGPoint] = [:]
    private var quietTicks = 0
    private(set) var ticks = 0

    /// `base` are the places the map put the dots, `current` where they are now (the same when nothing has moved), both across the
    /// unit square; `radii` are in points.
    init(graph: ArtistMapGraph, base: [CGPoint], current: [CGPoint], radii: [Double], canvas: CGSize, gap: Double = ArtistMapLayout.defaultGap, tuning: Tuning = Tuning()) {
        let n = graph.nodes.count
        precondition(base.count == n && current.count == n, "one position per dot")
        self.tuning = tuning
        let width = max(Double(canvas.width), 1), height = max(Double(canvas.height), 1)
        self.width = width
        self.height = height
        self.gap = gap
        self.radii = (0..<n).map { $0 < radii.count ? radii[$0] : ArtistMapLayout.defaultRadius }
        edges = graph.edges
        homeX = base.map { Double($0.x) * width }
        homeY = base.map { Double($0.y) * height }
        x = current.map { Double($0.x) * width }
        y = current.map { Double($0.y) * height }
        vx = [Double](repeating: 0, count: n)
        vy = [Double](repeating: 0, count: n)
        restLength = graph.edges.map { edge in
            let dx = Double(base[edge.a].x - base[edge.b].x) * width, dy = Double(base[edge.a].y - base[edge.b].y) * height
            return (dx * dx + dy * dy).squareRoot()
        }
    }

    var count: Int { x.count }

    /// Holds dot `index` at `point` (across the unit square) until it is unpinned.
    mutating func pin(_ index: Int, to point: CGPoint) {
        guard index >= 0, index < count else { return }
        let px = min(max(Double(point.x), 0), 1) * width, py = min(max(Double(point.y), 0), 1) * height
        pins[index] = CGPoint(x: px, y: py)
        x[index] = px; y[index] = py
        vx[index] = 0; vy[index] = 0
        quietTicks = 0
    }

    mutating func unpin(_ index: Int) {
        pins[index] = nil
        quietTicks = 0
    }

    mutating func unpinAll() {
        pins = [:]
        quietTicks = 0
    }

    var pinnedIndices: Set<Int> { Set(pins.keys) }

    /// True once nothing has moved noticeably for a few ticks.
    var isAtRest: Bool { quietTicks >= tuning.restTicks }

    var unitPositions: [CGPoint] { (0..<count).map { CGPoint(x: x[$0] / width, y: y[$0] / height) } }

    mutating func step() {
        let n = count
        guard n > 0 else { return }
        ticks += 1
        var fx = [Double](repeating: 0, count: n), fy = [Double](repeating: 0, count: n)
        for i in 0..<n {
            fx[i] += (homeX[i] - x[i]) * tuning.homeStrength
            fy[i] += (homeY[i] - y[i]) * tuning.homeStrength
        }
        for (k, edge) in edges.enumerated() {
            let a = edge.a, b = edge.b
            let dx = x[b] - x[a], dy = y[b] - y[a]
            let d = (dx * dx + dy * dy).squareRoot()
            guard d > 1e-6 else { continue }
            let strength = tuning.edgeStrength + tuning.edgeWeightGain * min(max(edge.weight, 0), 1)
            let pull = strength * (d - restLength[k]) / d
            fx[a] += pull * dx; fy[a] += pull * dy
            fx[b] -= pull * dx; fy[b] -= pull * dy
        }
        for i in 0..<n {
            for j in (i + 1)..<n {
                let dx = x[j] - x[i], dy = y[j] - y[i]
                let room = radii[i] + radii[j] + gap * 0.5
                if abs(dx) >= room || abs(dy) >= room { continue }
                var d = (dx * dx + dy * dy).squareRoot()
                var ux = dx, uy = dy
                if d < 1e-6 { ux = 1e-3 * Double(j - i); uy = 1e-3; d = (ux * ux + uy * uy).squareRoot() }
                guard d < room else { continue }
                let push = (room - d) * tuning.collisionStrength / d
                fx[i] -= push * ux; fy[i] -= push * uy
                fx[j] += push * ux; fy[j] += push * uy
            }
        }
        var fastest = 0.0
        for i in 0..<n {
            if let pin = pins[i] {
                x[i] = Double(pin.x); y[i] = Double(pin.y)
                vx[i] = 0; vy[i] = 0
                continue
            }
            vx[i] = (vx[i] + fx[i]) * tuning.damping
            vy[i] = (vy[i] + fy[i]) * tuning.damping
            let speed = (vx[i] * vx[i] + vy[i] * vy[i]).squareRoot()
            if speed > tuning.maxSpeed { vx[i] *= tuning.maxSpeed / speed; vy[i] *= tuning.maxSpeed / speed }
            x[i] = min(max(x[i] + vx[i], 0), width)
            y[i] = min(max(y[i] + vy[i], 0), height)
            fastest = max(fastest, speed)
        }
        quietTicks = fastest < tuning.restSpeed ? quietTicks + 1 : 0
    }
}
