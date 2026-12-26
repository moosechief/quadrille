import Foundation

public struct Point3: Equatable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { (self.x, self.y, self.z) = (x, y, z) }
    init(_ p: Point, _ z: Double) { self.init(p.x, p.y, z) }
    static func - (l: Point3, r: Point3) -> Point3 { Point3(l.x - r.x, l.y - r.y, l.z - r.z) }
    static func + (l: Point3, r: Point3) -> Point3 { Point3(l.x + r.x, l.y + r.y, l.z + r.z) }
    static func * (l: Point3, k: Double) -> Point3 { Point3(l.x * k, l.y * k, l.z * k) }
    func dot(_ o: Point3) -> Double { x * o.x + y * o.y + z * o.z }
    func cross(_ o: Point3) -> Point3 { Point3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }
}

/// One flat, convex piece of the 3/4 view.
public struct Face {
    public var points: [Point3]
    /// Whether the side from point i to the next is a real edge to draw, not a seam.
    public var edges: [Bool]
    public var isGlass = false
    public var shape: UUID
    public var isGround = false
    /// Where other things keep the sun off it. See `Light.shadows`.
    public var shadows: [[Point3]] = []
    /// How squarely the sun strikes it, 0 to 1, leaving shadows out.
    public var sunlight = 0.0
    /// Lit by a real sun, which can leave both walls in view dark.
    public var isDaylit = false
    var normal = Point3(0, 0, 1)

    /// Whether two faces lie in the same plane, like the tops of joined walls.
    public func isLevel(with o: Face) -> Bool {
        normal.dot(o.normal) > 1 - 1e-9 && abs((o.points[0] - points[0]).dot(normal)) < 1e-4
    }

    /// Where a point lands on screen (y down), in the same units as the drawing.
    public static func project(_ p: Point3) -> Point { Point((p.x - p.y) * cos(.pi / 6), (p.x + p.y) / 2 - p.z) }
    public var outline: [Point] { points.map(Self.project) }
}

/// Raises flat floors into solids and sorts them so that drawing them in order hides what should be hidden.
public struct Solids {
    /// The projection above looks along this direction, back toward the viewer.
    static let viewer = Point3(1, 1, 1)
    private(set) var faces: [Face] = []
    private(set) var blocks: [Block] = []
    /// How high each floor is.
    private(set) var bases: [Double] = []
    /// Toward the sun, turned the same way as the faces.
    private(set) var sun = Light.sun
    private let turn: Int

    /// `corner` 0...3 picks which corner of the drawing is nearest. Floors stack, lowest first.
    /// `below` is the floor under the lowest one shown, for the opening its stairs come up through.
    /// Without `light`, the sun follows the viewer. With it, the sun is real, and gets indoors only through openings.
    public static func picture(of floors: [Drawing], over below: Drawing? = nil, corner: Int, light: Daylight? = nil) -> [Face] {
        sorted(standing(floors, over: below, corner: corner, light: light).faces)
    }

    /// The way a direction on the page points in the 3/4 view from a corner.
    public static func onScreen(_ way: Point, corner: Int) -> Point { Face.project(Solids(turn: ((corner % 4) + 4) % 4).spin(Point3(way, 0))) }

    static func standing(_ floors: [Drawing], over below: Drawing? = nil, corner: Int, light: Daylight? = nil) -> Solids {
        var s = Solids(turn: ((corner % 4) + 4) % 4), base = 0.0, under = below
        if let light { s.sun = s.spin(light.sun) }
        var upper: Set<UUID> = [], ceiling = 0.0
        for (i, d) in floors.enumerated() {
            let thickness = under.map(Self.thickness) ?? usualThickness
            if i > 0 { base += thickness }
            s.addFloor(of: d, thickness: thickness, openings: under?.shapes.filter { $0.kind == .stairs && $0.isDrawable } ?? [], at: base)
            s.bases.append(base)
            s.add(d, at: base)
            base += d.shapes.filter { $0.kind == .wall }.map(\.height).max() ?? 0
            if light != nil {
                // A ceiling nobody sees, too thin to shade the tops of the walls it rests on.
                let rooms = d.footprints
                for loop in rooms { for p in Self.convexPieces(loop) { s.block(p.map { loop[$0] }, base, base + 0.005) } }
                if i == floors.count - 1 {
                    ceiling = base
                    upper = Set(d.shapes.filter { t in t.kind == .stairs && rooms.contains { Shape(polygon: $0).contains(t.center, slop: 0) } }.map(\.id))
                }
            }
            under = d
        }
        s.addGround()
        for i in s.faces.indices where !s.faces[i].isGlass {
            let f = s.faces[i]
            s.faces[i].sunlight = max(0, f.normal.dot(s.sun))
            s.faces[i].isDaylit = light != nil
            s.faces[i].shadows = Light.shadows(on: f, from: s.blocks, sun: s.sun)
            // Stairs climb past the ceiling, into a floor that isn't shown. They are still indoors.
            if upper.contains(f.shape), f.points.contains(where: { $0.z > ceiling + 0.01 }) { s.faces[i].shadows.append(f.points) }
        }
        return s
    }

    static let usualThickness = 12.0
    /// Between a floor's walls and the floor above. Stairs say how thick that is: they climb right through it.
    private static func thickness(above d: Drawing) -> Double {
        let walls = d.shapes.filter { $0.kind == .wall }.map(\.height).max() ?? 0
        let climb = d.shapes.filter { $0.kind == .stairs }.map(\.height).max()
        return climb.map { max(4, $0 - walls) } ?? usualThickness
    }

    /// What everything stands on, wide enough to catch the shadows.
    private mutating func addGround() {
        let p = faces.flatMap(\.points)
        guard let x0 = p.map(\.x).min(), let x1 = p.map(\.x).max(), let y0 = p.map(\.y).min(), let y1 = p.map(\.y).max(),
              let z0 = p.map(\.z).min(), let z1 = p.map(\.z).max() else { return }
        let span = max(x1 - x0, y1 - y0), m = span * 0.06, long = (z1 - z0) / sun.z
        // Low winter sun casts shadows far longer than the house. Let those run off the edge.
        let reach = sun == Light.sun ? long : min(long, span * 0.45 / max(hypot(sun.x, sun.y), 1e-9))
        let loop = [Point(x0 - m - max(0, sun.x * reach), y0 - m - max(0, sun.y * reach)), Point(x1 + m - min(0, sun.x * reach), y0 - m - max(0, sun.y * reach)),
                    Point(x1 + m - min(0, sun.x * reach), y1 + m - min(0, sun.y * reach)), Point(x0 - m - max(0, sun.x * reach), y1 + m - min(0, sun.y * reach))]
        // A hair lower than the lowest things, which may be flat themselves.
        let z = z0 - max(x1 - x0, y1 - y0) * 1e-4
        faces.insert(Face(points: loop.map { Point3($0, z) }, edges: [false, false, false, false], shape: UUID(), isGround: true), at: 0)
    }

    private func spin(_ p: Point3) -> Point3 {
        switch turn {
        case 1: Point3(p.y, -p.x, p.z)
        case 2: Point3(-p.x, -p.y, p.z)
        case 3: Point3(-p.y, p.x, p.z)
        default: p
        }
    }

    private mutating func block(_ loop: [Point], _ from: Double, _ to: Double) {
        guard to - from > 1e-6 else { return }
        blocks.append(Block(loop: loop.map { let p = spin(Point3($0, 0)); return Point(p.x, p.y) }, from: from, to: to))
    }

    /// A slab under everything the walls close in, with openings where stairs come up from below.
    private mutating func addFloor(of d: Drawing, thickness: Double, openings: [Shape], at z: Double) {
        let id = UUID(), low = z - thickness
        for loop in d.footprints {
            var pieces = Self.convexPieces(loop).map { $0.map { loop[$0] } }
            let holes = openings.map { Light.hull($0.corners) }.filter { h in
                let c = h.reduce(Point(0, 0), +) * (1 / Double(h.count))
                return Shape(polygon: loop).contains(c, slop: 0)
            }
            for h in holes { pieces = pieces.flatMap { Self.cut(h, from: $0) } }
            for p in pieces {
                let rim = p.indices.map { i in
                    let q = p[(i + 1) % p.count]
                    return holes.contains { h in h.indices.contains { p[i].distance(toSegment: h[$0], h[($0 + 1) % h.count]) < 0.01 && q.distance(toSegment: h[$0], h[($0 + 1) % h.count]) < 0.01 } }
                }
                face(p.map { Point3($0, z) }, rim, id)
                block(p, low, z)
            }
            for (a, b) in zip(loop, loop.dropFirst() + loop.prefix(1)) { face([Point3(a, low), Point3(b, low), Point3(b, z), Point3(a, z)], [true, true, true, true], id) }
            for h in holes { for (a, b) in zip(h, h.dropFirst() + h.prefix(1)) { face([Point3(b, low), Point3(a, low), Point3(a, z), Point3(b, z)], [true, true, true, true], id) } }
        }
    }

    /// What is left of a convex piece around a convex hole.
    static func cut(_ hole: [Point], from piece: [Point]) -> [[Point]] {
        func keep(_ p: [Point], _ a: Point, _ d: Point) -> [Point] {
            var out: [Point] = []
            for i in p.indices {
                let q = p[(i + 1) % p.count], s = d.cross(p[i] - a), t = d.cross(q - a)
                if s >= 0 { out.append(p[i]) }
                if s * t < 0 { out.append(p[i] + (q - p[i]) * (s / (s - t))) }
            }
            return out
        }
        func real(_ p: [Point]) -> Bool { p.count > 2 && abs(Room.area(p)) > 1e-3 }
        var rest = piece, out: [[Point]] = []
        for i in hole.indices {
            let a = hole[i], d = hole[(i + 1) % hole.count] - a, off = keep(rest, a, d * -1)
            if real(off) { out.append(off) }
            rest = keep(rest, a, d)
            if !real(rest) { return [piece] }
        }
        return out
    }

    private init(turn: Int) { self.turn = turn }

    private mutating func face(_ points: [Point3], _ edges: [Bool], _ id: UUID, glass: Bool = false, twoSided: Bool = false) {
        var p = points.map(spin)
        var e = edges, n = Point3(0, 0, 0)
        for i in p.indices { n = n + (p[i] - p[0]).cross(p[(i + 1) % p.count] - p[0]) }
        let size = n.dot(n).squareRoot()
        guard size > 1e-9 else { return }
        n = n * (1 / size)
        if n.dot(Self.viewer) < 0, twoSided {
            (p, e, n) = (p.reversed(), Self.reversed(e), n * -1)
        }
        guard n.dot(Self.viewer) > 1e-6 else { return }
        faces.append(Face(points: p, edges: e, isGlass: glass, shape: id, normal: n))
    }

    /// Edge flags for the same loop walked the other way.
    private static func reversed(_ e: [Bool]) -> [Bool] { Array(e.dropLast().reversed()) + e.suffix(1) }

    private mutating func add(_ d: Drawing, at z: Double) {
        let hair = d.extent.map { max($0.max.x - $0.min.x, $0.max.y - $0.min.y) * 0.0015 } ?? 0
        for s in d.shapes {
            switch s.kind {
            case .wall: addWall(s, in: d, at: z)
            case .rectangle: prism(s.corners, from: z, to: z + s.height, s.id)
            case .stairs:
                addStairs(s, climb: s.height, at: z)
            case .polygon: prism(s.points, from: z, to: z + s.height, s.id)
            case .ellipse:
                let loop = (0..<40).map { i -> Point in
                    let t = Double(i) / 40 * 2 * .pi
                    return (s.center + Point(cos(t) * s.width / 2, sin(t) * s.depth / 2)).rotated(by: s.rotation, around: s.center)
                }
                prism(loop, from: z, to: z + s.height, s.id, round: true)
            case .line where s.length > 0:
                if s.height > 0 {
                    block([s.a, s.b], z, z + s.height)
                    face([Point3(s.a, z), Point3(s.b, z), Point3(s.b, z + s.height), Point3(s.a, z + s.height)], [true, true, true, true], s.id, twoSided: true)
                } else {
                    let n = Point(s.a.y - s.b.y, s.b.x - s.a.x) * (hair / s.length)
                    face([s.a - n, s.b - n, s.b + n, s.a + n].map { Point3($0, z) }, [true, false, true, false], s.id)
                }
            case .line, .text, .door, .window: break
            }
        }
    }

    private mutating func addStairs(_ s: Shape, climb: Double, at z: Double) {
        guard s.isDrawable, climb > 0 else { return }
        let n = s.risers, step = climb / Double(n)
        for i in 0..<(n - 1) {
            let (p, q) = s.across(Double(i) / Double(n - 1)), (t, r) = s.across(Double(i + 1) / Double(n - 1))
            let low = z + step * Double(i), top = low + step
            block([p, q, r, t], z, top)
            face([Point3(p, low), Point3(q, low), Point3(q, top), Point3(p, top)], [true, true, true, true], s.id)
            // Each side in two pieces, so the outline follows the steps.
            let last = i == n - 2
            if i > 0 {
                face([Point3(q, z), Point3(r, z), Point3(r, low), Point3(q, low)], [true, last, false, false], s.id)
                face([Point3(t, z), Point3(p, z), Point3(p, low), Point3(t, low)], [true, false, false, last], s.id)
            }
            face([Point3(q, low), Point3(r, low), Point3(r, top), Point3(q, top)], [i == 0, last, true, true], s.id)
            face([Point3(t, low), Point3(p, low), Point3(p, top), Point3(t, top)], [i == 0, true, true, last], s.id)
            face([p, q, r, t].map { Point3($0, top) }, [true, true, true, true], s.id)
            if last { face([Point3(r, z), Point3(t, z), Point3(t, top), Point3(r, top)], [true, true, true, true], s.id) }
        }
    }

    private mutating func prism(_ corners: [Point], from z0: Double, to z1: Double, _ id: UUID, round: Bool = false) {
        var loop = corners
        let area = loop.indices.reduce(0) { $0 + (loop[$1] - loop[0]).cross(loop[($1 + 1) % loop.count] - loop[0]) }
        guard abs(area) > 1e-9 else { return }
        if area < 0 { loop.reverse() }
        if z1 > z0 {
            for i in loop.indices {
                let p = loop[i], q = loop[(i + 1) % loop.count]
                face([Point3(p, z0), Point3(q, z0), Point3(q, z1), Point3(p, z1)], [true, !round, true, !round], id)
            }
        }
        let n = loop.count
        for t in Self.convexPieces(loop) {
            block(t.map { loop[$0] }, z0, z1)
            face(t.map { Point3(loop[$0], z1) }, t.indices.map { (t[($0 + 1) % t.count] - t[$0] + n) % n == 1 }, id)
        }
    }

    /// Indices of one piece if the loop is convex, else of triangles (ear clipping).
    static func convexPieces(_ p: [Point]) -> [[Int]] {
        func turn(_ a: Int, _ b: Int, _ c: Int) -> Double { (p[b] - p[a]).cross(p[c] - p[b]) }
        var left = Array(p.indices), out: [[Int]] = []
        if left.allSatisfy({ turn($0, ($0 + 1) % p.count, ($0 + 2) % p.count) >= -1e-9 }) { return [left] }
        while left.count > 3 {
            let n = left.count
            let ear = left.indices.first { i in
                let (a, b, c) = (left[(i + n - 1) % n], left[i], left[(i + 1) % n])
                return turn(a, b, c) > 1e-12 && !left.contains { q in
                    q != a && q != b && q != c && turn(a, b, q) >= 0 && turn(b, c, q) >= 0 && turn(c, a, q) >= 0
                }
            }
            // Corners in a straight line, or a loop that crosses itself: drop a corner and carry on.
            let i = ear ?? left.indices.min { abs(turn(left[($0 + n - 1) % n], left[$0], left[($0 + 1) % n])) < abs(turn(left[($1 + n - 1) % n], left[$1], left[($1 + 1) % n])) }!
            if ear != nil { out.append([left[(i + n - 1) % n], left[i], left[(i + 1) % n]]) }
            left.remove(at: i)
        }
        if turn(left[0], left[1], left[2]) > 1e-12 { out.append(left) }
        return out
    }

    // MARK: Walls, with holes for doors and windows

    private mutating func addWall(_ w: Shape, in d: Drawing, at z: Double) {
        guard w.length > 0, w.height > 0, w.thickness > 0 else { return }
        let u = (w.b - w.a) * (1 / w.length), n = Point(-u.y, u.x), half = w.thickness / 2, top = w.height
        let ext = d.extensions(of: w), start = -ext.a, end = w.length + ext.b
        func at(_ t: Double, _ s: Double, _ h: Double) -> Point3 { Point3(w.a + u * t + n * s, z + h) }

        struct Hole { var from, to, sill, head: Double }
        var holes: [Hole] = [], reached = 0.0
        for o in d.shapes.filter({ $0.host == w.id }).sorted(by: { $0.along < $1.along }) {
            let sill = min(max(o.lift, 0), top), head = min(sill + o.height, top)
            let h = Hole(from: max(o.along - o.span / 2, reached), to: o.along + o.span / 2, sill: sill, head: head)
            guard h.to > h.from, h.head > h.sill else { continue }
            holes.append(h)
            reached = h.to
        }

        func stand(_ t0: Double, _ t1: Double, _ from: Double, _ to: Double) {
            guard t1 - t0 > 1e-6 else { return }
            block([w.a + u * t0 - n * half, w.a + u * t1 - n * half, w.a + u * t1 + n * half, w.a + u * t0 + n * half], z + from, z + to)
        }
        var past = start
        for h in holes {
            stand(past, h.from, 0, top)
            stand(h.from, h.to, 0, h.sill)
            stand(h.from, h.to, h.head, top)
            past = h.to
        }
        stand(past, end, 0, top)

        // Stretches of this wall's faces that run inside a wall at least as tall have no edge to draw.
        let others = d.shapes.filter { $0.kind == .wall && $0.id != w.id && $0.height >= top && $0.length > 0 }.map(d.outline)
        func buried(_ s: Double) -> [(Double, Double)] {
            others.compactMap { loop in
                var (lo, hi) = (-Double.infinity, Double.infinity)
                let p = w.a + n * s
                for i in loop.indices {
                    // Outlines wind so that the inside is to the right of each side.
                    let side = loop[(i + 1) % loop.count] - loop[i], inward = Point(side.y, -side.x) * (1 / max(side.length, 1e-9))
                    let gap = (p - loop[i]).dot(inward) - 0.001, slope = u.dot(inward)
                    if abs(slope) < 1e-9 { if gap <= 0 { return nil } } else if slope > 0 { lo = max(lo, -gap / slope) } else { hi = min(hi, -gap / slope) }
                }
                return hi > lo ? (lo, hi) : nil
            }
        }
        /// Points from t0 toward t1 (t1 itself left out), each with whether the edge after it shows.
        func run(_ t0: Double, _ t1: Double, _ hidden: [(Double, Double)]) -> [(Double, Bool)] {
            let cuts = hidden.flatMap { [$0.0, $0.1] }.filter { $0 > min(t0, t1) + 1e-6 && $0 < max(t0, t1) - 1e-6 }
            let stops = [t0] + cuts.sorted { t0 < t1 ? $0 < $1 : $0 > $1 } + [t1]
            return zip(stops, stops.dropFirst()).map { a, b in (a, !hidden.contains { $0.0 < (a + b) / 2 && (a + b) / 2 < $0.1 }) }
        }

        /// Whether the face on side `s` really ends at `t`: not inside another wall, nor carried on by one.
        func ends(_ t: Double, _ s: Double) -> Bool {
            let out = t > w.length / 2 ? 0.05 : -0.05
            func filled(_ t: Double, _ s: Double) -> Bool { others.contains { Shape(polygon: $0).contains(w.a + u * t + n * s, slop: 0) } }
            return !filled(t - out, s * (1 + 0.05 / half)) && !filled(t + out, s * (1 - 0.05 / half))
        }
        for s in [-half, half] {
            let hidden = buried(s)
            func side(_ tz: [(Double, Double, Bool)]) {
                let p = tz.map { at($0.0, s, $0.1) }, e = tz.map(\.2)
                if s < 0 { face(p, e, w.id) } else { face(p.reversed(), Self.reversed(e), w.id) }
            }
            /// A full-height stretch between holes; its ends show an edge only alongside a hole.
            func pier(_ t0: Double, _ t1: Double, _ left: Hole?, _ right: Hole?) {
                guard t1 - t0 > 1e-6 else { return }
                func upright(_ t: Double, _ h: Hole?, _ free: Bool, up: Bool) -> [(Double, Double, Bool)] {
                    var pts: [(Double, Double, Bool)] = [(t, 0, h == nil ? free : false)]
                    if let h {
                        if h.sill > 1e-6 { pts.append((t, h.sill, true)) } else { pts[0].2 = true }
                        if h.head < top - 1e-6 { pts.append((t, h.head, false)) }
                    }
                    if up { return pts }
                    let zs = pts.map(\.1) + [top], show = pts.map(\.2)
                    return (0..<pts.count).reversed().map { (t, zs[$0 + 1], show[$0]) }
                }
                side(run(t0, t1, hidden).map { ($0.0, 0, $0.1) } + upright(t1, right, ends(t1, s), up: true)
                    + run(t1, t0, hidden).map { ($0.0, top, $0.1) } + upright(t0, left, ends(t0, s), up: false))
            }
            var at0 = start
            for (i, h) in holes.enumerated() {
                pier(at0, h.from, i > 0 ? holes[i - 1] : nil, h)
                if h.sill > 1e-6 {
                    side(run(h.from, h.to, hidden).map { ($0.0, 0, $0.1) } + [(h.to, 0, false), (h.to, h.sill, true), (h.from, h.sill, false)])
                }
                if h.head < top - 1e-6 {
                    side([(h.from, h.head, true), (h.to, h.head, false)] + run(h.to, h.from, hidden).map { ($0.0, top, $0.1) } + [(h.from, top, false)])
                }
                at0 = h.to
            }
            pier(at0, end, holes.last, nil)
        }

        // Top, broken only where a hole reaches it.
        let (near, far) = (buried(-half), buried(half))
        func cap(_ t0: Double, _ t1: Double, _ e0: Bool, _ e1: Bool) {
            guard t1 - t0 > 1e-6 else { return }
            let a = run(t0, t1, near), b = run(t1, t0, far)
            face(a.map { at($0.0, -half, top) } + [at(t1, -half, top)] + b.map { at($0.0, half, top) } + [at(t0, half, top)],
                 a.map(\.1) + [e1] + b.map(\.1) + [e0], w.id)
        }
        var from = start, open = ext.a == 0
        for h in holes where h.head >= top - 1e-6 {
            cap(from, h.from, open, true)
            (from, open) = (h.to, true)
        }
        cap(from, end, open, ext.b == 0)

        let all = [true, true, true, true]
        if ends(start, half) || ends(start, -half) { face([at(start, half, 0), at(start, -half, 0), at(start, -half, top), at(start, half, top)], ext.a == 0 ? all : [false, false, false, false], w.id) }
        if ends(end, half) || ends(end, -half) { face([at(end, -half, 0), at(end, half, 0), at(end, half, top), at(end, -half, top)], ext.b == 0 ? all : [false, false, false, false], w.id) }
        for h in holes {
            face([at(h.from, -half, h.sill), at(h.from, half, h.sill), at(h.from, half, h.head), at(h.from, -half, h.head)], all, w.id)
            face([at(h.to, half, h.sill), at(h.to, -half, h.sill), at(h.to, -half, h.head), at(h.to, half, h.head)], all, w.id)
            if h.sill > 1e-6 {
                face([at(h.from, -half, h.sill), at(h.to, -half, h.sill), at(h.to, half, h.sill), at(h.from, half, h.sill)], all, w.id)
                face([at(h.from, 0, h.sill), at(h.to, 0, h.sill), at(h.to, 0, h.head), at(h.from, 0, h.head)], [false, false, false, false], w.id, glass: true, twoSided: true)
            }
        }
    }

    // MARK: Sorting, back to front

    /// Splits space along the faces themselves (a BSP tree), so the order is right even where shapes interlock.
    static func sorted(_ faces: [Face]) -> [Face] {
        guard faces.count > 1 else { return faces }
        // Of a few candidates, split along the one that cuts the fewest others.
        let tries = Set([0, faces.count / 4, faces.count / 2, faces.count * 3 / 4, faces.count - 1])
        let pivot = tries.sorted().min { cuts(faces, faces[$0]) < cuts(faces, faces[$1]) }!
        let p = faces[pivot]
        var front: [Face] = [], back: [Face] = [], level: [Face] = []
        for f in faces { split(f, by: p, &front, &back, &level) }
        // Every face kept points toward the viewer, so the front side is always the nearer one.
        return sorted(back) + level + sorted(front)
    }

    private static let tolerance = 1e-5

    private static func cuts(_ faces: [Face], _ p: Face) -> Int {
        faces.reduce(0) { n, f in
            let d = f.points.map { ($0 - p.points[0]).dot(p.normal) }
            return n + (d.contains { $0 > tolerance } && d.contains { $0 < -tolerance } ? 1 : 0)
        }
    }

    private static func split(_ f: Face, by p: Face, _ front: inout [Face], _ back: inout [Face], _ level: inout [Face]) {
        let d = f.points.map { ($0 - p.points[0]).dot(p.normal) }
        let side = d.map { $0 > tolerance ? 1 : $0 < -tolerance ? -1 : 0 }
        let (ahead, behind) = (side.contains(1), side.contains(-1))
        if !ahead && !behind { return level.append(f) }
        if !behind { return front.append(f) }
        if !ahead { return back.append(f) }
        var a = f, b = f
        (a.points, a.edges, b.points, b.edges) = ([], [], [], [])
        for i in f.points.indices {
            let j = (i + 1) % f.points.count, (s, t) = (side[i], side[j]), e = f.edges[i]
            if s >= 0 { a.points.append(f.points[i]); a.edges.append(s == 0 && t < 0 ? false : e) }
            if s <= 0 { b.points.append(f.points[i]); b.edges.append(s == 0 && t > 0 ? false : e) }
            if s * t < 0 {
                let m = f.points[i] + (f.points[j] - f.points[i]) * (d[i] / (d[i] - d[j]))
                a.points.append(m); a.edges.append(t > 0 ? e : false)
                b.points.append(m); b.edges.append(t < 0 ? e : false)
            }
        }
        if a.points.count > 2 { front.append(a) }
        if b.points.count > 2 { back.append(b) }
    }
}
