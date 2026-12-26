import AppKit

/// Hand-drawn versions of lines. The wobble comes from the shape's identity, so it never flickers,
/// and it is only ever drawn: the shape itself keeps its exact position.
struct Rough {
    private var state: UInt64

    init(_ id: UUID, pass: UInt64 = 0) {
        state = withUnsafeBytes(of: id.uuid) { $0.reduce(1469598103934665603 &+ pass) { ($0 ^ UInt64($1)) &* 1099511628211 } }
    }

    /// -1...1
    private mutating func next() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 52) - 1
    }

    /// A line gone over twice by hand, the way Excalidraw draws one: two long, slightly bowed passes
    /// that merge and part along the way, and don't quite agree at the ends. Everything scales smoothly
    /// with the length, so a line being stretched holds its character. One pass will do for shading.
    mutating func pencil(from a: CGPoint, to b: CGPoint, loose: Double, passes: Int = 2) -> NSBezierPath {
        let path = NSBezierPath(), d = b - a, l = hypot(d.x, d.y)
        guard l > 0 else { return path }
        // Long lines wander less for their length.
        let calm = min(1, max(0.45, 4.0 / 3 - l / 600))
        let most = min(2, l / 10) * loose * calm, bow = l / 100 * loose * calm
        for pass in 0..<passes {
            let off = pass == 0 ? most : most / 2, part = 0.3 + 0.1 * next(), bend = next() * bow
            func near(_ t: Double, _ bend: Double) -> CGPoint {
                CGPoint(x: a.x + d.x * t - d.y / l * bend + next() * off, y: a.y + d.y * t + d.x / l * bend + next() * off)
            }
            path.move(to: near(0, 0))
            let c1 = near(part, bend), c2 = near(2 * part, bend)
            path.curve(to: near(1, 0), controlPoint1: c1, controlPoint2: c2)
        }
        path.lineCapStyle = .round
        return path
    }

    /// A circle, ellipse or arc drawn by hand. Each pass is a little out of round, and going
    /// all the way around it overlaps its own start without quite meeting it.
    mutating func round(_ center: CGPoint, _ rx: Double, _ ry: Double, rotation: Double = 0, from: Double = 0, turn: Double = 2 * .pi,
                        loose: Double, passes: Int = 2) -> NSBezierPath {
        let path = NSBezierPath(), full = abs(turn) >= 2 * .pi, most = min(1.6, min(rx, ry) / 12) * loose
        for _ in 0..<passes {
            let start = full ? next() * .pi : from, sweep = full ? turn + 0.2 + 0.1 * next() : turn
            let (p1, p2, drift) = (next() * .pi, next() * .pi, next()), (k1, k2) = (0.7 * next(), 0.6 * next())
            for i in 0...96 {
                let t = Double(i) / 96, a = start + sweep * t
                let off = most * (k1 * cos(a + p1) + k2 * cos(2 * a + p2) + drift * (t - 0.5))
                let x = (rx + off) * cos(a), y = (ry + off) * sin(a)
                let q = CGPoint(x: center.x + x * cos(rotation) - y * sin(rotation), y: center.y + x * sin(rotation) + y * cos(rotation))
                i == 0 ? path.move(to: q) : path.line(to: q)
            }
        }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }
}
