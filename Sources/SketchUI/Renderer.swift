import AppKit
import SketchCore

/// Draws paper and shapes at a given zoom. The window, pictures and PDFs all go through here.
struct Renderer {
    /// Points per real inch, and the paper position at the top-left corner.
    var zoom: Double
    var origin: Point
    var size: CGSize
    var setup: Setup

    let paperColor = NSColor.textBackgroundColor, ink = NSColor.labelColor, accent = NSColor.controlAccentColor

    var units: UnitSystem { setup.units }
    var grid: Grid { Grid(pointsPerInch: zoom, units: units) }
    func toPaper(_ p: CGPoint) -> Point { Point(origin.x + p.x / zoom, origin.y + p.y / zoom) }
    func toScreen(_ p: Point) -> CGPoint { CGPoint(x: (p.x - origin.x) * zoom, y: (p.y - origin.y) * zoom) }

    func isRough(_ s: Shape) -> Bool {
        switch setup.look {
        case .asMarked: !s.settled
        case .rough: true
        case .clean: false
        }
    }

    func draw(_ d: Drawing, active: Set<UUID>) {
        func color(_ s: Shape) -> NSColor { active.contains(s.id) ? accent : ink }
        for s in d.shapes where s.kind == .rectangle || s.kind == .ellipse || s.kind == .polygon {
            let fill = outline(s, pass: 0)
            color(s).withAlphaComponent(0.07).setFill()
            fill.fill()
            stroke(s, color(s), 1.5)
        }
        for s in d.shapes where s.kind == .line { stroke(s, color(s), 2) }

        // All edges first, then all fills, so joined walls read as one piece.
        let walls = d.shapes.filter { $0.kind == .wall }.map { s -> (Shape, NSBezierPath) in
            let points = d.outline(of: s).map(toScreen)
            var rough = Rough(s.id)
            return (s, isRough(s) ? rough.path(points, closed: true, ends: 0) : polygon(points))
        }
        for (s, path) in walls {
            color(s).setStroke()
            path.lineWidth = 3
            path.lineJoinStyle = .miter
            path.stroke()
        }
        for (s, path) in walls {
            let base = active.contains(s.id) ? accent : NSColor.systemGray
            (base.blended(withFraction: isRough(s) ? 0.72 : active.contains(s.id) ? 0.45 : 0, of: paperColor) ?? base).setFill()
            path.fill()
        }
        for s in d.shapes where s.isOpening { drawOpening(s, color(s)) }
        for s in d.shapes where s.kind == .text { drawText(s, color(s)) }
    }

    func polygon(_ p: [CGPoint], closed: Bool = true) -> NSBezierPath {
        let path = NSBezierPath()
        for (i, q) in p.enumerated() { i == 0 ? path.move(to: q) : path.line(to: q) }
        if closed && !p.isEmpty { path.close() }
        return path
    }

    func outline(_ s: Shape, pass: UInt64) -> NSBezierPath {
        var rough = Rough(s.id, pass: pass)
        if s.kind == .ellipse {
            let c = toScreen(s.center), rx = s.width / 2 * zoom, ry = s.depth / 2 * zoom
            if isRough(s) { return rough.ellipse(c, rx, ry, rotation: s.rotation) }
            let path = NSBezierPath(ovalIn: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry))
            var t = AffineTransform(translationByX: c.x, byY: c.y)
            t.rotate(byRadians: s.rotation)
            path.transform(using: t)
            return path
        }
        let p = s.corners.map(toScreen)
        return isRough(s) ? rough.path(p, closed: !s.isLinear) : polygon(p, closed: !s.isLinear)
    }

    /// Rough shapes get two loose strokes, like going over a pencil line twice.
    func stroke(_ s: Shape, _ color: NSColor, _ width: Double) {
        color.setStroke()
        for pass in 0..<(isRough(s) ? 2 : 1) {
            let path = outline(s, pass: UInt64(pass))
            path.lineWidth = isRough(s) ? width * 0.75 : width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    func drawOpening(_ s: Shape, _ color: NSColor) {
        guard s.length > 0 else { return }
        let u = (s.b - s.a) * (1 / s.length), n = Point(-u.y, u.x), half = s.thickness / 2, rough = isRough(s)
        var pass: UInt64 = 0
        func line(_ p: Point, _ q: Point, _ width: Double = 1.5) {
            var r = Rough(s.id, pass: pass)
            pass += 1
            let ends = [p, q].map(toScreen), path = rough ? r.path(ends, closed: false, ends: 0.5) : polygon(ends, closed: false)
            path.lineWidth = width
            path.stroke()
        }
        // Clear the wall, a little past its outline.
        let over = half + 2 / zoom
        paperColor.setFill()
        polygon([s.a + n * over, s.b + n * over, s.b - n * over, s.a - n * over].map(toScreen)).fill()
        color.setStroke()
        line(s.a + n * half, s.a - n * half, 2.5)
        line(s.b + n * half, s.b - n * half, 2.5)
        if s.kind == .window {
            for k in [-1.0, 0, 1] { line(s.a + n * (half * k), s.b + n * (half * k)) }
        } else {
            let side = s.swing & 2 == 0 ? 1.0 : -1.0
            let (hinge, latch) = s.swing & 1 == 0 ? (s.a, s.b) : (s.b, s.a)
            let open = hinge + n * (side * s.span)
            line(hinge, open, 2.5)
            let c = toScreen(hinge), from = toScreen(latch) - c, to = toScreen(open) - c
            let start = atan2(from.y, from.x), turn = remainder(atan2(to.y, to.x) - start, 2 * .pi), r = s.span * zoom
            let arc = NSBezierPath()
            for i in 0...24 {
                let a = start + turn * Double(i) / 24, p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                i == 0 ? arc.move(to: p) : arc.line(to: p)
            }
            arc.lineWidth = 1
            if rough { arc.setLineDash([5, 4], count: 2, phase: 0) }
            arc.stroke()
        }
    }

    func drawText(_ s: Shape, _ color: NSColor) {
        guard let g = NSGraphicsContext.current?.cgContext, s.textSize * zoom > 1 else { return }
        let c = toScreen(s.center)
        g.saveGState()
        g.translateBy(x: c.x, y: c.y)
        g.rotate(by: s.rotation)
        NSAttributedString(string: s.text, attributes: [.font: Editor.font(s.textSize * zoom), .foregroundColor: color])
            .draw(at: CGPoint(x: -s.width / 2 * zoom, y: -s.depth / 2 * zoom))
        g.restoreGState()
    }

    func drawPaper() {
        let g = grid, a = toPaper(.zero), b = toPaper(CGPoint(x: size.width, y: size.height))
        let every = Int((g.major / g.step).rounded()), minor = NSBezierPath(), major = NSBezierPath()
        func range(_ lo: Double, _ hi: Double) -> ClosedRange<Int> { Int(lo.rounded(.down))...Int(hi.rounded(.up)) }
        func line(_ i: Int, _ p: CGPoint, _ q: CGPoint) {
            let path = i % every == 0 ? major : minor
            path.move(to: p)
            path.line(to: q)
        }
        switch setup.paper {
        case .square, .isometric:
            let iso = setup.paper == .isometric, across = iso ? g.step * cos(.pi / 6) : g.step
            for i in range(a.x / across, b.x / across) {
                let x = toScreen(Point(Double(i) * across, 0)).x.rounded() + 0.5
                line(i, CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height))
            }
            for slope in iso ? [tan(.pi / 6), -tan(.pi / 6)] : [0.0] {
                let lift = [a.x * slope, b.x * slope]
                for i in range((a.y - lift.max()!) / g.step, (b.y - lift.min()!) / g.step) {
                    let y = Double(i) * g.step
                    var p = toScreen(Point(a.x, y + lift[0])), q = toScreen(Point(b.x, y + lift[1]))
                    if !iso { p.y = p.y.rounded() + 0.5; q.y = p.y }
                    line(i, p, q)
                }
            }
            NSColor.systemTeal.withAlphaComponent(0.18).setStroke(); minor.stroke()
            NSColor.systemTeal.withAlphaComponent(0.45).setStroke(); major.stroke()
        case .dot:
            for i in range(a.x / g.step, b.x / g.step) {
                for j in range(a.y / g.step, b.y / g.step) {
                    let c = toScreen(Point(Double(i) * g.step, Double(j) * g.step))
                    let big = i % every == 0 && j % every == 0, r = big ? 1.75 : 1.0
                    (big ? major : minor).appendRect(CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                }
            }
            NSColor.secondaryLabelColor.withAlphaComponent(0.35).setFill(); minor.fill()
            NSColor.secondaryLabelColor.withAlphaComponent(0.7).setFill(); major.fill()
        }
    }

    func dot(_ c: CGPoint) {
        let dot = NSBezierPath(ovalIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        paperColor.setFill(); dot.fill()
        accent.setStroke(); dot.lineWidth = 2; dot.stroke()
    }

    // MARK: Sizes

    /// Dimension lines for shapes marked to show their sizes, or for all of them.
    func drawDimensions(_ d: Drawing, except: UUID? = nil) {
        guard let (lo, hi) = d.extent else { return }
        for s in d.shapes where (s.labeled || setup.showSizes) && s.id != except {
            drawSizes(s, in: d, color: ink, middle: (lo + hi) * 0.5)
        }
    }

    /// Labels a shape's sizes. With `middle`, adds dimension lines and keeps them on the side away from it.
    func drawSizes(_ s: Shape, in d: Drawing, typing: Typing? = nil, color: NSColor? = nil, middle: Point? = nil) {
        func text(_ m: Measure, _ v: Double) -> (String, Bool) {
            if let t = typing, t.dimension == m {
                let reading = units.parse(t.text).map { "  = " + units.format($0) } ?? ""
                return (t.text + "|" + reading, true)
            }
            let inside = m == .length ? d.insideLength(of: s).map { "  (\(units.format($0)) inside)" } ?? "" : ""
            return (units.format(v) + inside, false)
        }
        /// Labels a side on whichever hand faces away from `inside`, or above it.
        func side(_ p: Point, _ q: Point, _ t: (String, Bool), gap: Double, inside: Point? = nil) {
            let a = toScreen(p), b = toScreen(q), l = max(hypot(b.x - a.x, b.y - a.y), 1), away = inside ?? middle
            let u = CGPoint(x: (b.x - a.x) / l, y: (b.y - a.y) / l), mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            var n = CGPoint(x: u.y, y: -u.x)
            let flip: Bool
            if let c = away.map(toScreen) { flip = n.x * (mid.x - c.x) + n.y * (mid.y - c.y) < 0 }
            else { flip = n.y > 0.01 || (abs(n.y) <= 0.01 && n.x < 0) }
            if flip { n = CGPoint(x: -n.x, y: -n.y) }
            if middle != nil {
                let path = NSBezierPath()
                func at(_ e: CGPoint, _ along: Double, _ out: Double) -> CGPoint { CGPoint(x: e.x + u.x * along + n.x * out, y: e.y + u.y * along + n.y * out) }
                path.move(to: at(a, 0, gap)); path.line(to: at(b, 0, gap))
                for e in [a, b] {
                    path.move(to: at(e, 0, gap - 5)); path.line(to: at(e, 0, gap + 5))
                    path.move(to: at(e, -3, gap - 3)); path.line(to: at(e, 3, gap + 3))
                }
                path.lineWidth = 0.75
                (color ?? accent).withAlphaComponent(0.6).setStroke()
                path.stroke()
            }
            label(t.0, at: CGPoint(x: mid.x + n.x * gap, y: mid.y + n.y * gap), beside: middle == nil && n.x > 0.7, typing: t.1, color: color,
                  angle: middle == nil ? 0 : atan2(u.y, u.x))
        }
        let past = s.thickness / 2 * zoom + 20
        switch s.kind {
        case .text: break
        case .wall, .line: side(s.a, s.b, text(.length, s.length), gap: past)
        case .door, .window: side(s.a, s.b, text(.width, s.span), gap: middle == nil ? past : -past)
        case .rectangle, .ellipse:
            let c = s.corners
            side(c[0], c[1], text(.width, s.width), gap: 18, inside: s.center)
            side(c[1], c[2], text(.depth, s.depth), gap: middle == nil ? 14 : 18, inside: s.center)
        case .polygon:
            for (p, q) in s.edges where (q - p).length * zoom > 30 {
                side(p, q, (units.format((q - p).length), false), gap: 18, inside: s.center)
            }
        }
    }

    func label(_ text: String, at p: CGPoint, beside: Bool, typing: Bool, color: NSColor? = nil, angle: Double = 0) {
        let s = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: color == nil ? 13 : 11, weight: color == nil ? .semibold : .regular),
            .foregroundColor: typing ? NSColor.white : color ?? accent,
        ])
        let size = s.size()
        if angle != 0, let g = NSGraphicsContext.current?.cgContext {
            // Along the line, and never upside down: upright text reads from the bottom up.
            var turn = remainder(angle, .pi)
            if turn > .pi / 2 - 0.01 { turn -= .pi }
            g.saveGState()
            g.translateBy(x: p.x, y: p.y)
            g.rotate(by: turn)
            label(text, at: .zero, beside: false, typing: typing, color: color)
            return g.restoreGState()
        }
        let box = CGRect(x: beside ? p.x : p.x - size.width / 2 - 6, y: p.y - size.height / 2 - 2, width: size.width + 12, height: size.height + 4)
        (typing ? accent : paperColor.withAlphaComponent(0.9)).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        s.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2))
    }

    /// The tape measure: straight distance, plus across and down when it runs at an angle.
    func drawTape(_ a: Point, _ b: Point) {
        let p = toScreen(a), q = toScreen(b), d = b - a
        accent.setStroke()
        let path = polygon([p, q], closed: false)
        path.lineWidth = 2
        path.setLineDash([7, 4], count: 2, phase: 0)
        path.stroke()
        dot(p); dot(q)
        guard d.length > 0 else { return }
        var words = units.format(d.length)
        if abs(d.x) > 0.01 * d.length && abs(d.y) > 0.01 * d.length && setup.paper != .isometric {
            words += "  (\(units.format(abs(d.x))) across, \(units.format(abs(d.y))) down)"
        }
        label(words, at: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2 - 20), beside: false, typing: false)
    }

    // MARK: 3/4 view

    /// Paints faces already sorted back to front. `origin` is in projected units.
    func draw(_ faces: [Face]) {
        ink.withAlphaComponent(0.13).setFill()
        polygon(Solids.ground(under: faces).map(toScreen)).fill()
        var i = 0
        while i < faces.count {
            // Fill everything in one plane before outlining any of it, so joined walls don't nick each other's lines.
            var end = i + 1
            while end < faces.count, faces[end].isLevel(with: faces[i]) { end += 1 }
            for f in faces[i..<end] {
                let path = polygon(f.outline.map(toScreen))
                let color = f.isGlass ? NSColor.systemTeal.withAlphaComponent(0.3) : NSColor(white: 0.45 + 0.5 * f.shade, alpha: 1)
                color.setFill()
                path.fill()
                guard !f.isGlass else { continue }
                // A hairline of the same color closes the seams between pieces.
                color.setStroke()
                path.lineWidth = 0.6
                path.stroke()
            }
            let edges = NSBezierPath()
            for f in faces[i..<end] {
                let p = f.outline.map(toScreen)
                for k in p.indices where f.edges[k] {
                    edges.move(to: p[k])
                    edges.line(to: p[(k + 1) % p.count])
                }
            }
            edges.lineWidth = 1
            edges.lineCapStyle = .round
            NSColor(white: 0.12, alpha: 1).setStroke()
            edges.stroke()
            i = end
        }
    }

    /// A renderer framing `faces` in `size`, or in whatever size they need at `zoom`.
    static func framing(_ faces: [Face], size: CGSize, margin: Double, setup: Setup) -> Renderer? {
        let p = faces.flatMap(\.outline) + Solids.ground(under: faces)
        guard let x0 = p.map(\.x).min(), let x1 = p.map(\.x).max(), let y0 = p.map(\.y).min(), let y1 = p.map(\.y).max() else { return nil }
        let zoom = min(max(size.width - 2 * margin, 50) / max(x1 - x0, 0.01), max(size.height - 2 * margin, 50) / max(y1 - y0, 0.01))
        return Renderer(zoom: zoom, origin: Point((x0 + x1) / 2 - size.width / 2 / zoom, (y0 + y1) / 2 - size.height / 2 / zoom), size: size, setup: setup)
    }
}
