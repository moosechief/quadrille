import Foundation

/// The names are written into files, so don't rename them.
public enum RoofStyle: String, Codable, CaseIterable {
    case aFrame, gable, hip, shed, flat
}

/// How much of the roofs to show in the 3/4 view.
public enum RoofView: String, CaseIterable { case off, cutaway, on }

extension Shape {
    /// A roof over a box that reaches the outside of the walls. `up` is the way it climbs, so a ridge runs across that.
    public static func roof(_ style: RoofStyle, _ p: Point, _ q: Point, up: Side? = nil) -> Shape {
        var s = Shape(.roof, p, q)
        s.roof = style
        s.pitch = style.usualPitch
        s.overhang = 12
        s.thickness = 10
        // A ridge usually runs the long way.
        s.up = up ?? (s.width >= s.depth ? .north : .east)
        return s
    }

    /// From the bottom of the slope to the peak, underneath.
    public var roofRise: Double {
        switch roof {
        case .flat: 0
        case .shed: pitch * run
        case .gable, .aFrame: pitch * run / 2
        case .hip: pitch * min(run, up == .north || up == .south ? width : depth) / 2
        }
    }

    /// Under an A-frame, the two lines on the plan where the ceiling is `clear` above a floor that is `level` above its foot.
    public func headroom(level: Double, clear: Double = 60) -> [(Point, Point)] {
        guard kind == .roof, roof == .aFrame, pitch > 0 else { return [] }
        let f = RoofFrame(self, plate: 0), t = f.half.t - (level + clear) / pitch
        return t > 0 ? [-t, t].map { (f.at(-f.half.s, $0), f.at(f.half.s, $0)) } : []
    }
}

/// A roof as planes: each gives a height over the plan, and the lowest one counts.
struct RoofFrame {
    let shape: Shape
    let center, s, t: Point
    /// Half the box, along the ridge and up the slope.
    let half: (s: Double, t: Double)
    /// How far past the box it reaches.
    let over: (s: Double, t: Double)
    /// The height the slope starts from, at the edge of the box, underneath.
    let plate: Double
    /// Straight up through the roof.
    let rise: Double
    let slopes: [(s: Double, t: Double, c: Double)]
    var isAFrame: Bool { shape.roof == .aFrame }

    init(_ r: Shape, plate: Double) {
        shape = r
        self.plate = plate
        center = r.center
        t = r.up.out.rotated(by: r.rotation)
        s = Point(-t.y, t.x)
        let level = r.up == .east || r.up == .west, p = r.pitch
        half = level ? (r.depth / 2, r.width / 2) : (r.width / 2, r.depth / 2)
        rise = r.thickness * (1 + p * p).squareRoot()
        switch r.roof {
        case .flat: slopes = [(0, 0, 0)]
        case .shed: slopes = [(0, p, p * half.t)]
        case .gable, .aFrame: slopes = [(0, p, p * half.t), (0, -p, p * half.t)]
        case .hip: slopes = [(0, p, p * half.t), (0, -p, p * half.t), (p, 0, p * half.s), (-p, 0, p * half.s)]
        }
        // An A-frame's outside runs on down until it meets the floor.
        over = (r.overhang, r.roof == .aFrame && p > 0 ? rise / p : r.overhang)
    }

    func at(_ a: Double, _ b: Double) -> Point { center + s * a + t * b }
    func local(_ p: Point) -> (s: Double, t: Double) { ((p - center).dot(s), (p - center).dot(t)) }
    func covers(_ p: Point) -> Bool { let q = local(p); return abs(q.s) <= half.s + 0.01 && abs(q.t) <= half.t + 0.01 }
    func box(_ a: Double, _ b: Double) -> [Point] { [at(-a, -b), at(a, -b), at(a, b), at(-a, b)] }

    /// Below slope `i`, `lift` above its underside.
    private func below(_ i: Int, _ lift: Double) -> Half {
        let g = s * slopes[i].s + t * slopes[i].t
        return Half(Point3(-g.x, -g.y, 1), plate + lift + slopes[i].c - g.dot(center))
    }
    var underside: [Half] { slopes.indices.map { below($0, 0) } }
    var top: [Half] { slopes.indices.map { below($0, rise) } }

    /// The indoors of the roof: what another roof loses where the two cross.
    var inside: [Half] {
        func wall(_ d: Point, _ reach: Double) -> Half { Half(Point3(d, 0), d.dot(center) + reach - 0.02) }
        return [wall(s, half.s), wall(s * -1, half.s), wall(t, half.t), wall(t * -1, half.t), Half(Point3(0, 0, -1), 24 - plate)]
            + top.map { Half($0.n, $0.c - 0.02) }
    }

    /// The plan of each slope, out to the eaves.
    var plans: [[Point]] { slopes.indices.map { plan($0, half.s + over.s, half.t + over.t) } }

    /// The part of a box around the middle that slope `i` covers.
    func plan(_ i: Int, _ s: Double, _ t: Double) -> [Point] {
        var piece: Sheet? = Sheet(points: box(s, t).map { Point3($0, 0) }, edges: [true, true, true, true])
        for j in slopes.indices where j != i {
            let (a, b) = (below(i, 0), below(j, 0))
            // Where slope i is the lower of the two.
            piece = piece?.cut(Half(Point3(b.n.x - a.n.x, b.n.y - a.n.y, 0), b.c - a.c), edge: true).within
        }
        return piece?.points.map { Point($0.x, $0.y) } ?? []
    }

    /// Height of slope `i` over a point, `lift` above its underside.
    func height(_ i: Int, _ p: Point, _ lift: Double) -> Double { let h = below(i, lift); return h.c - h.n.x * p.x - h.n.y * p.y }

    /// Everything on the near side of a ragged line across the roof, out to `reach` from its middle.
    func broken(toward viewer: Point, reach: Double) -> [Point] {
        let (a, b) = (viewer.dot(s) < 0 ? -1.0 : 1, viewer.dot(t) < 0 ? -1.0 : 1)
        // On a slant: well back on the near slope, so it lifts away, and further forward on the far one, which hides nothing.
        let near = at(a * -0.75 * half.s, b * half.t), far = at(a * 0.35 * half.s, -b * half.t)
        let mid = (near + far) * 0.5, u = (far - near) * (1 / (far - near).length)
        var back = Point(-u.y, u.x)
        if back.dot(viewer) > 0 { back = back * -1 }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func chance() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31)
        }
        // Broken boards: uneven widths, mostly small steps, now and then a longer splinter.
        let step = (far - near).length / 15
        var line: [Point] = [], x = -reach, drift = 0.0
        while x < reach {
            drift = drift * 0.6 + (chance() - 0.5) * step * 0.7
            line.append(mid + u * x + back * (drift + (line.count % 2 == 0 ? 1 : -1) * step * 0.45 * pow(chance(), 1.5)))
            x += step * (0.35 + 1.1 * chance())
        }
        let loop = line + [line.last! - back * (2 * reach), line[0] - back * (2 * reach)]
        return Room.area(loop) > 0 ? loop : loop.reversed()
    }
}

// MARK: Walls under an A-frame

extension Drawing {
    /// How high the walls make this floor.
    var storey: Double {
        let walls = shapes.filter { $0.kind == .wall }.map(\.height).max() ?? 0
        // A railing alone doesn't say how high the next floor is.
        if shapes.contains(where: { $0.kind == .loft }) { return max(walls, 96) }
        return walls > 0 ? walls : shapes.contains { $0.kind == .roof } ? 96 : 0
    }

    /// Carries an A-frame's end walls up to the peak, unless a floor above has a wall there to do it.
    func raised(to frames: [RoofFrame], level: Double, under above: [Drawing]) -> Drawing {
        var d = self
        for f in frames {
            for i in d.shapes.indices {
                guard let e = f.end(of: d.shapes[i]), !above.contains(where: { $0.shapes.contains { f.end(of: $0) == e } }) else { continue }
                d.shapes[i].height = max(d.shapes[i].height, f.plate + f.shape.roofRise - level)
            }
        }
        return d
    }

    /// The two ends of a loft along the ridge. Where a wall or railing runs all the way across, the end is its middle, and the slab goes out to its far side.
    func reach(_ loft: Shape, _ f: RoofFrame) -> (lo: Double, hi: Double, walled: (lo: Bool, hi: Bool), edge: (Double, Double)) {
        let e = loft.handles.map { f.local($0).s }
        let across = shapes.filter { w in
            guard w.kind == .wall, w.length > 0 else { return false }
            let (p, q) = (f.local(w.a), f.local(w.b)), half = (loft.ridgeIsLevel ? loft.depth : loft.width) / 2
            return abs(p.s - q.s) < 0.1 * w.length && min(p.t, q.t) < -half + 1 && max(p.t, q.t) > half - 1
        }
        func side(_ s: Double, _ out: Double) -> (Double, Bool, Double) {
            guard let w = across.first(where: { abs(f.local($0.center).s - s) < $0.thickness / 2 + 6 }) else { return (s, false, s) }
            let m = f.local(w.center).s
            return (m, true, out > 0 ? max(s, m + w.thickness / 2) : min(s, m - w.thickness / 2))
        }
        let (lo, hi) = (side(min(e[0], e[1]), -1), side(max(e[0], e[1]), 1))
        return (lo.0, hi.0, (lo.1, hi.1), (lo.2, hi.2))
    }

    /// Under an A-frame the roof is the side walls. Gives the walls carried out to the slope of a floor whose height is `level`,
    /// leaves out side walls the roof replaces, and adds stand-ins for the roof itself, so rooms close.
    func meeting(_ frames: [RoofFrame], level: Double) -> (filled: Drawing, closed: Drawing) {
        var filled = self, extra: [Shape] = []
        for f in frames where f.shape.pitch > 0 {
            let inner = f.half.t - (level - f.plate) / f.shape.pitch, thick = f.over.t, line = inner + thick / 2
            guard inner > 12 else { continue }
            var gone: Set<UUID> = []
            for i in filled.shapes.indices where filled.shapes[i].kind == .wall && filled.shapes[i].length > 0 {
                let w = filled.shapes[i], (p, q) = (f.local(w.a), f.local(w.b)), mid = f.local(w.center)
                guard abs(mid.s) <= f.half.s + 0.01, abs(mid.t) <= f.half.t + 24 else { continue }
                let slant = abs(q.t - p.t) / w.length
                if slant < 0.1 {
                    if abs(mid.t) > inner - 12 { gone.insert(w.id) }
                    continue
                }
                guard slant > 0.5 else { continue }
                // An end that is near the slope, or past it, goes to the middle of the roof.
                func moved(_ p: (s: Double, t: Double), _ q: (s: Double, t: Double)) -> Point? {
                    let side = p.t > q.t ? 1.0 : -1
                    guard p.t * side > inner - 24 else { return nil }
                    let k = (line * side - q.t) / (p.t - q.t)
                    return f.at(q.s + (p.s - q.s) * k, line * side)
                }
                let (a, b) = (moved(p, q) ?? w.a, moved(q, p) ?? w.b), shift = (w.a - a).dot((w.b - w.a) * (1 / w.length))
                (filled.shapes[i].a, filled.shapes[i].b) = (a, b)
                for k in filled.shapes.indices where filled.shapes[k].host == w.id { filled.shapes[k].along += shift }
            }
            filled.shapes.removeAll { gone.contains($0.id) || ($0.host.map(gone.contains) ?? false) }
            func stand(_ p: Point, _ q: Point, _ t: Double) {
                var w = Shape(.wall, p, q)
                w.thickness = t
                extra.append(w)
            }
            // Along a loft, or the whole roof if the floor is made of walls.
            let lofts = filled.shapes.filter { $0.kind == .loft && $0.host == f.shape.id }.map { filled.reach($0, f) }
            for r in lofts.isEmpty ? [(lo: -f.half.s, hi: f.half.s, walled: (lo: true, hi: true), edge: (0.0, 0.0))] : lofts {
                for side in [-1.0, 1] { stand(f.at(r.lo, line * side), f.at(r.hi, line * side), thick) }
                if !r.walled.lo { stand(f.at(r.lo, -line), f.at(r.lo, line), 0.01) }
                if !r.walled.hi { stand(f.at(r.hi, -line), f.at(r.hi, line), 0.01) }
            }
        }
        var closed = filled
        closed.shapes += extra
        return (filled, closed)
    }
}
