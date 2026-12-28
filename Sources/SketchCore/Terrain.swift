import Foundation

// A ground mark inside a dotted shape levels just that shape. The ground around it keeps its own lie, with a straight step between the two.

extension Drawing {
    /// The dotted shape around a spot: the smallest, if there are several.
    public func landscape(at p: Point) -> Shape? {
        areaShapes.filter { $0.style == .dotted && $0.contains(p, slop: 0) }.min { $0.size < $1.size }
    }

    /// The dotted shapes that are level, each with the mark that says how high. The smallest come first, and lie on top of the others.
    public var pads: [(area: Shape, mark: Shape)] {
        var all: [(area: Shape, mark: Shape)] = []
        for m in shapes where m.kind == .grade {
            guard let a = landscape(at: m.a), !all.contains(where: { $0.area.id == a.id }) else { continue }
            all.append((a, m))
        }
        return all.sorted { $0.area.size < $1.area.size }
    }

    /// One mark makes level ground, and two make a slope from one to the other. Those inside dotted shapes have nothing to do with it.
    public var grades: [Shape] { Array(shapes.filter { $0.kind == .grade && landscape(at: $0.a) == nil }.prefix(2)) }

    /// Marks that do nothing, because others came first.
    public var idleMarks: Set<UUID> {
        let used = Set(grades.map(\.id) + pads.map(\.mark.id))
        return Set(shapes.filter { $0.kind == .grade && !used.contains($0.id) }.map(\.id))
    }

    /// Some shapes, with the marks that level them. Left behind, a mark would change the ground everywhere else.
    func withMarks(_ ids: Set<UUID>) -> Set<UUID> {
        guard shapes.contains(where: { $0.style == .dotted && ids.contains($0.id) }) else { return ids }
        return ids.union(pads.filter { ids.contains($0.area.id) && !$0.mark.locked }.map(\.mark.id))
    }
}

/// The lie of the land with its level places.
struct Terrain {
    struct Pad {
        /// The whole outline, and what shows of it past smaller ones, in convex pieces.
        var outline: [Point], pieces: [[Point]], z: Double, isRound: Bool
        var grade: Grade { Grade(z: z) }
    }
    var base = Grade()
    var pads: [Pad] = []

    func pad(at p: Point) -> Int? { pads.firstIndex { Shape(polygon: $0.outline).contains(p, slop: 0) } }
    func height(_ p: Point) -> Double { pad(at: p).map { pads[$0].z } ?? base.height(p) }
    func grade(at p: Point) -> Grade { pad(at: p).map { pads[$0].grade } ?? base }

    mutating func lower(by d: Double) {
        base.z -= d
        for i in pads.indices { pads[i].z -= d }
    }

    /// The parts of something over each place, with the ground there. `nudge` looks a little to one side.
    /// `lips` draws a line where the ground around a level place breaks off.
    func split(_ s: Sheet, nudge: Point3 = Point3(0, 0, 0), lips: Bool = false) -> [(sheet: Sheet, ground: Grade)] {
        guard !pads.isEmpty else { return [(s, base)] }
        func moved(_ s: Sheet, _ d: Point3) -> Sheet { Sheet(points: s.points.map { $0 + d }, edges: s.edges) }
        var rest = [moved(s, nudge)], out: [(sheet: Sheet, ground: Grade)] = []
        for pad in pads {
            let isStep = lips && pad.outline.contains { abs(base.height($0) - pad.z) > 0.05 }
            for piece in pad.pieces {
                let planes = Solids.upright(piece)
                for r in rest { if let w = r.within(planes, edge: false) { out.append((moved(w, nudge * -1), pad.grade)) } }
                rest = rest.flatMap { $0.minus(planes, edge: isStep) }
            }
        }
        return out + rest.map { (moved($0, nudge * -1), base) }
    }

    /// Lays something flat on the ground, in as many pieces as it takes.
    func lay(_ loop: [Point], _ edges: [Bool], lips: Bool = false) -> [(sheet: Sheet, ground: Grade)] {
        split(Sheet(points: loop.map { Point3($0, 0) }, edges: edges), lips: lips).map { s, g in
            (Sheet(points: s.points.map { g.on(Point($0.x, $0.y)) }, edges: s.edges), g)
        }
    }

    /// How high the ground is just outside an outline.
    func heights(around loop: [Point]) -> [Double] {
        guard !pads.isEmpty else { return loop.map(base.height) }
        return zip(loop, loop.dropFirst() + loop.prefix(1)).flatMap { p, q -> [Double] in
            let d = q - p, n = max(2, Int((d.length / 12).rounded(.up)))
            guard d.length > 1e-9 else { return [] }
            let out = Point(d.y, -d.x) * (1 / d.length)
            return (0...n).map { height(p + d * (Double($0) / Double(n)) + out) }
        }
    }

    /// The straight steps around the level places, facing whichever way is lower. Nothing stands against the inside of `houses`.
    func steps(beside houses: [[Point]]) -> [(sheet: Sheet, out: Point)] {
        var all: [(sheet: Sheet, out: Point)] = []
        for (i, pad) in pads.enumerated() {
            for (p, q) in zip(pad.outline, pad.outline.dropFirst() + pad.outline.prefix(1)) where (q - p).length > 1e-6 {
                let d = q - p, out = Point(d.y, -d.x) * (1 / d.length)
                // Broken wherever it crosses another outline.
                var stops = [0.0, 1]
                for loop in pads.indices.filter({ $0 != i }).map({ pads[$0].outline }) + houses {
                    for (a, b) in zip(loop, loop.dropFirst() + loop.prefix(1)) {
                        let e = b - a, turn = d.cross(e)
                        if abs(turn) > 1e-9 {
                            let t = (a - p).cross(e) / turn, u = (a - p).cross(d) / turn
                            if t > 1e-6, t < 1 - 1e-6, u > -1e-6, u < 1 + 1e-6 { stops.append(t) }
                        } else {
                            stops += [a, b].map { ($0 - p).dot(d) / d.dot(d) }.filter { $0 > 1e-6 && $0 < 1 - 1e-6 }
                        }
                    }
                }
                stops.sort()
                for (s, t) in zip(stops, stops.dropFirst()) where t - s > 1e-6 {
                    let mid = p + d * ((s + t) / 2), beyond = mid + out * 0.5
                    guard self.pad(at: mid - out * 0.5) == i, !houses.contains(where: { Shape(polygon: $0).contains(beyond, slop: 0) }) else { continue }
                    let other = self.pad(at: beyond)
                    // Two side by side share one step.
                    if let other, other == i || (other < i && Shape(polygon: pads[other].outline).edges.contains { mid.distance(toSegment: $0.0, $0.1) < 0.5 }) { continue }
                    let g = other.map { pads[$0].grade } ?? base, (a, b) = (p + d * s, p + d * t)
                    let z = [pad.z, g.height(a), g.height(b)], low = z.min()!, high = z.max()!
                    guard high - low > 0.05 else { continue }
                    let whole = Sheet(points: [Point3(a, low), Point3(b, low), Point3(b, high), Point3(a, high)], edges: [true, t == 1 && !pad.isRound, true, s == 0 && !pad.isRound])
                    // Cut into the hill, it faces in. Built out from it, it faces out.
                    if let cut = whole.within([g.below, pad.grade.above]) { all.append((cut, out * -1)) }
                    if let fill = whole.within([pad.grade.below, g.above]) { all.append((fill, out)) }
                }
            }
        }
        return all
    }
}

extension Solids {
    static func terrain(_ d: Drawing, level: Double, slab: Double) -> Terrain {
        var t = Terrain(base: grade(d, level: level, slab: slab)), taken: [[Point]] = []
        for (area, mark) in d.pads {
            let loop = area.loop, whole = convexPieces(loop).map { $0.map { loop[$0] } }
            t.pads.append(.init(outline: loop, pieces: taken.reduce(whole) { all, h in all.flatMap { cut(h, from: $0) } }, z: level - mark.lift, isRound: area.kind == .ellipse))
            taken += whole
        }
        return t
    }

    static func terrain(_ house: [Drawing], main: Int) -> Terrain? {
        guard house.indices.contains(main), main > 0 || house[main].hasGround else { return nil }
        let z = levels(house)
        return terrain(house[main], level: z.levels[main], slab: z.slabs[main])
    }
}

extension Drawing {
    var hasGround: Bool { shapes.contains { $0.kind == .grade } }
}
