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

    mutating func path(_ points: [CGPoint], closed: Bool, ends: Double = 1.8) -> NSBezierPath {
        let path = NSBezierPath()
        guard points.count > 1 else { return path }
        var p = points.map { CGPoint(x: $0.x + next() * ends, y: $0.y + next() * ends) }
        if closed { p.append(p[0]) }
        path.move(to: p[0])
        for (s, e) in zip(p, p.dropFirst()) {
            let d = CGPoint(x: e.x - s.x, y: e.y - s.y), l = hypot(d.x, d.y)
            let bow = min(5, l * 0.035)
            func bend(_ t: Double) -> CGPoint {
                let k = next() * bow / max(l, 1)
                return CGPoint(x: s.x + d.x * t - d.y * k, y: s.y + d.y * t + d.x * k)
            }
            path.curve(to: e, controlPoint1: bend(0.33), controlPoint2: bend(0.67))
        }
        if closed { path.close() }
        return path
    }

    mutating func ellipse(_ center: CGPoint, _ rx: Double, _ ry: Double, rotation: Double) -> NSBezierPath {
        let wobble = min(2.0, min(rx, ry) * 0.05)
        let path = NSBezierPath(ovalIn: CGRect(x: -rx + next() * wobble, y: -ry + next() * wobble, width: 2 * rx + next() * wobble, height: 2 * ry + next() * wobble))
        var t = AffineTransform(translationByX: center.x, byY: center.y)
        t.rotate(byRadians: rotation + next() * 0.015)
        path.transform(using: t)
        return path
    }
}
