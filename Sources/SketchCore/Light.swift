import Foundation

/// Something that stands in the light: a flat convex outline, from one height to another.
struct Block {
    var loop: [Point]
    var from, to: Double

    /// The corners of the part in front of a plane, including where the plane cuts it.
    func inFront(of p: Point3, _ n: Point3) -> [Point3] {
        let low = loop.map { Point3($0, from) }, high = loop.map { Point3($0, to) }
        func d(_ q: Point3) -> Double { (q - p).dot(n) - 0.01 }
        var out = (low + high).filter { d($0) > 0 }
        guard !out.isEmpty else { return [] }
        for i in loop.indices {
            let j = (i + 1) % loop.count
            for (a, b) in [(low[i], low[j]), (high[i], high[j]), (low[i], high[i])] where d(a) * d(b) < 0 {
                out.append(a + (b - a) * (d(a) / (d(a) - d(b))))
            }
        }
        return out
    }
}

/// The light in the 3/4 view.
public enum Light {
    /// Toward the sun. It stays over the viewer's left shoulder from every corner, so the two visible sides always differ.
    static let sun: Point3 = { let v = Point3(-0.30, 0.45, 1); return v * (1 / v.dot(v).squareRoot()) }()

    /// Where the blocks keep the sun off a face, as shapes on its plane. They can overlap, and run past the face's edges.
    static func shadows(on f: Face, from blocks: [Block]) -> [[Point3]] {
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
        let p = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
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

    /// How squarely the sun strikes it, 0 to 1. Shadows cast by other things are in `shadows`.
    public var sunlight: Double { max(0, normal.dot(Light.sun)) }
    /// Of the two walls in view, the one on the left.
    public var facesLeft: Bool { abs(normal.y) > abs(normal.x) }
    public var isLevelGround: Bool { normal.z > 0.999 }
}
