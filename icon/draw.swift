// Draws the app icon's layers with the app's own pencil. Run icon/draw.sh to redraw them.
import AppKit

func - (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x - r.x, y: l.y - r.y) }

@main struct Draw {
    static let mid = CGPoint(x: 512, y: 512), outer = 320.0, inner = 192.0, square = 160.0
    /// The Q is pencil from here, half way around; the other half is settled. Angles run clockwise from the right.
    static let split = Double.pi / 2 + 0.3
    static let id = UUID(uuidString: "6BA7B810-9DAD-11D1-80B4-00C04FD430C8")!

    static func save(_ name: String, _ draw: () -> Void) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let g = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        g.translateBy(x: 0, y: 1024)
        g.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        draw()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + name + ".png"))
    }

    static func grid(_ color: NSColor) {
        color.setStroke()
        for k in -3...3 {
            let p = NSBezierPath(), v = 512 + Double(k) * square
            p.move(to: CGPoint(x: v, y: 0)); p.line(to: CGPoint(x: v, y: 1024))
            p.move(to: CGPoint(x: 0, y: v)); p.line(to: CGPoint(x: 1024, y: v))
            p.lineWidth = 9
            p.stroke()
        }
    }

    /// Half of the ring, from `start` clockwise.
    static func half(_ start: Double) -> NSBezierPath {
        let p = NSBezierPath()
        for i in 0...180 { let a = start + .pi * Double(i) / 180, q = CGPoint(x: 512 + outer * cos(a), y: 512 + outer * sin(a)); i == 0 ? p.move(to: q) : p.line(to: q) }
        for i in (0...180).reversed() { let a = start + .pi * Double(i) / 180; p.line(to: CGPoint(x: 512 + inner * cos(a), y: 512 + inner * sin(a))) }
        p.close()
        return p
    }

    static func q(_ ink: NSColor) {
        ink.set()
        half(split + .pi).fill()
        // The tail crosses the ring on the settled side.
        let tail = NSBezierPath(), u = cos(Double.pi / 4)
        tail.move(to: CGPoint(x: 512 + 105 * u, y: 512 + 105 * u))
        tail.line(to: CGPoint(x: 512 + 445 * u, y: 512 + 445 * u))
        tail.lineWidth = 118
        tail.stroke()

        // Pencil half: loose shading that starts and stops near the edges, never right on them.
        let tilt = -0.82, dir = CGPoint(x: cos(tilt), y: sin(tilt))
        for k in -16...16 {
            var wide = SplitMix(seed: UInt64(k + 40))
            let away = Double(k) * 37 + wide.next() * 6
            func at(_ t: Double) -> CGPoint { CGPoint(x: 512 - dir.y * away + dir.x * t, y: 512 + dir.x * away + dir.y * t) }
            func inside(_ t: Double) -> Bool {
                let p = at(t), r = hypot(p.x - 512, p.y - 512), a = remainder(atan2(p.y - 512, p.x - 512) - split - .pi / 2, 2 * .pi)
                return r < outer && r > inner && abs(a) < .pi / 2
            }
            var start: Double?
            for t in stride(from: -400.0, through: 400, by: 1) {
                if inside(t), start == nil { start = t }
                if !inside(t), let s = start {
                    start = nil
                    guard t - s > 24 else { continue }
                    var r = Rough(id, pass: UInt64(300 + k * 7))
                    let line = r.pencil(from: at(s + wide.next() * 13), to: at(t + wide.next() * 13), loose: 4, passes: 1)
                    line.lineWidth = 11 + wide.next() * 2.5
                    line.stroke()
                }
            }
        }
        // Each edge gone over twice, the passes crossing and parting.
        for (i, radius) in [outer - 6, inner + 5].enumerated() {
            for pass in 0..<2 {
                var r = Rough(id, pass: UInt64(20 + i * 2 + pass))
                let off = pass == 0 ? 9.0 : -9.0
                let edge = r.round(CGPoint(x: 512 + off * 0.5, y: 512 - off), radius + off * 0.4, radius - off * 0.3, rotation: 0.5, from: split - 0.5 - (pass == 0 ? 0.10 : 0.03),
                                   turn: .pi + (pass == 0 ? 0.14 : 0.10), loose: 6, passes: 1)
                edge.lineWidth = pass == 0 ? 14 : 11
                edge.stroke()
            }
        }
    }

    /// Small repeatable random numbers, -1...1.
    struct SplitMix {
        var seed: UInt64
        mutating func next() -> Double {
            seed &+= 0x9E3779B97F4A7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 52) - 1
        }
    }

    static func main() throws {
        try save("grid-light") { grid(NSColor(srgbRed: 0.45, green: 0.80, blue: 0.84, alpha: 1)) }
        try save("grid-dark") { grid(NSColor(srgbRed: 0.20, green: 0.42, blue: 0.46, alpha: 1)) }
        try save("q-light") { q(NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 1)) }
        try save("q-dark") { q(NSColor(srgbRed: 0.93, green: 0.94, blue: 0.95, alpha: 1)) }
    }
}
