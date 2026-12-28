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
            if isRough(s) {
                hatch(edge(s), from: toScreen(s.corners[0]), id: s.id, gap: 13, loose: looseness(s), color(s).withAlphaComponent(0.3))
            } else {
                color(s).withAlphaComponent(0.07).setFill()
                outline(s).fill()
            }
            stroke(s, color(s), 1.5)
        }
        for s in d.shapes where s.kind == .loft {
            color(s).withAlphaComponent(active.contains(s.id) ? 0.1 : 0.05).setFill()
            outline(s).fill()
            stroke(s, color(s), 1.5)
        }
        for s in d.shapes where s.kind == .stairs { drawStairs(s, color(s)) }
        for s in d.shapes where s.kind == .line {
            stroke(s, color(s), 2)
            for (bit, tip, tail) in [(1, s.b, s.a), (2, s.a, s.b)] where s.heads & bit != 0 {
                arrowhead(s, at: toScreen(tip), from: toScreen(tail), pass: UInt64(60 + bit * 2), 2)
            }
        }

        // Rough walls clear the paper first, so a settled wall keeps the corners they share. Then all settled
        // edges before all their fills, so joined walls read as one piece. Pencil goes on top.
        let walls = d.shapes.filter { $0.kind == .wall }.map { ($0, polygon(d.outline(of: $0).map(toScreen))) }
        let settled = walls.filter { !isRough($0.0) }
        paperColor.setFill()
        for (s, path) in walls where isRough(s) { path.fill() }
        for (s, path) in settled {
            color(s).setStroke()
            path.lineWidth = 3
            path.lineJoinStyle = .miter
            path.stroke()
        }
        for (s, path) in settled {
            let base = active.contains(s.id) ? accent : NSColor.systemGray
            (base.blended(withFraction: active.contains(s.id) ? 0.45 : 0, of: paperColor) ?? base).setFill()
            path.fill()
        }
        for (i, wall) in walls.enumerated() where isRough(wall.0) {
            // A corner belongs to one wall, so it isn't shaded twice.
            let taken = walls.enumerated().filter { $0.offset < i || !isRough($0.element.0) }.map { $0.element.0 }
            shade(wall.0, in: d, except: taken, color(wall.0))
        }
        for (s, _) in walls where isRough(s) { sketch(s, in: d, color(s)) }
        for s in d.shapes where s.isOpening { drawOpening(s, color(s)) }
        for s in d.shapes where s.kind == .skylight && s.isDrawable {
            NSColor.systemTeal.withAlphaComponent(0.2).setFill()
            polygon(s.corners.map(toScreen)).fill()
            stroke(s, color(s), 1.5)
        }
        for s in d.shapes where s.kind == .roof && s.isDrawable { drawRoof(s, in: d, whole: active.contains(s.id), color(s)) }
        for s in d.shapes where s.kind == .text { drawText(s, color(s)) }
        drawGrades(d, active)
    }

    /// The floor below, showing through.
    func drawFaint(_ d: Drawing) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.saveGState()
        g.setAlpha(0.22)
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        var d = d
        d.shapes.removeAll { $0.kind == .text }  // its words would run into this floor's
        draw(d, active: [])
        g.endTransparencyLayer()
        g.restoreGState()
    }

    /// Keeps drawing out of an area, for the rest of this graphics state.
    private func keepOut(_ corners: [CGPoint], within all: CGRect) {
        let hole = polygon(corners)
        guard hole.bounds.intersects(all) else { return }
        let clip = NSBezierPath(rect: all.union(hole.bounds).insetBy(dx: -1, dy: -1))
        clip.append(hole)
        clip.windingRule = .evenOdd
        clip.addClip()
    }

    private func keepOutOfOpenings(in w: Shape, _ d: Drawing, within all: CGRect) {
        for o in d.shapes where o.host == w.id && o.length > 0 {
            let u = (o.b - o.a) * (1 / o.length), n = Point(-u.y, u.x) * (w.thickness / 2 + 8 / zoom)
            keepOut([o.a + n, o.b + n, o.b - n, o.a - n].map(toScreen), within: all)
        }
    }

    /// How much a rough shape's lines wander: less when it is small on screen, so it stays readable.
    func looseness(_ s: Shape) -> Double {
        let small = switch s.kind {
        case .wall, .door, .window: s.thickness * zoom / 9
        case .line, .text: s.length * zoom / 40
        case .grade: 1.0
        case .rectangle, .ellipse, .polygon, .stairs, .roof, .loft, .skylight: min(abs(s.width), abs(s.depth)) * zoom / 25
        }
        return min(1.5, max(0.5, small))
    }

    /// Pencil shading across a rough wall. The lines count from the wall's first end, so they hold still while it is drawn.
    func shade(_ w: Shape, in d: Drawing, except taken: [Shape], _ color: NSColor) {
        guard w.length > 0, let g = NSGraphicsContext.current?.cgContext else { return }
        let p = d.outline(of: w).map(toScreen), all = polygon(p).bounds.insetBy(dx: -20, dy: -20)
        g.saveGState()
        defer { g.restoreGState() }
        for o in taken { keepOut(d.outline(of: o).map(toScreen), within: all) }
        keepOutOfOpenings(in: w, d, within: all)

        // The other way for a wall that already runs up to the right.
        let run = w.b - w.a, flip = abs(remainder(atan2(run.y, run.x) + .pi / 4, .pi)) < 0.35
        hatch(p, from: toScreen(w.a), id: w.id, gap: 8, tilt: flip ? 0.82 : -0.82, loose: looseness(w), color.withAlphaComponent(0.55))
    }

    /// Pencil shading inside any outline. The lines count from `from`, so they travel with the shape.
    private func hatch(_ p: [CGPoint], from: CGPoint, id: UUID, gap: Double, tilt: Double = -0.82, loose: Double, _ color: NSColor) {
        let dir = CGPoint(x: cos(tilt), y: sin(tilt)), across = CGPoint(x: -dir.y, y: dir.x)
        // The spacing follows the zoom, and halves or doubles when it gets too wide or tight.
        let gap = gap * zoom / exp2(log2(zoom).rounded())
        let reach = p.map { (($0.x - from.x) * across.x + ($0.y - from.y) * across.y) / gap }
        // Skip lines that miss the window or page: zoomed far in, there could be thousands.
        let seen = [CGPoint(x: -20, y: -20), CGPoint(x: size.width + 20, y: -20), CGPoint(x: size.width + 20, y: size.height + 20), CGPoint(x: -20, y: size.height + 20)]
            .map { (($0.x - from.x) * across.x + ($0.y - from.y) * across.y) / gap }
        let low = max(reach.min() ?? 0, seen.min()!), high = min(reach.max() ?? 0, seen.max()!)
        guard low.rounded(.up) <= high.rounded(.down) else { return }
        color.setStroke()
        for k in Int(low.rounded(.up))...Int(high.rounded(.down)) {
            // Every stretch of this line that lies inside. Counting each corner once keeps ins and outs in pairs.
            let o = CGPoint(x: from.x + across.x * Double(k) * gap, y: from.y + across.y * Double(k) * gap)
            var hits: [Double] = []
            for i in p.indices {
                let a = p[i] - o, b = p[(i + 1) % p.count] - o
                let da = a.x * across.x + a.y * across.y, db = b.x * across.x + b.y * across.y
                guard (da < 0) != (db < 0) else { continue }
                let t = da / (da - db)
                hits.append((a.x + (b.x - a.x) * t) * dir.x + (a.y + (b.y - a.y) * t) * dir.y)
            }
            hits.sort()
            for i in stride(from: 0, to: hits.count - 1, by: 2) where hits[i + 1] - hits[i] > 1 {
                var r = Rough(id, pass: 1000 &+ UInt64(bitPattern: Int64(k * 16 + i)))
                let line = r.pencil(from: CGPoint(x: o.x + dir.x * hits[i], y: o.y + dir.y * hits[i]),
                                    to: CGPoint(x: o.x + dir.x * hits[i + 1], y: o.y + dir.y * hits[i + 1]), loose: loose, passes: 1)
                line.lineWidth = 1
                line.stroke()
            }
        }
    }

    /// The sides of a rough wall, each its own pencil line. They cross at outside corners,
    /// and stop where they would run through another wall, a door or a window.
    func sketch(_ w: Shape, in d: Drawing, _ color: NSColor) {
        guard w.length > 0, let g = NSGraphicsContext.current?.cgContext else { return }
        let p = d.outline(of: w).map(toScreen), joined = d.extensions(of: w), loose = looseness(w)
        let all = polygon(p).bounds.insetBy(dx: -20, dy: -20)
        g.saveGState()
        defer { g.restoreGState() }
        for o in d.shapes where o.kind == .wall && o.id != w.id && o.length > 0 {
            // Slightly smaller than the wall, so strokes along its face survive.
            let q = d.outline(of: o).map(toScreen), u = q[1] - q[0], v = q[3] - q[0]
            let lu = max(hypot(u.x, u.y), 0.001), lv = max(hypot(v.x, v.y), 0.001)
            let i = min(2.5 * loose, lv / 4, lu / 4) / lu, j = min(2.5 * loose, lv / 4, lu / 4) / lv
            keepOut([(i, j), (1 - i, j), (1 - i, 1 - j), (i, 1 - j)].map { CGPoint(x: q[0].x + u.x * $0.0 + v.x * $0.1, y: q[0].y + u.y * $0.0 + v.y * $0.1) }, within: all)
        }
        keepOutOfOpenings(in: w, d, within: all)
        // On the side a neighbor turns toward, a stroke ends inside that neighbor instead of coming out its far face.
        let along = (w.b - w.a) * (1 / w.length), across = Point(-along.y, along.x)
        func end(_ corner: CGPoint, _ joint: Point, back: Double, side: Double) -> CGPoint {
            let turnsHere = back != 0 && d.shapes.contains { o in
                o.kind == .wall && o.id != w.id && o.length > 0 && joint.distance(toSegment: o.a, o.b) < 0.001
                    && [o.a, o.b].contains { ($0 - joint).dot(across) * side > 0.01 * o.length }
            }
            return turnsHere ? CGPoint(x: corner.x + along.x * back * zoom, y: corner.y + along.y * back * zoom) : corner
        }
        let ends = [end(p[0], w.a, back: joined.a, side: 1), end(p[1], w.b, back: -joined.b, side: 1),
                    end(p[2], w.b, back: -joined.b, side: -1), end(p[3], w.a, back: joined.a, side: -1)]
        color.setStroke()
        for side in 0..<4 where !(side == 1 && joined.b > 0) && !(side == 3 && joined.a > 0) {
            var r = Rough(w.id, pass: UInt64(10 + side))
            let path = r.pencil(from: ends[side], to: ends[(side + 1) % 4], loose: loose)
            path.lineWidth = min(2, max(1, w.thickness * zoom / 7))
            path.stroke()
        }
    }

    func polygon(_ p: [CGPoint], closed: Bool = true) -> NSBezierPath {
        let path = NSBezierPath()
        for (i, q) in p.enumerated() { i == 0 ? path.move(to: q) : path.line(to: q) }
        if closed && !p.isEmpty { path.close() }
        return path
    }

    /// Corners on screen, with an ellipse as many short sides.
    private func edge(_ s: Shape) -> [CGPoint] {
        guard s.kind == .ellipse else { return s.corners.map(toScreen) }
        return (0..<72).map { i in
            let a = Double(i) * .pi / 36, p = Point(s.center.x + s.width / 2 * cos(a), s.center.y + s.depth / 2 * sin(a))
            return toScreen(p.rotated(by: s.rotation, around: s.center))
        }
    }

    private func outline(_ s: Shape) -> NSBezierPath {
        guard s.kind == .ellipse else { return polygon(s.corners.map(toScreen), closed: !s.isLinear) }
        let c = toScreen(s.center), rx = s.width / 2 * zoom, ry = s.depth / 2 * zoom
        let path = NSBezierPath(ovalIn: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry))
        var t = AffineTransform(translationByX: c.x, byY: c.y)
        t.rotate(byRadians: s.rotation)
        path.transform(using: t)
        return path
    }

    /// Lengths of mark and gap, before the round ends add to each mark.
    static func dash(_ style: LineStyle) -> [CGFloat]? {
        switch style {
        case .solid: nil
        case .dashed: [8, 8]
        case .dotted: [0.01, 7]
        }
    }

    /// Settled shapes get a clean outline; on rough ones every side is its own pencil line.
    func stroke(_ s: Shape, _ color: NSColor, _ width: Double) {
        color.setStroke()
        // Dashes are gone over once: two loose passes would fill in each other's gaps.
        let passes = s.style == .solid ? 2 : 1
        func draw(_ path: NSBezierPath) {
            path.lineWidth = s.style == .dotted ? width * 1.5 : width
            if let dash = Self.dash(s.style) { path.setLineDash(dash, count: 2, phase: 0) }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
        guard isRough(s) else { return draw(outline(s)) }
        let loose = looseness(s)
        if s.kind == .ellipse {
            var r = Rough(s.id)
            return draw(r.round(toScreen(s.center), s.width / 2 * zoom, s.depth / 2 * zoom, rotation: s.rotation, loose: loose, passes: passes))
        }
        let p = s.corners.map(toScreen)
        for i in 0..<(s.isLinear ? 1 : p.count) {
            var r = Rough(s.id, pass: UInt64(10 + i))
            draw(r.pencil(from: p[i], to: p[(i + 1) % p.count], loose: loose, passes: passes))
        }
    }

    /// Two short strokes that meet at the tip. They keep their size on screen, and shrink only on a very short line.
    private func arrowhead(_ s: Shape, at tip: CGPoint, from tail: CGPoint, pass: UInt64, _ width: Double) {
        let d = tail - tip, l = hypot(d.x, d.y)
        guard l > 0 else { return }
        let size = min(14, l * 0.45)
        for (i, turn) in [0.44, -0.44].enumerated() {
            let end = CGPoint(x: tip.x + (d.x * cos(turn) - d.y * sin(turn)) / l * size, y: tip.y + (d.x * sin(turn) + d.y * cos(turn)) / l * size)
            var r = Rough(s.id, pass: pass + UInt64(i))
            let path = isRough(s) ? r.pencil(from: tip, to: end, loose: looseness(s), passes: 1) : polygon([tip, end], closed: false)
            path.lineWidth = width
            path.lineCapStyle = .round
            path.stroke()
        }
    }

    /// The outline, a line for each step, and an arrow pointing up the stairs.
    private func drawStairs(_ s: Shape, _ color: NSColor) {
        guard s.isDrawable else { return }
        stroke(s, color, 1.5)
        func line(_ a: Point, _ b: Point, pass: Int, _ width: Double) {
            var r = Rough(s.id, pass: UInt64(100 + pass))
            let ends = [a, b].map(toScreen)
            let path = isRough(s) ? r.pencil(from: ends[0], to: ends[1], loose: looseness(s), passes: 1) : polygon(ends, closed: false)
            path.lineWidth = width
            path.stroke()
        }
        let treads = s.risers - 1
        color.withAlphaComponent(0.6).setStroke()
        // Zoomed far out the steps would merge into a block.
        if s.tread * zoom > 2.5 {
            for i in 1..<max(treads, 2) where i < treads {
                let (p, q) = s.across(Double(i) / Double(treads))
                line(p, q, pass: i, 1)
            }
        }
        color.setStroke()
        let (foot, top) = (s.path(0.5 / Double(treads)), s.path(1 - 0.5 / Double(treads)))
        line(foot, top, pass: 0, 1.5)
        arrowhead(s, at: toScreen(top), from: toScreen(foot), pass: 90, 1.5)
    }

    /// Dashed eaves, with solid lines for ridges and hips, so the rooms stay readable.
    private func drawRoof(_ s: Shape, in d: Drawing, whole: Bool, _ color: NSColor) {
        let lines = d.roofLines(s, whole: whole)
        color.setStroke()
        for (i, l) in (lines.eaves + lines.ridges).enumerated() {
            let ends = [toScreen(l.0), toScreen(l.1)], dashed = i < lines.eaves.count
            var r = Rough(s.id, pass: UInt64(10 + i))
            let path = isRough(s) ? r.pencil(from: ends[0], to: ends[1], loose: looseness(s), passes: 1) : polygon(ends, closed: false)
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            if dashed { path.setLineDash(Self.dash(.dashed)!, count: 2, phase: 0) }
            path.stroke()
        }
    }

    private func groundWords(_ s: Shape) -> String {
        abs(s.lift) < 0.01 ? "ground level with the floor" : "ground \(units.format(abs(s.lift))) \(s.lift > 0 ? "below" : "above")"
    }
    /// How far the words beside ground marks reach, on screen.
    func groundReach(_ d: Drawing) -> Double {
        d.shapes.filter { $0.kind == .grade }.map { beside($0).x + NSAttributedString(string: groundWords($0), attributes: [.font: Editor.font(15)]).size().width + 24 }.max() ?? 0
    }
    private func beside(_ s: Shape) -> CGPoint { let c = toScreen(s.a); return CGPoint(x: c.x + 12, y: c.y - 8) }

    /// The surveyor's sign for a level: a triangle standing on its point. An arrow runs downhill from one mark to the other.
    private func drawGrades(_ d: Drawing, _ active: Set<UUID>) {
        let marks = d.grades
        if marks.count > 1, abs(marks[0].lift - marks[1].lift) > 0.01, (marks[0].a - marks[1].a).length * zoom > 60 {
            let (top, foot) = marks[0].lift < marks[1].lift ? (marks[0], marks[1]) : (marks[1], marks[0])
            let (p, q) = (toScreen(top.a), toScreen(foot.a)), long = hypot(q.x - p.x, q.y - p.y), u = CGPoint(x: (q.x - p.x) / long, y: (q.y - p.y) / long)
            let (a, b) = (CGPoint(x: p.x + u.x * 16, y: p.y + u.y * 16), CGPoint(x: q.x - u.x * 20, y: q.y - u.y * 20))
            ink.withAlphaComponent(0.4).setStroke()
            var r = Rough(top.id)
            let path = isRough(top) ? r.pencil(from: a, to: b, loose: 1, passes: 1) : polygon([a, b], closed: false)
            path.lineWidth = 1.2
            path.stroke()
            arrowhead(top, at: b, from: a, pass: 40, 1.2)
        }
        let idle = d.idleMarks
        for s in d.shapes where s.kind == .grade {
            let ink = idle.contains(s.id) ? self.ink.withAlphaComponent(0.4) : self.ink
            let c = toScreen(s.a), corners = [c, CGPoint(x: c.x - 8, y: c.y - 13), CGPoint(x: c.x + 8, y: c.y - 13)], on = active.contains(s.id)
            paperColor.setFill()
            polygon(corners).fill()
            (on ? accent : ink).setStroke()
            for i in 0..<3 {
                var r = Rough(s.id, pass: UInt64(10 + i))
                let path = isRough(s) ? r.pencil(from: corners[i], to: corners[(i + 1) % 3], loose: 0.5) : polygon([corners[i], corners[(i + 1) % 3]], closed: false)
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                path.stroke()
            }
            // A selected mark's words come with its sizes, where they can be typed over.
            if !on { label(idle.contains(s.id) ? "not used" : groundWords(s), at: beside(s), beside: true, typing: false, color: ink) }
        }
    }

    /// Room to stand: 5 feet, or 1.5 m.
    static func standing(_ units: UnitSystem) -> Double { units == .metric ? 1500 / 25.4 : 60 }

    func drawHeadroom(_ lines: [Headroom]) {
        for l in lines {
            let (p, q) = (toScreen(l.a), toScreen(l.b)), path = polygon([p, q], closed: false), long = hypot(q.x - p.x, q.y - p.y)
            ink.withAlphaComponent(0.55).setStroke()
            path.lineWidth = 1
            if !l.isFoot { path.setLineDash([3, 4], count: 2, phase: 0) }
            path.stroke()
            guard !l.isFoot, long > 200 else { continue }
            // Toward one end, clear of the sizes in the middle.
            label("\(units.format(Self.standing(units))) headroom", at: CGPoint(x: p.x + (q.x - p.x) * 0.2, y: p.y + (q.y - p.y) * 0.2), beside: false, typing: false,
                  color: ink.withAlphaComponent(0.6), angle: atan2(q.y - p.y, q.x - p.x) + 1e-9)
        }
    }

    func drawOpening(_ s: Shape, _ color: NSColor) {
        guard s.length > 0 else { return }
        let u = (s.b - s.a) * (1 / s.length), n = Point(-u.y, u.x), half = s.thickness / 2, rough = isRough(s)
        let loose = 0.6 * looseness(s)
        var pass: UInt64 = 0
        func line(_ p: Point, _ q: Point, _ width: Double = 1.5) {
            var r = Rough(s.id, pass: pass)
            pass += 1
            let ends = [p, q].map(toScreen)
            let path = rough ? r.pencil(from: ends[0], to: ends[1], loose: loose) : polygon(ends, closed: false)
            path.lineWidth = rough ? width * 0.8 : width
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
        } else if s.isGarage {
            // Closed, along the inside of the wall, with a dashed outline where it hangs overhead when it is open.
            let side = s.swing & 2 == 0 ? 1.0 : -1.0, deep = n * (side * s.height)
            for k in [half, half - min(2, half)] { line(s.a + n * (side * k), s.b + n * (side * k)) }
            let up = polygon([s.a + n * (side * half), s.a + deep, s.b + deep, s.b + n * (side * half)].map(toScreen), closed: false)
            up.setLineDash([6, 5], count: 2, phase: 0)
            up.lineWidth = 1
            up.stroke()
        } else {
            let side = s.swing & 2 == 0 ? 1.0 : -1.0
            let (hinge, latch) = s.swing & 1 == 0 ? (s.a, s.b) : (s.b, s.a)
            let open = hinge + n * (side * s.span)
            line(hinge, open, 2.5)
            let c = toScreen(hinge), from = toScreen(latch) - c, to = toScreen(open) - c
            let start = atan2(from.y, from.x), turn = remainder(atan2(to.y, to.x) - start, 2 * .pi), r = s.span * zoom
            var hand = Rough(s.id, pass: 50)
            let arc = rough ? hand.round(c, r, r, from: start, turn: turn, loose: loose, passes: 1) : NSBezierPath()
            if !rough {
                for i in 0...24 {
                    let a = start + turn * Double(i) / 24, p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    i == 0 ? arc.move(to: p) : arc.line(to: p)
                }
            }
            arc.lineWidth = 1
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
        // The little lines that make up a circuit part aren't worth measuring, and a roof is as big as its house.
        func worth(_ s: Shape) -> Bool { setup.showSizes && s.kind != .roof && s.kind != .loft && s.kind != .grade && !(setup.project == .circuit && s.group != nil) }
        for s in d.shapes where (s.labeled || worth(s)) && s.id != except {
            drawSizes(s, in: d, color: ink, middle: (lo + hi) * 0.5)
        }
    }

    /// Labels a shape's sizes. With `middle`, adds dimension lines and keeps them on the side away from it.
    func drawSizes(_ s: Shape, in d: Drawing, typing: Typing? = nil, color: NSColor? = nil, middle: Point? = nil) {
        func text(_ m: Measure, _ v: Double) -> (String, Bool) {
            if let t = typing, t.dimension == m {
                let reading = (m == .drop ? units.parseSigned(t.text) : units.parse(t.text)).map { "  = " + (m == .drop ? units.formatSigned($0) : units.format($0)) } ?? ""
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
        case .grade: label(typing?.dimension == .drop ? "ground " + text(.drop, 0).0 : groundWords(s), at: beside(s), beside: true, typing: typing?.dimension == .drop, color: color)
        case .wall, .line: side(s.a, s.b, text(.length, s.length), gap: past)
        case .door, .window: side(s.a, s.b, text(.width, s.span), gap: middle == nil ? past : -past)
        case .rectangle, .ellipse, .stairs, .roof, .loft:
            let c = s.corners
            side(c[0], c[1], text(.width, s.width), gap: 18, inside: s.center)
            side(c[1], c[2], text(.depth, s.depth), gap: middle == nil ? 14 : 18, inside: s.center)
        case .skylight:
            // Its real size on the slope, which is longer than it looks from above.
            let c = s.corners, k = s.up == .north || s.up == .south ? 0 : 1
            side(c[k], c[k + 1], text(.width, s.span), gap: 18, inside: s.center)
            side(c[1 - k], c[2 - k], text(.height, s.height), gap: middle == nil ? 14 : 18, inside: s.center)
        case .polygon:
            for (p, q) in s.edges where (q - p).length * zoom > 30 {
                side(p, q, (units.format((q - p).length), false), gap: 18, inside: s.center)
            }
        }
    }

    func label(_ text: String, at p: CGPoint, beside: Bool, typing: Bool, color: NSColor? = nil, angle: Double = 0) {
        let s = NSAttributedString(string: text, attributes: [
            .font: Editor.font(color == nil ? 17 : 15),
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
}
