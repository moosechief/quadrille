import AppKit
import SketchCore

/// The 3/4 view, shaded the way a pencil does it: more strokes, crossing, for less light.
extension Renderer {
    /// Paints faces already sorted back to front. `origin` is in projected units.
    func draw(_ faces: [Face]) {
        // The spacing is a real size, so it skews and shrinks with the walls. It halves or doubles to stay readable on screen.
        let gap = 7 / exp2(log2(7 * zoom / 5).rounded(.down)), drawn = setup.look != .clean
        let shade = NSColor.black, graphite = NSColor(white: 0.12, alpha: 1)

        func hatch(_ level: [Face], _ angle: Double, _ gap: Double, _ alpha: Double) {
            guard drawn else { return }
            let path = NSBezierPath()
            var done: Set<Stroke.Place> = []
            for f in level {
                for s in f.strokes(angle: angle, gap: gap) where done.insert(s.place).inserted { path.append(polygon(s.points.map(toScreen), closed: false)) }
            }
            path.lineWidth = 1
            path.lineCapStyle = .round
            graphite.withAlphaComponent(alpha).setStroke()
            path.stroke()
        }

        /// Paints faces in one plane as a single surface, so nothing shows where joined walls overlap.
        func paint(_ level: [Face]) {
            guard let f = level.first, let g = NSGraphicsContext.current?.cgContext else { return }
            let surface = NSBezierPath()
            for f in level { surface.append(polygon(f.outline.map(toScreen))) }
            // Out of the sun, the left wall is a little lighter than the right, so the corner reads even when both are dark.
            let dark = f.isLevelGround ? 0.82 : f.facesLeft ? 0.81 : 0.74
            let color = f.isGround ? ink.withAlphaComponent(0.13) : NSColor(white: f.sunlight > 0 ? 0.88 + 0.12 * f.sunlight : dark, alpha: 1)
            color.setFill()
            surface.fill()
            if !f.isGround {
                // A hairline of the same color closes the seams between pieces.
                color.setStroke()
                surface.lineWidth = 0.6
                surface.stroke()
            }
            g.saveGState()
            defer { g.restoreGState() }
            surface.addClip()
            // The two walls in view are skewed opposite ways, so the crossing strokes lean to suit.
            let slant = 0.95, cross = f.facesLeft ? -1.15 : -0.75
            if f.sunlight <= 0 {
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
            if f.isLevelGround { hatch(level, slant, gap, 0.38) } else {
                hatch(level, slant, gap, 0.3)
                if !f.isDaylit || !f.facesLeft { hatch(level, cross, gap * 1.5, 0.3) }
            }
        }

        var i = 0
        while i < faces.count {
            // Fill everything in one plane before outlining any of it, so joined walls don't nick each other's lines.
            var end = i + 1
            while end < faces.count, faces[end].isLevel(with: faces[i]) { end += 1 }
            paint(faces[i..<end].filter { !$0.isGlass })
            NSColor.systemTeal.withAlphaComponent(0.3).setFill()
            for f in faces[i..<end] where f.isGlass { polygon(f.outline.map(toScreen)).fill() }
            let edges = NSBezierPath()
            for f in faces[i..<end] {
                let p = f.outline.map(toScreen)
                for k in p.indices where f.edges[k] {
                    edges.move(to: p[k])
                    edges.line(to: p[(k + 1) % p.count])
                }
            }
            edges.lineWidth = 1.2
            edges.lineCapStyle = .round
            graphite.setStroke()
            edges.stroke()
            i = end
        }
    }

    /// A renderer framing `faces` in `size`.
    static func framing(_ faces: [Face], size: CGSize, margin: Double, setup: Setup) -> Renderer? {
        let p = faces.flatMap(\.outline)
        guard let x0 = p.map(\.x).min(), let x1 = p.map(\.x).max(), let y0 = p.map(\.y).min(), let y1 = p.map(\.y).max() else { return nil }
        let zoom = min(max(size.width - 2 * margin, 50) / max(x1 - x0, 0.01), max(size.height - 2 * margin, 50) / max(y1 - y0, 0.01))
        return Renderer(zoom: zoom, origin: Point((x0 + x1) / 2 - size.width / 2 / zoom, (y0 + y1) / 2 - size.height / 2 / zoom), size: size, setup: setup)
    }
}
