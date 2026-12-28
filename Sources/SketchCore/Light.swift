import Foundation

/// Something that stands in the light: a flat convex outline, from one height to another, and within any planes that cut it.
struct Block {
    let loop: [Point]
    let from, to: Double
    let cuts: [Half]
    private let solid: [Sheet]

    init(loop: [Point], from: Double, to: Double, cuts: [Half] = []) {
        (self.loop, self.from, self.to, self.cuts) = (loop, from, to, cuts)
        var all = Sheet.solid(loop, from, to, cuts)
        // The cut faces too: where two of them meet is a corner no other side has, and a piece from the middle has only those.
        if !cuts.isEmpty {
            let (x, y) = (loop.map(\.x), loop.map(\.y)), sides = Solids.upright(loop) + [Half(Point3(0, 0, 1), to), Half(Point3(0, 0, -1), -from)]
            let box = [Point(x.min()!, y.min()!), Point(x.max()!, y.min()!), Point(x.max()!, y.max()!), Point(x.min()!, y.max()!)]
            for (i, h) in cuts.enumerated() where abs(h.n.z) > 1e-6 {
                let face = Sheet(points: box.map { Point3($0, (h.c - h.n.x * $0.x - h.n.y * $0.y) / h.n.z) }, edges: box.map { _ in false })
                if let s = face.within(sides + cuts.indices.filter { $0 != i }.map { cuts[$0] }) { all.append(s) }
            }
        }
        solid = all
    }
    var isEmpty: Bool { solid.isEmpty }

    /// The corners of the part in front of a plane, including where the plane cuts it.
    func inFront(of p: Point3, _ n: Point3) -> [Point3] {
        var out: [Point3] = []
        for s in solid {
            let d = s.points.map { ($0 - p).dot(n) - 0.01 }
            for i in d.indices {
                let j = (i + 1) % d.count
                if d[i] > 0 { out.append(s.points[i]) }
                if d[i] * d[j] < 0 { out.append(s.points[i] + (s.points[j] - s.points[i]) * (d[i] / (d[i] - d[j]))) }
            }
        }
        return out
    }
}

/// The light in the 3/4 view.
public enum Light {
    /// Toward the sun in the usual light, which is for reading shapes rather than real. It stays over the viewer's left shoulder from every corner, so the two visible sides always differ.
    static let sun: Point3 = { let v = Point3(-0.30, 0.45, 1); return v * (1 / v.dot(v).squareRoot()) }()

    /// Where the blocks keep the sun off a face, as shapes on its plane. They can overlap, and run past the face's edges.
    static func shadows(on f: Face, from blocks: [Block], sun: Point3) -> [[Point3]] {
        let n = f.normal, facing = n.dot(sun), p = f.points[0]
        guard facing > 0.01 else { return [] }
        let (u, v) = f.axes, own = f.points.map { Point(($0 - p).dot(u), ($0 - p).dot(v)) }
        func range(_ q: [Point]) -> (Point, Point) {
            q.reduce((q[0], q[0])) { (Point(min($0.0.x, $1.x), min($0.0.y, $1.y)), Point(max($0.1.x, $1.x), max($0.1.y, $1.y))) }
        }
        let (lo, hi) = range(own)
        return blocks.compactMap { b in
            let ends = b.inFront(of: p, n)
            guard ends.count > 2 else { return nil }
            let hull = hull(ends.map { q in
                let hit = q - sun * ((q - p).dot(n) / facing) - p
                return Point(hit.dot(u), hit.dot(v))
            })
            guard hull.count > 2 else { return nil }
            let (a, z) = range(hull)
            guard a.x < hi.x, z.x > lo.x, a.y < hi.y, z.y > lo.y else { return nil }
            return hull.map { p + u * $0.x + v * $0.y }
        }
    }

    /// The outline of a set of points, always wound the same way.
    static func hull(_ points: [Point]) -> [Point] {
        // Sorted along an odd angle: corners often line up with the page, and rounding would put those out of order.
        let p = points.map { ($0, $0.x * 0.7412 + $0.y * 0.6713) }.sorted { $0.1 < $1.1 }.map(\.0)
        func half(_ p: [Point]) -> [Point] {
            var h: [Point] = []
            for q in p {
                while h.count > 1, (h[h.count - 1] - h[h.count - 2]).cross(q - h[h.count - 1]) <= 1e-9 { h.removeLast() }
                h.append(q)
            }
            return Array(h.dropLast())
        }
        return half(p) + half(p.reversed())
    }
}

extension Face {
    /// Two directions across the face: level, then up it (or, on a floor, x and y). Faces in one plane share them.
    public var axes: (Point3, Point3) {
        guard abs(normal.z) < 0.999 else { return (Point3(1, 0, 0), Point3(0, 1, 0)) }
        let l = hypot(normal.x, normal.y), u = Point3(-normal.y / l, normal.x / l, 0)
        return (u, normal.cross(u))
    }

    /// Of the two walls in view, the one on the left.
    public var facesLeft: Bool { abs(normal.y) > abs(normal.x) }
    /// A roof slope, or its underside.
    public var isSlope: Bool { abs(normal.z) > 0.01 && normal.z < 0.999 }
    public var isLevelGround: Bool { normal.z > 0.999 }
}
