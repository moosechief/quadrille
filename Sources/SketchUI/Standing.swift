import AppKit
import SketchCore

/// The 3/4 view, shaded the way a pencil does it: more strokes, crossing, for less light.
extension Renderer {
    /// Paints faces already sorted back to front. `origin` is in projected units.
    func draw(_ scene: Solids.Scene) {
        let faces = scene.faces
        // The spacing is a real size, so it skews and shrinks with the walls. It halves or doubles to stay readable on screen.
        let gap = 7 / exp2(log2(7 * zoom / 5).rounded(.down)), drawn = setup.look != .clean
        let shade = NSColor.black, graphite = NSColor(white: 0.12, alpha: 1)

        func hatch(_ level: [Face], _ angle: Double, _ gap: Double, _ alpha: Double, _ pencil: NSColor? = nil) {
            guard drawn else { return }
            let path = NSBezierPath()
            var done: Set<Stroke.Place> = []
            for f in level {
                for s in f.strokes(angle: angle, gap: gap) where done.insert(s.place).inserted { path.append(polygon(s.points.map(toScreen), closed: false)) }
            }
            path.lineWidth = 1
            path.lineCapStyle = .round
            (pencil ?? graphite).withAlphaComponent(alpha).setStroke()
            path.stroke()
        }

        /// Paints faces in one plane as a single surface, so nothing shows where joined walls overlap.
        func paint(_ level: [Face]) {
            guard let f = level.first, let g = NSGraphicsContext.current?.cgContext else { return }
            let surface = NSBezierPath()
            for f in level { surface.append(polygon(f.outline.map(toScreen))) }
            // Out of the sun, the left wall is a little lighter than the right, so the corner reads even when both are dark.
            let dark = f.isLevelGround ? 0.82 : f.facesLeft ? 0.81 : 0.74
            let soil = f.isEarth || f.isGround
            let color = soil ? (paperColor.blended(withFraction: f.isEarth ? 0.24 : 0.13, of: ink) ?? paperColor).withAlphaComponent(1) : NSColor(white: f.sunlight > 0 ? (f.isSlope ? 0.84 + 0.14 * f.sunlight : 0.88 + 0.12 * f.sunlight) : dark, alpha: 1)
            color.setFill()
            surface.fill()
            // A hairline of the same color closes the seams between pieces.
            color.setStroke()
            surface.lineWidth = 0.6
            surface.stroke()
            g.saveGState()
            defer { g.restoreGState() }
            surface.addClip()
            // The two walls in view are skewed opposite ways, so the crossing strokes lean to suit.
            let slant = 0.95, cross = f.facesLeft ? -1.15 : -0.75
            if f.isEarth {
                hatch(level, slant, gap * 1.5, 0.45, ink)
                hatch(level, cross, gap * 3, 0.3, ink)
                return
            }
            if f.isGround, f.sunlight > 0 {
                // Bare, so that what lies on it reads.
            } else if f.isSlope, f.sunlight > 0 {
                // Down the slope, the way rain runs, and closer together on the darker side.
                hatch(level, 1.5, gap * (f.sunlight > 0.75 ? 3 : 1.5), 0.3)
            } else if f.sunlight <= 0 {
                hatch(level, slant, gap, 0.42)
                if !f.facesLeft { hatch(level, cross, gap * 1.5, 0.32) }
            } else if !f.isLevelGround {
                hatch(level, slant, gap * 2, 0.28)
            }
            // All one path, so shadows that overlap don't get darker.
            let cast = NSBezierPath()
            for s in level.flatMap(\.shadows) { cast.append(polygon(s.map { toScreen(Face.project($0)) })) }
            guard !cast.isEmpty else { return }
            (f.isDaylit && !f.isGround ? NSColor(white: dark, alpha: 1) : shade.withAlphaComponent(f.isGround ? 0.22 : 0.17)).setFill()
            cast.fill()
            cast.addClip()
            if f.isLevelGround || f.isGround { hatch(level, slant, gap, 0.38) } else {
                hatch(level, slant, gap, 0.3)
                if !f.isDaylit || !f.facesLeft { hatch(level, cross, gap * 1.5, 0.3) }
            }
        }

        var i = 0
        while i < faces.count {
            // Fill everything in one plane before outlining any of it, so joined walls don't nick each other's lines.
            var end = i + 1
            while end < faces.count, faces[end].isLevel(with: faces[i]) { end += 1 }
            paint(faces[i..<end].filter { !$0.isGlass && !$0.isInk })
            NSColor.systemTeal.withAlphaComponent(0.3).setFill()
            for f in faces[i..<end] where f.isGlass { polygon(f.outline.map(toScreen)).fill() }
            let edges = NSBezierPath()
            for f in faces[i..<end] where !f.isInk {
                let p = f.outline.map(toScreen)
                for k in p.indices where f.edges[k] {
                    edges.move(to: p[k])
                    edges.line(to: p[(k + 1) % p.count])
                }
            }
            edges.lineWidth = 1.2
            edges.lineCapStyle = .round
            let onGround = faces[i..<end].contains { $0.isGround || $0.isEarth }
            (onGround ? ink : graphite).setStroke()
            edges.stroke()
            for f in faces[i..<end] where f.isInk {
                drawMark(f, onGround ? ink : graphite)
                drawName(f, onGround ? ink : graphite)
            }
            i = end
        }
    }

    /// The broken outline of an area. Dashes count from where the whole outline starts, so they run on across pieces.
    private func drawMark(_ f: Face, _ color: NSColor) {
        guard let mark = f.mark, let dash = Self.dash(mark.style) else { return }
        let loop = mark.loop.map { toScreen(Face.project($0)) }, p = f.outline.map(toScreen), width = mark.style == .dotted ? 2.4 : 1.4
        var before = [0.0]
        for i in loop.indices { let d = loop[(i + 1) % loop.count] - loop[i]; before.append(before[i] + hypot(d.x, d.y)) }
        color.setStroke()
        for k in p.indices where f.edges[k] {
            let (a, b) = (p[k], p[(k + 1) % p.count]), mid = Point((a.x + b.x) / 2, (a.y + b.y) / 2)
            func away(_ i: Int) -> Double { let (q, r) = (loop[i], loop[(i + 1) % loop.count]); return mid.distance(toSegment: Point(q.x, q.y), Point(r.x, r.y)) }
            let side = loop.indices.min { away($0) < away($1) }!
            func along(_ q: CGPoint) -> Double { let d = q - loop[side]; return before[side] + hypot(d.x, d.y) }
            let (first, last) = along(a) < along(b) ? (a, b) : (b, a), path = NSBezierPath()
            path.move(to: first)
            path.line(to: last)
            path.lineWidth = width
            path.lineCapStyle = .round
            path.setLineDash(dash, count: 2, phase: along(first))
            path.stroke()
        }
    }

    /// Words lying on a floor, as much of them as is on this piece.
    private func drawName(_ f: Face, _ color: NSColor) {
        guard let n = f.name, let g = NSGraphicsContext.current?.cgContext, n.textSize * zoom > 1 else { return }
        let o = toScreen(Face.project(n.corner)), u = Face.project(n.right), v = Face.project(n.down)
        g.saveGState()
        defer { g.restoreGState() }
        polygon(f.outline.map(toScreen)).addClip()
        g.concatenate(CGAffineTransform(a: u.x, b: u.y, c: v.x, d: v.y, tx: o.x, ty: o.y))
        NSAttributedString(string: n.text, attributes: [.font: Editor.font(n.textSize * zoom), .foregroundColor: color]).draw(at: .zero)
    }

    /// A renderer fitting a frame in `size`.
    static func framing(_ f: Solids.Frame, size: CGSize, margin: Double, setup: Setup) -> Renderer? {
        guard f.half.x > 0, f.half.y > 0 else { return nil }
        let zoom = min(max(size.width - 2 * margin, 50) / (2 * f.half.x), max(size.height - 2 * margin, 50) / (2 * f.half.y))
        return Renderer(zoom: zoom, origin: Point(f.center.x - size.width / 2 / zoom, f.center.y - size.height / 2 / zoom), size: size, setup: setup)
    }
}
