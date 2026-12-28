import AppKit
import SketchCore

/// One wall seen straight on, where doors and windows slide up and down as well as along.
/// It is drawn on the same paper as the plan, with heights running up from the floor.
extension CanvasView {
    enum WallDrag {
        case draw(Point)
        case move(Point, UUID, Box, Drawing)
        case corner(Int, UUID, Box, Drawing)
        /// One corner of a window that isn't a rectangle.
        case point(Int, UUID, [Point], Drawing)
    }

    /// From the window to a spot on the wall.
    private func onWall(_ p: CGPoint) -> Point { let q = editor.toPaper(p); return Point(q.x, -q.y) }

    /// Where the next corner of an odd-shaped window would go, on the paper. Shift runs it level, upright or along the slope.
    func nextWallCorner(_ screen: CGPoint, _ e: Elevation, straight: Bool) -> Point {
        if let first = editor.polygon.first {
            let f = editor.toScreen(first)
            if hypot(f.x - screen.x, f.y - screen.y) <= 10 { editor.caught = []; return first }
        }
        var p = caught(onWall(screen), e, except: nil)
        if straight, let last = editor.polygon.last.map({ Point($0.x, -$0.y) }), (p - last).length > 0 {
            let d = onWall(screen) - last, way = e.ways.max { abs($0.dot(d)) < abs($1.dot(d)) }!, g = editor.grid.snap
            p = last + way * ((d.dot(way) / g).rounded() * g)
            editor.caught = []
        }
        p = e.clamped(p)
        return Point(p.x, -p.y)
    }

    func wallDown(_ screen: CGPoint, _ e: Elevation, clicks: Int, straight: Bool) {
        let p = onWall(screen)
        editor.caught = []
        if editor.tool == .polygon {
            editor.selection = []
            let c = nextWallCorner(screen, e, straight: straight)
            editor.caught = []
            if editor.polygon.count > 2, clicks > 1 || c == editor.polygon[0] { return editor.finishPolygon() }
            if editor.polygon.last != c { editor.polygon.append(c) }
            editor.pointer = c
            return
        }
        guard editor.tool == .select else {
            editor.selection = []
            wallDrag = .draw(p)
            sketchOpening(from: p, to: p, e)
            return
        }
        if let s = editor.selected, !s.locked, let o = e.openings.first(where: { $0.id == s.id }),
           let i = e.outline(of: s, in: o.box).firstIndex(where: { let c = editor.toScreen(Point($0.x, -$0.y)); return hypot(c.x - screen.x, c.y - screen.y) <= 9 }) {
            wallDrag = s.isOdd ? .point(i, s.id, e.outline(of: s, in: o.box), editor.drawing) : .corner(i, s.id, o.box, editor.drawing)
            return
        }
        guard let hit = e.openings.last(where: { SketchCore.Shape(polygon: e.outline(of: editor.find($0.id), in: $0.box)).contains(p, slop: 4 / editor.zoom) }) else {
            editor.selection = []
            return
        }
        editor.reach(for: hit.id)
        editor.selection = [hit.id]
        if editor.selected?.locked == false { wallDrag = .move(p, hit.id, hit.box, editor.drawing) }
    }

    func wallDragged(_ screen: CGPoint, _ e: Elevation) {
        let p = onWall(screen), g = editor.grid.snap, reach = 10 / editor.zoom
        func grid(_ v: Double) -> Double { (v / g).rounded() * g }
        switch wallDrag {
        case .draw(let start): sketchOpening(from: start, to: p, e)
        case .move(let start, let id, let was, let before):
            let to = was.moved(p.x - start.x, p.y - start.y), isDoor = before[id]?.kind == .door, lines = e.guides(except: id)
            func near(_ v: Double, _ all: [Double]) -> (by: Double, at: Double)? {
                all.map { (by: $0 - v, at: $0) }.min { abs($0.by) < abs($1.by) }.flatMap { abs($0.by) <= reach ? $0 : nil }
            }
            let x = [near(to.middle, lines.middles), near(to.x0, lines.sides), near(to.x1, lines.sides)].compactMap { $0 }.min { abs($0.by) < abs($1.by) }
            let y = isDoor ? nil : [near(to.y0, lines.heights), near(to.y1, lines.heights)].compactMap { $0 }.min { abs($0.by) < abs($1.by) }
            let aim = to.moved(x?.by ?? grid(to.x0) - to.x0, isDoor ? was.y0 - to.y0 : y?.by ?? grid(to.y0) - to.y0), box = e.fit(aim, from: was, before[id])
            var next = before
            e.put(id, at: box, in: &next)
            editor.drawing = next
            editor.caught = [x.flatMap { box.x0 == aim.x0 ? Editor.Caught(isUpright: true, at: $0.at) : nil }, y.flatMap { box.y0 == aim.y0 ? Editor.Caught(isUpright: false, at: $0.at) : nil }].compactMap { $0 }
        case .corner(let i, let id, let was, let before):
            let fixed = was.corners[(i + 2) % 4], q = caught(p, e, except: id), isDoor = before[id]?.kind == .door
            let to = Box(fixed.x, isDoor ? was.y0 : fixed.y, q.x, isDoor && i < 2 ? was.y1 : q.y)
            // The whole change if it fits, or as much of it as goes one way.
            guard let box = [to, Box(to.x0, was.y0, to.x1, was.y1), Box(was.x0, to.y0, was.x1, to.y1)].first(where: { $0.width >= 6 && $0.height >= 6 && e.holds($0) }) else { return }
            var next = before
            e.put(id, at: box, in: &next)
            next.widened(id, from: was.width)
            editor.drawing = next
        case .point(let i, let id, let was, let before):
            var to = was, next = before
            to[i] = e.clamped(caught(p, e, except: id))
            if e.reshape(id, to: to, in: &next) { editor.drawing = next }
        case nil: break
        }
    }

    func wallUp() {
        switch wallDrag {
        case .draw:
            if let s = editor.draft {
                editor.edit { $0.add([s]); $0.widened(s.id, from: 0) }
                editor.selection = [s.id]
                editor.tool = .select
            } else { NSSound.beep() }
            editor.draft = nil
        case .move(_, _, _, let before), .corner(_, _, _, let before), .point(_, _, _, let before): editor.commit(from: before)
        case nil: break
        }
        wallDrag = nil
        editor.caught = []
    }

    /// Catches a corner on the lines of other things, or else on the grid.
    private func caught(_ p: Point, _ e: Elevation, except id: UUID?) -> Point {
        let lines = e.guides(except: id), g = editor.grid.snap
        editor.caught = []
        func one(_ v: Double, _ all: [Double], _ upright: Bool) -> Double {
            guard let l = all.min(by: { abs($0 - v) < abs($1 - v) }), abs(l - v) <= 8 / editor.zoom else { return (v / g).rounded() * g }
            editor.caught.append(.init(isUpright: upright, at: l))
            return l
        }
        return Point(one(p.x, lines.sides, true), one(p.y, lines.heights, false))
    }

    /// A drag draws a box; a click puts one of the usual size around the pointer.
    private func sketchOpening(from start: Point, to end: Point, _ e: Elevation) {
        guard let kind = editor.tool.shape, kind == .door || kind == .window else { return }
        let isDoor = kind == .door, usual = isDoor ? Point(32, 80) : e.isSlope ? Shape.usualSkylight : Point(36, 48), box: Box
        if abs(end.x - start.x) * editor.zoom < 8 {
            let g = editor.grid.snap, x = ((start.x - usual.x / 2) / g).rounded() * g, y = isDoor ? 0 : max(0, ((start.y - usual.y / 2) / g).rounded() * g)
            box = Box(x, y, x + usual.x, y + usual.y)
            editor.caught = []
        } else {
            let a = caught(start, e, except: nil), b = caught(end, e, except: nil), tall = abs(b.y - a.y)
            // A door stands on the floor, and is as tall as the pointer goes, if it goes high enough for one.
            box = isDoor ? Box(a.x, 0, b.x, max(a.y, b.y) >= 60 ? max(a.y, b.y) : usual.y) : Box(a.x, tall < 6 ? max(0, a.y - usual.y) : a.y, b.x, tall < 6 ? max(usual.y, a.y) : b.y)
        }
        // The usual size moves over to where there is room for it.
        let room = [0, 6, -6, 12, -12, 24, -24, 36, -36].lazy.flatMap { dx in [0.0, -12, -24, -36].lazy.map { box.moved(Double(dx), isDoor ? 0 : max($0, -box.y0)) } }
        let fits = abs(end.x - start.x) * editor.zoom < 8 ? room.first { e.holds($0) } : e.holds(box) && box.width >= 6 && box.height >= 6 ? box : nil
        // Where it doesn't fit, it stays as it was.
        guard let fits else { return }
        var s = e.opening(kind, fits, settled: e.isSettled)
        s?.id = draftID
        editor.draft = s
    }

    func drawWall(_ e: Elevation) {
        let r = editor.renderer
        r.drawPaper()
        var shown = e.openings
        if let s = editor.draft, let b = e.box(of: s) { shown.append((s.id, b)) }
        r.drawElevation(e, openings: shown.compactMap { o in (editor.draft?.id == o.id ? editor.draft : editor.find(o.id)).map { ($0, o.box) } }, active: editor.selection.union([editor.draft?.id].compactMap { $0 }))
        let accent = NSColor.controlAccentColor
        accent.withAlphaComponent(0.7).setStroke()
        for c in editor.caught {
            let p = editor.toScreen(Point(c.at, -c.at))
            let line = c.isUpright ? r.polygon([CGPoint(x: p.x, y: 0), CGPoint(x: p.x, y: bounds.height)], closed: false) : r.polygon([CGPoint(x: 0, y: p.y), CGPoint(x: bounds.width, y: p.y)], closed: false)
            line.lineWidth = 0.75
            line.stroke()
        }
        drawPolygonInProgress()
        guard let one = editor.draft ?? editor.selected, let b = shown.first(where: { $0.id == one.id })?.box else { return }
        r.drawElevationSizes(one, b, typing: editor.typing)
        if editor.draft == nil, !one.locked { e.outline(of: one, in: b).forEach { r.dot(editor.toScreen(Point($0.x, -$0.y))) } }
    }
}

extension Renderer {
    private func up(_ p: Point) -> CGPoint { toScreen(Point(p.x, -p.y)) }

    /// `openings` are the doors and windows of this wall. Everything else is only there to line up with.
    func drawElevation(_ e: Elevation, openings: [(shape: SketchCore.Shape, box: Box)], active: Set<UUID>) {
        let faint = ink.withAlphaComponent(0.3)
        func line(_ p: [Point], closed: Bool = false, _ width: Double = 1, dashed: Bool = false) {
            let path = polygon(p.map(up), closed: closed)
            path.lineWidth = width
            if dashed { path.setLineDash([6, 5], count: 2, phase: 0) }
            path.stroke()
        }
        /// The ground from one end to the other, stepping to each level place on the way.
        func surface(_ l: Point, _ r: Point, _ steps: [(x0: Double, x1: Double, y: Double)]) -> [Point] {
            func on(_ x: Double) -> Point { Point(x, l.y + (r.y - l.y) * (x - l.x) / (r.x - l.x)) }
            var all = [l]
            for (i, s) in steps.enumerated() {
                if i == 0 || s.x0 - steps[i - 1].x1 > 0.1 { all.append(on(s.x0)) }
                all += [Point(s.x0, s.y), Point(s.x1, s.y)]
                if i == steps.count - 1 || steps[i + 1].x0 - s.x1 > 0.1 { all.append(on(s.x1)) }
            }
            return all + [r]
        }
        func words(_ s: String, _ p: Point) { label(s, at: CGPoint(x: up(p).x + 4, y: up(p).y), beside: true, typing: false, color: ink.withAlphaComponent(0.55)) }

        if let (a, b) = e.ground {
            // It carries on past both ends of the wall.
            let slope = (b.y - a.y) / max(b.x - a.x, 1), far = size.width / zoom + e.width
            let (l, r) = (Point(a.x - far, a.y - slope * far), Point(b.x + far, b.y + slope * far)), deep = min(l.y, r.y) - size.height / zoom - 1000
            ink.withAlphaComponent(e.isOutside ? 0.08 : 0.04).setFill()
            let top = surface(l, r, e.groundSteps)
            polygon((top + [Point(r.x, deep), Point(l.x, deep)]).map(up)).fill()
            ink.withAlphaComponent(0.5).setStroke()
            line(top, 1.25)
            words("ground", Point(b.x + 12 / zoom, b.y + slope * 12 / zoom + 12 / zoom))
        }
        faint.setStroke()
        for p in e.otherWalls.map(\.corners) + e.otherPanes { line(p, closed: true) }
        if e.roof.count > 1 { line(e.roof) }
        for c in e.crossings { line(c.corners, closed: true, dashed: true) }
        for s in e.stairs { line(s, closed: true, dashed: true) }
        for l in e.levels {
            ink.withAlphaComponent(0.06).setFill()
            polygon(Box(l.x0, l.low, l.x1, l.top).corners.map(up)).fill()
            for y in [l.low, l.top] { line([Point(l.x0, y), Point(l.x1, y)]) }
        }

        for p in e.outlines {
            var s = SketchCore.Shape(polygon: p.map { Point($0.x, -$0.y) })
            (s.id, s.settled) = (e.face.wall, e.isSettled)
            stroke(s, ink, 2)
        }
        for (s, b) in openings {
            let color = active.contains(s.id) ? accent : ink, c = e.outline(of: s, in: b).map { Point($0.x, -$0.y) }
            var frame = SketchCore.Shape(polygon: c)
            (frame.id, frame.settled) = (s.id, s.settled)
            paperColor.setFill()
            polygon(c.map(toScreen)).fill()
            if s.kind != .door {
                NSColor.systemTeal.withAlphaComponent(0.22).setFill()
                polygon(c.map(toScreen)).fill()
            } else if s.isGarage {
                color.setStroke()
                let n = s.panels, w = b.width / Double(n.across), h = b.height / Double(n.up)
                var pass: UInt64 = 100
                func thin(_ p: Point, _ q: Point) {
                    var r = Rough(s.id, pass: pass)
                    pass += 1
                    let path = isRough(s) ? r.pencil(from: up(p), to: up(q), loose: 0.4 * looseness(s)) : polygon([up(p), up(q)], closed: false)
                    path.lineWidth = 0.75
                    path.stroke()
                }
                for k in 0..<n.up {
                    let y = b.y0 + h * Double(k)
                    if k > 0 { thin(Point(b.x0, y), Point(b.x1, y)) }
                    for i in 0..<n.across {
                        let c = Box(b.x0 + w * Double(i) + 4, y + 4, b.x0 + w * Double(i + 1) - 4, y + h - 4).corners
                        for j in 0..<4 { thin(c[j], c[(j + 1) % 4]) }
                    }
                }
            } else {
                // The knob is across from the hinge.
                let hinge = s.swing & 1 == 0 ? s.a : s.b, left = e.x(hinge) < b.middle, k = up(Point(left ? b.x1 - 4 : b.x0 + 4, b.y0 + min(36, b.height / 2)))
                color.setStroke()
                let d = max(3, 2.5 * zoom)
                NSBezierPath(ovalIn: CGRect(x: k.x - d / 2, y: k.y - d / 2, width: d, height: d)).stroke()
            }
            stroke(frame, color, 1.75)
            if (s.labeled || setup.showSizes) && !active.contains(s.id) { drawElevationSizes(s, b, typing: nil, color: ink) }
        }
    }

    /// Width above, height beside, and a window's sill up from the floor.
    func drawElevationSizes(_ s: SketchCore.Shape, _ b: Box, typing: Typing?, color: NSColor? = nil) {
        func text(_ m: Measure, _ v: Double) -> (String, Bool) {
            guard let t = typing, t.dimension == m else { return (units.format(v), false) }
            return (t.text + "|" + (units.parse(t.text).map { "  = " + units.format($0) } ?? ""), true)
        }
        let w = text(.width, b.width), h = text(.height, b.height), top = up(Point(b.middle, b.y1)), side = up(Point(b.x1, (b.y0 + b.y1) / 2))
        label(w.0, at: CGPoint(x: top.x, y: top.y - 20), beside: false, typing: w.1, color: color)
        label(h.0, at: CGPoint(x: side.x + 8, y: side.y), beside: true, typing: h.1, color: color)
        guard s.kind != .door, b.y0 > 0.01 || typing?.dimension == .sill else { return }
        let (a, z) = (up(Point(b.middle, b.y0)), up(Point(b.middle, 0))), path = polygon([a, z], closed: false)
        for p in [a, z] { path.move(to: CGPoint(x: p.x - 4, y: p.y)); path.line(to: CGPoint(x: p.x + 4, y: p.y)) }
        path.lineWidth = 0.75
        (color ?? accent).withAlphaComponent(0.6).setStroke()
        path.stroke()
        let l = text(.sill, b.y0)
        label(l.0, at: CGPoint(x: a.x + 4, y: (a.y + z.y) / 2), beside: true, typing: l.1, color: color)
    }
}
