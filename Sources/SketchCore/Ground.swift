import Foundation

/// How the 3/4 view shows ground that hides a basement.
public enum GroundView: String, CaseIterable { case cutaway, whole }

/// The lie of the land: a plane, level or sloping one way.
struct Grade {
    var at = Point(0, 0), z = 0.0
    /// How much it rises for each inch along x and y.
    var slope = Point(0, 0)
    func height(_ p: Point) -> Double { z + slope.dot(p - at) }
    func on(_ p: Point) -> Point3 { Point3(p, height(p)) }
    /// Everything over the surface, and under it.
    var above: Half { Half(Point3(slope.x, slope.y, -1), slope.dot(at) - z) }
    var below: Half { -above }
    /// Where the surface is higher than a level.
    func higher(than level: Double) -> Half { Half(Point3(slope.x, slope.y, 0) * -1, z - level - slope.dot(at)) }
}

extension Shape {
    /// A mark saying how far the ground there is below the main floor. Negative is above it.
    public static func grade(at p: Point, below: Double) -> Shape {
        var s = Shape(.grade, p, p)
        s.lift = below
        return s
    }
}

extension Drawing {
    /// One mark makes level ground, and two make a slope from one to the other.
    public var grades: [Shape] { Array(shapes.filter { $0.kind == .grade }.prefix(2)) }
}

extension Solids {
    /// The ground around a house whose main floor is at `level`. Without marks it meets the underside of that floor.
    static func grade(_ d: Drawing, level: Double, slab: Double) -> Grade {
        let marks = d.grades
        guard let m = marks.first else { return Grade(z: level - slab) }
        var g = Grade(at: m.a, z: level - m.lift)
        if marks.count > 1 {
            let run = marks[1].a - m.a, l2 = run.dot(run)
            if l2 > 144 { g.slope = run * ((m.lift - marks[1].lift) / l2) }
        }
        return g
    }

    /// Walls from the underside of the lowest floor down to ground that is lower than that.
    mutating func addFoundation(_ loop: [Point], under low: Double, _ g: Grade, round: Bool = false) {
        let deep = loop.map(g.height).min()!
        guard deep < low - 0.01 else { return }
        for t in Self.convexPieces(loop) {
            let b = Block(loop: t.map { flatSpin(loop[$0]) }, from: deep, to: low, cuts: [spin(g.above)])
            if !b.isEmpty { blocks.append(b) }
        }
        let id = UUID()
        for (p, q) in zip(loop, loop.dropFirst() + loop.prefix(1)) {
            let side = Sheet(points: [Point3(p, deep), Point3(q, deep), Point3(q, low), Point3(p, low)], edges: [true, !round, false, !round])
            if let s = side.within([g.above]) { place(s.points, s.edges, id) }
        }
    }

    /// Whether a side of the house in view is buried deep enough to be worth uncovering.
    func isBuried(_ slabs: [Slab], _ g: Grade) -> Bool {
        slabs.contains { s in
            zip(s.loop, s.loop.dropFirst() + s.loop.prefix(1)).contains { p, q in
                let d = q - p, out = spin(Point3(d.y, -d.x, 0))
                return out.x + out.y > 1e-6 && g.height((p + q) * 0.5) - s.top > 24
            }
        }
    }

    /// The near part of the ground, up to a ragged line through the two corners at the sides of the house.
    func nearSide(_ slabs: [Slab], reach: Double) -> (line: [Point], region: [Point]) {
        let p = slabs.flatMap(\.loop).map(flatSpin)
        let left = Point(p.map(\.x).min()!, p.map(\.y).max()!), right = Point(p.map(\.x).max()!, p.map(\.y).min()!)
        let u = (right - left) * (1 / (right - left).length), n = Point(-u.y, u.x)
        // Always the same line, so it holds still.
        let along = [22.0, 41, 73, 96, 131, 158, 196], out = [7.0, -6, 9, -9, 4, -8, 6]
        func ragged(_ from: Point, _ way: Point) -> [Point] {
            var all: [Point] = [], base = 0.0
            while base < reach {
                for (a, o) in zip(along, out) { all.append(from + way * (base + a) + n * o) }
                base += 210
            }
            return all
        }
        let line = ragged(left, u * -1).reversed() + [left, right] + ragged(right, u)
        let region = line + [line.last! + n * (3 * reach), line[0] + n * (3 * reach)]
        func back(_ p: Point) -> Point { let q = unspin(Point3(p, 0)); return Point(q.x, q.y) }
        let turned = region.map(back)
        return (line.map(back), Room.area(turned) < 0 ? turned.reversed() : turned)
    }

    /// A floor, with the levels of its top and underside.
    struct Slab { var loop: [Point], top: Double, low: Double }
}

extension Array where Element == Floor {
    /// The floor the ground is measured from: the lowest that wasn't added as a basement.
    public var main: Int { firstIndex { !$0.below } ?? 0 }
}

extension Solids {
    private static func grade(_ house: [Drawing], main: Int) -> Grade? {
        guard house.indices.contains(main), main > 0 || !house[main].grades.isEmpty else { return nil }
        let z = levels(house)
        return grade(house[main], level: z.levels[main], slab: z.slabs[main])
    }

    /// How far the ground at a spot is below the main floor, as things are now.
    public static func groundBelow(_ house: [Drawing], main: Int, at p: Point) -> Double {
        let z = levels(house)
        return z.levels[main] - grade(house[main], level: z.levels[main], slab: z.slabs[main]).height(p)
    }

    /// Whether the ground hides part of a floor.
    public static func isSunk(_ house: [Drawing], main: Int) -> Bool {
        guard let g = grade(house, main: main) else { return false }
        let z = levels(house).levels
        return house.indices.contains { i in house[i].footprints.contains { $0.contains { g.height($0) > z[i] + 1 } } }
    }

    /// How far the ground outside a door or window comes above its bottom. Nil if it doesn't, or if both sides are indoors.
    public static func ground(over o: Shape, _ house: [Drawing], main: Int, floor i: Int) -> Double? {
        guard let g = grade(house, main: main), o.isOpening, o.length > 0 else { return nil }
        let v = (o.b - o.a) * (1 / o.length), n = Point(-v.y, v.x) * (o.thickness / 2 + 1), rooms = rooms(house, floor: i)
        let out = [o.center + n, o.center - n].filter { p in !rooms.contains { $0.contains(p) } }
        guard let p = out.first else { return nil }
        let over = g.height(p) - levels(house).levels[i] - o.lift
        return over > 0.5 ? over : nil
    }
}

extension UnitSystem {
    /// A distance down, where nothing and less than nothing are fine.
    public func parseSigned(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        if t.hasPrefix("-") { return parseSigned(String(t.dropFirst())).map { -$0 } }
        if Double(t.trimmingCharacters(in: CharacterSet(charactersIn: " '\"cmftin"))) == 0 { return 0 }
        return parse(t)
    }
    public func formatSigned(_ v: Double) -> String { abs(v) < 0.01 ? "0" : (v < 0 ? "-" : "") + format(abs(v)) }
}
