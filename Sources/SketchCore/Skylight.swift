import Foundation

// A window in a roof. It belongs to one slope the way a window belongs to its wall: `along` is how far its middle is from the middle
// of the slope, to the right when looking up it, `lift` how far its lower edge is up the slope, and `span` and `height` its real size there.
// `up` is the way its slope climbs, before the roof's own rotation. The box on the plan, `a` to `b`, follows from those.

extension Shape {
    public static let usualSkylight = Point(24, 48)
}

extension RoofFrame {
    /// One slope, measured on its underside: x to the right when looking up it, and y up the slope from its foot. It stops at the walls, short of the eaves.
    struct Slope {
        let index: Int, up: Side, right: Point, climb: Point, foot: Point, width: Double
        /// How much longer it is than on the plan.
        let stretch: Double
        let outline: [Point]

        func at(_ q: Point) -> Point { foot + right * q.x + climb * (q.y / stretch) }
        func local(_ p: Point) -> Point { Point((p - foot).dot(right), (p - foot).dot(climb) * stretch) }

        func holds(_ b: Box) -> Bool {
            b.width > 0 && b.height > 0 && b.corners.allSatisfy { c in
                zip(outline, outline.dropFirst() + outline.prefix(1)).allSatisfy { p, q in (q - p).cross(c - p) > -0.02 * max(1, (q - p).length) }
            }
        }

        /// The nearest place it fits, smaller if it has to be. Nil if this is no slope for a skylight.
        func fit(_ b: Box) -> Box? {
            let (xs, ys) = (outline.map(\.x), outline.map(\.y))
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), min(x1 - x0, y1 - y0) >= 12 else { return nil }
            var (w, h) = (min(b.width, x1 - x0), min(b.height, y1 - y0))
            let heart = outline.reduce(Point(0, 0), +) * (1 / Double(outline.count))
            for _ in 0..<40 {
                let x = min(max(b.x0, x0), x1 - w), y = min(max(b.y0, y0), y1 - h)
                func toward(_ k: Double) -> Box { Box(x, y, x + w, y + h).moved((heart.x - w / 2 - x) * k, (heart.y - h / 2 - y) * k) }
                if holds(toward(0)) { return toward(0) }
                if holds(toward(1)) {
                    var (no, yes) = (0.0, 1.0)
                    for _ in 0..<24 { let k = (no + yes) / 2; if holds(toward(k)) { yes = k } else { no = k } }
                    return toward(yes)
                }
                (w, h) = (w * 0.9, h * 0.9)
            }
            return nil
        }

        func box(of s: Shape) -> Box { let x = s.along + width / 2; return Box(x - s.span / 2, s.lift, x + s.span / 2, s.lift + s.height) }

        /// Puts a skylight where a box on this slope is.
        func put(_ s: inout Shape, _ b: Box, on roof: Shape) {
            (s.span, s.height, s.along, s.lift, s.up, s.host, s.rotation) = (b.width, b.height, b.middle - width / 2, b.y0, up, roof.id, roof.rotation)
            let c = at(Point(b.middle, (b.y0 + b.y1) / 2)), run = b.height / stretch
            let half = up == .north || up == .south ? Point(b.width / 2, run / 2) : Point(run / 2, b.width / 2)
            (s.a, s.b) = (c - half, c + half)
        }
    }

    var sides: [Slope] {
        slopes.indices.map { i in
            let g = s * slopes[i].s + t * slopes[i].t, climb = g.length > 1e-9 ? g * (1 / g.length) : t, right = Point(-climb.y, climb.x)
            let isLong = abs(climb.dot(t)) > 0.5, (reach, across) = isLong ? (half.t, half.s) : (half.s, half.t)
            let level = climb.rotated(by: -shape.rotation), foot = center - climb * reach - right * across, stretch = (1 + g.dot(g)).squareRoot()
            let loop = plan(i, half.s, half.t).map { Point(($0 - foot).dot(right), ($0 - foot).dot(climb) * stretch) }
            return Slope(index: i, up: Side.allCases.max { $0.out.dot(level) < $1.out.dot(level) }!, right: right, climb: climb, foot: foot, width: 2 * across,
                         stretch: stretch, outline: Room.area(loop) > 0 ? loop : loop.reversed())
        }
    }

    /// The slope overhead at a spot on the plan.
    func side(over p: Point) -> Slope? {
        guard covers(p) else { return nil }
        return sides.min { height($0.index, p, 0) < height($1.index, p, 0) }
    }

    /// Where a skylight is in space, square to its slope: its corners on the underside, the way out, and the planes around its opening.
    func opening(_ s: Shape) -> (corners: [Point3], out: Point3, planes: [Half])? {
        guard let side = sides.first(where: { $0.up == s.up }) else { return nil }
        let c = side.box(of: s).corners.map { q -> Point3 in let p = side.at(q); return Point3(p, height(side.index, p, 0)) }
        func unit(_ v: Point3) -> Point3 { v * (1 / v.dot(v).squareRoot()) }
        let n = unit(top[side.index].n), x = unit(c[1] - c[0]), y = unit(c[3] - c[0])
        return (c, n, [Half(y, through: c[2]), Half(y * -1, through: c[0]), Half(x, through: c[2]), Half(x * -1, through: c[0])])
    }
}

extension Solids {
    /// The roofs whose slopes can be reached from a floor: its own, and any A-frame around it.
    static func roofs(_ house: [Drawing], over i: Int) -> [(floor: Int, frame: RoofFrame)] {
        let z = levels(house).levels
        return (0...i).flatMap { j in
            house[j].shapes.filter { $0.kind == .roof && $0.isDrawable && (j == i || $0.roof == .aFrame) }
                .map { (j, RoofFrame($0, plate: z[j] + ($0.roof == .aFrame ? 0 : house[j].storey))) }
        }
    }

    private static func overhead(_ house: [Drawing], floor i: Int, at p: Point) -> (RoofFrame, RoofFrame.Slope)? {
        guard house.indices.contains(i) else { return nil }
        // Where roofs cross, the higher one is the outside.
        return roofs(house, over: i).compactMap { r in r.frame.side(over: p).map { (r.frame, $0) } }
            .max { $0.0.height($0.1.index, p, 0) < $1.0.height($1.1.index, p, 0) }
    }

    /// The slope over a spot on a floor, to look at straight on.
    public static func slope(_ house: [Drawing], floor i: Int, at p: Point) -> WallFace? {
        overhead(house, floor: i, at: p).map { f, s in WallFace(f.shape.id, side: 1, near: min(max(s.local(p).x / s.width, 0.01), 0.99), slope: s.up) }
    }

    /// A skylight in the slope over a spot, on even steps from the slope's foot and end. With `old`, that one moved there.
    public static func skylight(_ house: [Drawing], floor i: Int, at p: Point, like old: Shape? = nil, size: Point = Shape.usualSkylight, grid g: Double) -> Shape? {
        guard let (f, side) = overhead(house, floor: i, at: p) else { return nil }
        let q = side.local(p), size = old.map { Point($0.span, $0.height) } ?? size
        func even(_ v: Double) -> Double { g > 0 ? (v / g).rounded() * g : v }
        let x = even(q.x - size.x / 2), y = even(q.y - size.y / 2)
        guard let b = side.fit(Box(x, y, x + size.x, y + size.y)) else { return nil }
        var s = old ?? Shape(.skylight, p, p)
        if old == nil { s.settled = f.shape.settled }
        side.put(&s, b, on: f.shape)
        // Not where a crossing roof covers it.
        return s.corners.allSatisfy { c in overhead(house, floor: i, at: c).map { $0.0.shape.id == f.shape.id || $0.0.height($0.1.index, c, 0) < f.height(side.index, c, 0) + 0.5 } ?? true } ? s : nil
    }

    /// Keeps every skylight in its slope. One that was moved or resized on the plan stays where it was put, and otherwise it goes where its roof goes.
    /// `grid` evens out the sides that were just dragged.
    public static func fitSkylights(_ house: [Drawing], from old: [Drawing], rescaled: Bool = false, grid: Double = 0) -> [Drawing] {
        guard house.contains(where: { $0.shapes.contains { $0.kind == .skylight } }) else { return house }
        var out = house
        // One whose roof no longer reaches its floor goes down to the roof's own, and without a roof there is none.
        for i in house.indices {
            for s in house[i].shapes where s.kind == .skylight && !roofs(house, over: i).contains(where: { $0.frame.shape.id == s.host }) {
                out[i].shapes.removeAll { $0.id == s.id }
                if let j = house.indices.first(where: { j in house[j].shapes.contains { $0.id == s.host && $0.isDrawable } }) { out[j].shapes.append(s) }
            }
        }
        func was(_ id: UUID?) -> Shape? { id.flatMap { id in old.lazy.compactMap { $0[id] }.first } }
        for i in out.indices {
            let frames = roofs(out, over: i)
            for k in out[i].shapes.indices.reversed() where out[i].shapes[k].kind == .skylight {
                var now = out[i].shapes[k]
                guard let f = frames.first(where: { $0.frame.shape.id == now.host })?.frame else { continue }
                let sides = f.sides, then = was(now.id), roof = f.shape
                func over(_ p: Point) -> RoofFrame.Slope { f.side(over: p) ?? sides.first { $0.up == now.up } ?? sides[0] }
                var side = sides.first { $0.up == now.up } ?? over(now.center), b = side.box(of: now)
                func center(at p: Point, _ w: Double, _ h: Double) { let q = side.local(p); b = Box(q.x - w / 2, q.y - h / 2, q.x + w / 2, q.y + h / 2) }

                if rescaled {
                    center(at: now.center, now.span, now.height)
                } else if let then, (then.span, then.height, then.along, then.lift) == (now.span, now.height, now.along, now.lift), then.up == now.up, then.host == now.host {
                    let size = now.b - now.a, isSame = size.isNear(then.b - then.a, 1e-6), before = was(now.host)
                    if !isSame || !now.a.isNear(then.a, 1e-6) {
                        // Changed on the plan.
                        if isSame { side = over(now.center); center(at: now.center, now.span, now.height) } else {
                            let level = now.up == .north || now.up == .south, wide = level ? size.x : size.y, long = (level ? size.y : size.x) * side.stretch, old = b
                            center(at: now.center, wide, long)
                            func even(_ v: Double, _ was: Double) -> Double { grid > 0 && abs(v - was) > 1e-6 ? (v / grid).rounded() * grid : v }
                            b = Box(even(b.x0, old.x0), even(b.y0, old.y0), even(b.x1, old.x1), even(b.y1, old.y1))
                        }
                    } else if let before, before != roof {
                        let isWhole = (before.b - before.a).isNear(roof.b - roof.a, 1e-6) && before.roof == roof.roof && before.pitch == roof.pitch && before.up == roof.up
                        if !sides.contains(where: { $0.up == now.up }) {
                            center(at: now.center, now.span, now.height)
                        } else if !isWhole {
                            // The house got longer, or the roof steeper: the same place along it, and as far up as before.
                            let x = side.local(now.center).x
                            b = Box(x - now.span / 2, now.lift, x + now.span / 2, now.lift + now.height)
                        }
                    }
                }
                guard let fits = side.fit(b), min(fits.width, fits.height) > 1 else { out[i].shapes.remove(at: k); continue }
                side.put(&now, fits, on: roof)
                if now != out[i].shapes[k] { out[i].shapes[k] = now }
            }
        }
        return out
    }
}

// MARK: A slope seen straight on

extension Elevation {
    /// A slope takes the place of a wall: x runs along its foot and y up the slope itself.
    init?(_ house: [Drawing], floor i: Int, slope face: WallFace) {
        guard house.indices.contains(i), let (j, f) = Solids.roofs(house, over: i).first(where: { $0.frame.shape.id == face.wall }),
              let s = f.sides.first(where: { $0.up == face.slope }), s.outline.count > 2 else { return nil }
        self.init(face: face)
        let out = face.side > 0
        (isSettled, isOutside, width) = (f.shape.settled, out, s.width)
        look(from: out ? s.foot : s.foot + s.right * s.width, right: out ? s.right : s.right * -1, on: (f, s))
        func seen(_ p: [Point]) -> [Point] { out ? p : p.map { Point(s.width - $0.x, $0.y) }.reversed() }
        outlines = [seen(s.outline)]
        openings = house.flatMap(\.shapes).compactMap { o in box(of: o).map { (o.id, $0) } }

        let z = Solids.levels(house), pitch = f.shape.pitch, met = house.indices.map { k in
            house[k].meeting(Solids.roofs(house, over: k).map(\.frame).filter(\.isAFrame), level: z.levels[k]).filled
        }
        /// How far up the slope a height in the house is.
        func up(_ h: Double) -> Double { (h - f.plate) * s.stretch / pitch }
        for k in house.indices where k >= j && (k == j || f.isAFrame) {
            if k > j, f.isAFrame, up(z.levels[k]) < height {
                let lofts = house[k].shapes.filter { $0.kind == .loft && $0.host == f.shape.id }.map { $0.handles.map(x) }
                for e in lofts.isEmpty ? (house[k].rooms.isEmpty ? [] : [[0, width]]) : lofts {
                    levels.append(Level(name: "", x0: e.min()!, x1: e.max()!, top: up(z.levels[k]), low: up(z.levels[k] - z.slabs[k])))
                }
            }
            // Inside walls that run up under it.
            for w in met[k].shapes where w.kind == .wall && w.length > 0 && w.height > 48 && abs((w.b - w.a).dot(s.climb)) > 0.9 * w.length {
                let c = x(w.center), half = w.thickness / 2, y = [w.a, w.b].map { s.local($0).y }.sorted()
                guard c - half > 6, c + half < width - 6 else { continue }
                let (lo, hi) = f.isAFrame ? (up(z.levels[k]), up(z.levels[k] + w.height)) : (max(0, y[0]), y[1])
                guard y[0] < height, y[1] > 0, !f.isAFrame || y[0] < up(z.levels[k]) + 24, min(hi, top(at: c)) - lo > 1 else { continue }
                crossings.append(Box(c - half, lo, c + half, min(hi, top(at: c))))
            }
        }
        let way = Self.compass(s.climb * -1)
        let here = out || !f.isAFrame ? nil : Self.probe(f, s, house, floor: i, near: face.near).flatMap { p in Solids.rooms(house, floor: i).first { $0.contains(p) } }
        title = f.shape.roof == .flat ? "Flat roof" + (out ? "" : ", inside") : out ? "\(way.capitalized) slope" : here.map { "\($0.name.isEmpty ? "Room" : $0.name), \(way) slope" } ?? "\(way.capitalized) slope, inside"
    }

    /// A spot on a floor just in from where an A-frame's slope meets it.
    static func probe(_ f: RoofFrame, _ s: RoofFrame.Slope, _ house: [Drawing], floor i: Int, near: Double) -> Point? {
        guard f.isAFrame, f.shape.pitch > 0 else { return nil }
        return s.foot + s.right * (s.width * near) + s.climb * ((Solids.levels(house).levels[i] - f.plate) / f.shape.pitch + 6)
    }
}
