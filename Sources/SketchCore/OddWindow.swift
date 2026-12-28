import Foundation

// Windows of any shape. `points` holds the outline as fractions of the window's box: across from the wall's first end, and up.
// So it moves, resizes and turns with its wall like any other window. Without points it is a rectangle.

extension Shape {
    public var isOdd: Bool { kind == .window && points.count > 2 }

    /// The outline of a window on its wall: distance from the wall's first end, and height above the floor. It runs counterclockwise.
    public var pane: [Point] { points.map { Point(along + ($0.x - 0.5) * span, lift + $0.y * height) } }

    /// The same window as seen when the wall runs the other way.
    mutating func mirror() { points = points.map { Point(1 - $0.x, $0.y) }.reversed() }

    /// Takes an outline given as distances along the wall and heights. A plain rectangle needs no points.
    public mutating func setPane(_ p: [Point]) {
        let b = Box(around: p), loop = Room.area(p) > 0 ? p : p.reversed()
        let isPlain = loop.count == 4 && loop.allSatisfy { c in b.corners.contains { $0.isNear(c, 1e-6) } }
        (along, span, lift, height) = (b.middle, b.width, max(0, b.y0), b.height)
        points = isPlain ? [] : loop.map { Point(($0.x - b.x0) / b.width, ($0.y - b.y0) / b.height) }
    }

    /// Whether corners make a shape glass could have: big enough, and with no sides that cross.
    public static func isPane(_ p: [Point]) -> Bool {
        guard p.count > 2, abs(Room.area(p)) > 20 else { return false }
        let b = Box(around: p), n = p.count
        guard b.width >= 6, b.height >= 6 else { return false }
        for i in 0..<n {
            let (a, c) = (p[i], p[(i + 1) % n])
            for j in (i + 1)..<n where j != i + 1 && (j + 1) % n != i {
                let (q, r) = (p[j], p[(j + 1) % n])
                let s1 = (c - a).cross(q - a), s2 = (c - a).cross(r - a), t1 = (r - q).cross(a - q), t2 = (r - q).cross(c - q)
                if s1 * s2 <= 1e-9, t1 * t2 <= 1e-9 { return false }
            }
        }
        return true
    }
}

extension Box {
    public init(around p: [Point]) {
        self.init(p.map(\.x).min() ?? 0, p.map(\.y).min() ?? 0, p.map(\.x).max() ?? 0, p.map(\.y).max() ?? 0)
    }
}

extension Elevation {
    /// A window's outline when its box is `b`, as seen from the front.
    public func outline(of s: Shape?, in b: Box) -> [Point] {
        guard var s, s.isOdd else { return b.corners }
        if x(s.a) > x(s.b) { s.mirror() }
        return s.points.map { Point(b.x0 + $0.x * b.width, b.y0 + $0.y * b.height) }
    }

    /// The sides of the wall, each from one corner to the next.
    private var sides: [(Point, Point)] {
        var all: [(Point, Point)] = []
        for o in outlines { for i in o.indices { all.append((o[i], o[(i + 1) % o.count])) } }
        return all
    }

    /// The nearest spot on the wall.
    public func clamped(_ p: Point) -> Point {
        if outlines.contains(where: { Shape(polygon: $0).contains(p, slop: 0) }) { return p }
        var best = p, least = Double.infinity
        for (a, b) in sides {
            let q = p.nearest(onSegment: a, b), away = (q - p).length
            if away < least { (best, least) = (q, away) }
        }
        return best
    }

    /// The way of each side of the wall, for lines to run along.
    public var ways: [Point] {
        let long = sides.map { $0.1 - $0.0 }.filter { $0.length > 1 }
        let own: [Point] = long.map { $0 * (1 / $0.length) }
        return [Point(1, 0), Point(0, 1)] + own
    }

    /// Gives a window a new outline, if it is one that can be on this wall.
    @discardableResult public func reshape(_ id: UUID, to p: [Point], in d: inout Drawing) -> Bool {
        guard let s = d[id], s.kind == .window, let new = pane(p, from: s) else { return false }
        var next = d
        next.update([id]) { $0 = new }
        next.add([])  // fits it to its wall
        d = next
        return true
    }

    /// A new window with these corners.
    public func window(_ p: [Point], settled: Bool = false) -> Shape? {
        guard let wall = host(p) else { return nil }
        var s = Shape(.window, on: wall, along: 0)
        s.settled = settled
        return pane(p, from: s)
    }

    private func pane(_ p: [Point], from old: Shape) -> Shape? {
        guard !isSlope, Shape.isPane(p), let wall = host(p) else { return nil }
        let first = x(wall.a), way = x(wall.b) > first ? 1.0 : -1
        var s = old
        s.host = wall.id
        s.setPane(p.map { Point(($0.x - first) * way, $0.y) })
        return s
    }

    /// A window's outline carried up to the roof, or to whatever is above it, with an even border.
    /// `wide` also takes it out to both sides, as far as the slopes or the next door or window.
    public func fill(_ s: Shape, wide: Bool, border: Double = 6) -> [Point]? {
        guard !isSlope, s.kind == .window, let b = box(of: s), let ends = reach(of: s) else { return nil }
        guard let wall = outlines.first(where: { Box(around: $0).contains(Point(b.middle, b.y0), slop: 0.01) }) else { return nil }
        var (lo, hi, top) = wide ? (ends.lo, ends.hi, height) : (b.x0, b.x1, height)
        for (id, o) in openings where id != s.id && o.y1 > b.y0 {
            if o.x1 <= b.x0 + 0.01 { if wide { lo = min(max(lo, o.x1 + border), b.x0) } }
            else if o.x0 >= b.x1 - 0.01 { if wide { hi = max(min(hi, o.x0 - border), b.x1) } }
            else if o.y0 >= b.y1 - 0.01 { top = min(top, o.y0 - border) }
        }
        var halves = [Half(Point3(-1, 0, 0), -lo), Half(Point3(1, 0, 0), hi), Half(Point3(0, -1, 0), -b.y0), Half(Point3(0, 1, 0), top)]
        for (p, q) in zip(wall, wall.dropFirst() + wall.prefix(1)) where max(p.y, q.y) > 0.01 {
            let d = (q - p) * (1 / max((q - p).length, 1e-9)), out = Point(d.y, -d.x)
            halves.append(Half(Point3(out, 0), out.dot(p) - border))
        }
        guard let cut = Sheet(points: wall.map { Point3($0, 0) }, edges: wall.map { _ in true }).within(halves) else { return nil }
        // Without corners that lie on top of each other or in line.
        var loop = cut.points.map { Point($0.x, $0.y) }
        while let i = loop.indices.first(where: { i in
            let (a, c) = (loop[(i + loop.count - 1) % loop.count], loop[(i + 1) % loop.count])
            return loop.count > 3 && loop[i].distance(toSegment: a, c) < 0.01
        }) { loop.remove(at: i) }
        return Shape.isPane(loop) ? loop : nil
    }
}
