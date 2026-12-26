import Foundation

/// One pencil stroke. Strokes with the same place in the same plane are the same stroke.
public struct Stroke {
    public struct Place: Hashable { let line, part: Int }
    public let place: Place
    public let points: [Point]
}

extension Face {
    /// Pencil shading in the plane of the face, as strokes on screen that run past its edges, to be clipped.
    /// The lines belong to the plane, not the face, so they carry on across a wall that is in several pieces.
    /// `angle` is measured from level.
    public func strokes(angle: Double, gap: Double) -> [Stroke] {
        let (u, v) = axes, n = normal * points[0].dot(normal)
        let dir = Point(cos(angle), sin(angle)), across = Point(-dir.y, dir.x)
        let p = points.map { Point($0.dot(u), $0.dot(v)) }, reach = p.map { $0.dot(across) / gap }
        let seed = Int((angle * 100).rounded()) &* 7919
        var out: [Stroke] = []
        for k in Int(reach.min()!.rounded(.down))...Int(reach.max()!.rounded(.up)) {
            let c = (Double(k) + 0.2 * Self.chance(seed &+ k, 0)) * gap
            // Where the line enters and leaves the face.
            var hits: [Double] = []
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count], d = a.dot(across) - c, e = b.dot(across) - c
                if (d < 0) != (e < 0) { hits.append((a + (b - a) * (d / (d - e))).dot(dir)) }
            }
            guard let from = hits.min(), let to = hits.max(), to - from > gap * 0.05 else { continue }
            // A row of long strokes, each a little off the last, with a slight bow, and overlapping where they meet.
            let long = gap * 22, phase = 0.5 * Self.chance(seed &+ k, 1)
            for m in Int((from / long - phase).rounded(.down))...Int((to / long - phase).rounded(.down)) {
                func some(_ i: Int) -> Double { Self.chance(seed &+ k, m &* 8 &+ i &+ 2) * gap }
                let a = (Double(m) + phase) * long - gap * 0.8 + some(0), b = (Double(m) + 1 + phase) * long + gap * 0.8 + some(1)
                let (off, end, bow) = (0.3 * some(2), 0.3 * some(3), 0.45 * some(4))
                out.append(Stroke(place: .init(line: k, part: m), points: (0...6).map { i in
                    let t = Double(i) / 6, q = across * (c + off + (end - off) * t + bow * 4 * t * (1 - t)) + dir * (a + (b - a) * t)
                    return Self.project(n + u * q.x + v * q.y)
                }))
            }
        }
        return out
    }

    private static func chance(_ a: Int, _ b: Int) -> Double {
        var z = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663)) &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 52) - 1
    }
}
