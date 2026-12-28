import Foundation

// Roofs as they are placed and drawn on the plan.

extension RoofStyle {
    public var name: String { self == .aFrame ? "A-frame" : rawValue.capitalized }
    /// The slope a new one starts with.
    public var usualPitch: Double {
        switch self {
        case .aFrame: tan(.pi / 3)
        case .gable, .hip: 0.5
        case .shed: 0.25
        case .flat: 0
        }
    }
    /// The slopes it can have. A shallow A-frame would never reach the floor.
    public var pitches: ClosedRange<Double> { tan((self == .aFrame ? 30 : 1) * .pi / 180)...tan(80 * .pi / 180) }
}

extension UnitSystem {
    /// "6/12" as builders write it, or degrees.
    public func formatSlope(_ pitch: Double, degrees: Bool) -> String {
        degrees ? String(format: "%g°", (atan(pitch) * 1800 / .pi).rounded() / 10) : String(format: "%g/12", (pitch * 1200).rounded() / 100)
    }

    /// Reads "6/12", "6:12", "6 in 12" or "30°". A bare number is degrees, or inches in 12, whichever is showing.
    public func parseSlope(_ input: String, degrees: Bool) -> Double? {
        let s = input.lowercased().trimmingCharacters(in: .whitespaces)
        if let m = s.wholeMatch(of: /(\d+\.?\d*|\.\d+)\s*(?:\/|:|in)\s*(\d+\.?\d*)/), let n = Double(m.1), let d = Double(m.2), d > 0, n > 0 { return n / d }
        guard let m = s.wholeMatch(of: /(\d+\.?\d*|\.\d+)\s*(°|deg|degrees?)?/), let v = Double(m.1), v > 0 else { return nil }
        if m.2 == nil && !degrees { return v / 12 }
        return v < 90 ? tan(v * .pi / 180) : nil
    }
}

extension Shape {
    /// Changes the kind of roof, with a slope that suits it unless the old one was chosen and still fits.
    public mutating func setRoof(_ style: RoofStyle) {
        let chosen = abs(pitch - roof.usualPitch) > 1e-6
        if !chosen || roof == .aFrame || style == .aFrame || style == .flat || roof == .flat { pitch = style.usualPitch }
        roof = style
    }

    /// Whether the ridge runs across the page, before any rotation.
    public var ridgeIsLevel: Bool { up == .north || up == .south }

    /// The outermost edge of a roof.
    public var eaves: [Point] {
        let f = RoofFrame(self, plate: 0)
        return f.box(f.half.s + f.over.s, f.half.t + f.over.t)
    }

    /// Ridges and hips, and the high edge of a shed roof.
    var ridges: [(Point, Point)] {
        let f = RoofFrame(self, plate: 0), (s, t) = (f.half.s + f.over.s, f.half.t + f.over.t)
        switch roof {
        case .flat: return []
        case .shed: return [(f.at(-s, t), f.at(s, t))]
        case .gable, .aFrame: return [(f.at(-s, 0), f.at(s, 0))]
        case .hip:
            let r = min(s, t), ends = s > t ? (f.at(-s + r, 0), f.at(s - r, 0)) : (f.at(0, -t + r), f.at(0, t - r))
            let first = s > t ? [f.at(-s, -t), f.at(-s, t)] : [f.at(-s, -t), f.at(s, -t)], last = s > t ? [f.at(s, -t), f.at(s, t)] : [f.at(-s, t), f.at(s, t)]
            return first.map { ($0, ends.0) } + last.map { ($0, ends.1) } + ((ends.1 - ends.0).length > 0.01 ? [ends] : [])
        }
    }
}

/// Lines on a floor's plan that come from an A-frame, perhaps one that stands on a floor below.
public struct Headroom {
    public var a, b: Point
    /// Where the roof meets this floor. Otherwise, where there is just room to stand under it.
    public var isFoot: Bool
}

extension Solids {
    /// How high each floor is, and the thickness of the slab under it.
    static func levels(_ house: [Drawing]) -> (levels: [Double], slabs: [Double]) {
        var levels: [Double] = [], slabs: [Double] = [], z = 0.0
        for (i, d) in house.enumerated() {
            slabs.append(i > 0 ? thickness(above: house[i - 1]) : usualThickness)
            if i > 0 { z += slabs[i] }
            levels.append(z)
            z += d.storey
        }
        return (levels, slabs)
    }

    public static func headroom(_ house: [Drawing], floor i: Int, clear: Double) -> [Headroom] {
        guard house.indices.contains(i) else { return [] }
        let z = levels(house).levels
        return (0...i).flatMap { j in
            house[j].shapes.filter { $0.kind == .roof && $0.isDrawable }.flatMap { r in
                (j < i ? r.headroom(level: z[i] - z[j], clear: 0).map { Headroom(a: $0.0, b: $0.1, isFoot: true) } : [])
                    + r.headroom(level: z[i] - z[j], clear: clear).map { Headroom(a: $0.0, b: $0.1, isFoot: false) }
            }
        }
    }

    /// The rooms of one floor, counting an A-frame as the side walls it stands in for.
    public static func rooms(_ house: [Drawing], floor i: Int) -> [Room] {
        let z = levels(house).levels, drawn = house[i].rooms
        let frames = (0...i).flatMap { j in house[j].shapes.filter { $0.kind == .roof && $0.isDrawable && $0.roof == .aFrame }.map { RoofFrame($0, plate: z[j]) } }
        guard !frames.isEmpty else { return drawn }
        let more = house[i].meeting(frames, level: z[i]).closed.rooms.filter { r in
            let c = r.inside.reduce(Point(0, 0), +) * (1 / Double(r.inside.count))
            return !drawn.contains { d in d.contains(c) || r.contains(d.inside.reduce(Point(0, 0), +) * (1 / Double(d.inside.count))) }
        }
        return drawn + more
    }
}

extension Room {
    /// Corners of the box around the outside of its walls.
    public var outside: (min: Point, max: Point) {
        let lo = middle.reduce(middle[0]) { Point(Swift.min($0.x, $1.x), Swift.min($0.y, $1.y)) }, hi = middle.reduce(middle[0]) { Point(Swift.max($0.x, $1.x), Swift.max($0.y, $1.y)) }
        return (lo * 2 - min, hi * 2 - max)
    }
    public var center: Point { (min + max) * 0.5 }
}

extension Drawing {
    /// The lines a roof makes on the plan, without the parts that are under another roof.
    public func roofLines(_ r: Shape, whole: Bool = false) -> (eaves: [(Point, Point)], ridges: [(Point, Point)]) {
        let e = r.eaves, all = (Array(zip(e, e.dropFirst() + e.prefix(1))), r.ridges)
        func frame(_ s: Shape) -> RoofFrame { RoofFrame(s, plate: s.roof == .aFrame ? 0 : storey) }
        let others = whole ? [] : shapes.filter { $0.kind == .roof && $0.id != r.id && $0.isDrawable }.map(frame)
        guard !others.isEmpty else { return all }
        let mine = frame(r)
        func top(_ f: RoofFrame, _ p: Point) -> Double { f.plans.indices.map { f.height($0, p, f.rise) }.min()! }
        func hidden(_ p: Point) -> Bool {
            others.contains { f in
                let q = f.local(p)
                return abs(q.s) < f.half.s + f.over.s - 0.01 && abs(q.t) < f.half.t + f.over.t - 0.01 && top(f, p) > top(mine, p) + 0.5
            }
        }
        func seen(_ l: (Point, Point)) -> [(Point, Point)] {
            let n = max(1, Int(((l.1 - l.0).length / 2).rounded(.up)))
            func at(_ i: Int) -> Point { l.0 + (l.1 - l.0) * (Double(i) / Double(n)) }
            var out: [(Point, Point)] = [], start: Int?
            for i in 0...n {
                let show = i < n && !hidden(at(i) + (l.1 - l.0) * (0.5 / Double(n)))
                if show, start == nil { start = i }
                if !show, let s = start { out.append((at(s), at(i))); start = nil }
            }
            return out
        }
        return (all.0.flatMap(seen), all.1.flatMap(seen))
    }

    /// Roofs to cover what the walls around `p` close in, or everything if there is no `p`: one for each wing, crossing at the middle
    /// of the widest part. A floor above keeps its part to itself, unless that is where `p` is.
    public func roofs(at p: Point? = nil, under above: Drawing? = nil) -> [Shape] {
        let loops = footprints.filter { loop in p.map { Shape(polygon: loop).contains($0, slop: 0) } ?? true }
        if !loops.isEmpty {
            let up = above?.footprints ?? []
            return loops.flatMap { loop in
                let left = Self.covering(loop, at: p, except: up)
                return left.isEmpty && p != nil ? Self.covering(loop, at: p, except: []) : left
            }
        }
        // Nothing closed in, like the two end walls of an A-frame: cover them all, with the ridge going from one to the other.
        let walls = shapes.filter { $0.kind == .wall && $0.length > 0 }
        guard footprints.isEmpty, let long = walls.max(by: { $0.length < $1.length }) else { return [] }
        let turn = Self.tilt(long.a, long.b), c = walls.flatMap(outline).map { $0.rotated(by: -turn) }
        let lo = Point(c.map(\.x).min()!, c.map(\.y).min()!), hi = Point(c.map(\.x).max()!, c.map(\.y).max()!)
        guard min(hi.x - lo.x, hi.y - lo.y) >= 24 else { return [] }
        let d = (long.b - long.a).rotated(by: -turn), level = abs(d.x) > abs(d.y)
        let same = walls.allSatisfy { abs(($0.b - $0.a).cross(long.b - long.a)) < 0.01 * $0.length * long.length }
        var r = Shape.roof(.gable, lo, hi, up: same ? (level ? .east : .north) : nil)
        r.rotate(by: turn, around: Point(0, 0))
        return p.map { r.contains($0, slop: 0) } ?? true ? [r] : []
    }

    /// How far a line is from running straight across or down the page.
    private static func tilt(_ a: Point, _ b: Point) -> Double {
        let t = remainder(atan2(b.y - a.y, b.x - a.x), .pi / 2)
        return abs(t) < 1e-6 ? 0 : t
    }

    private struct Box { var x0, y0, x1, y1: Double; var short: Double { min(x1 - x0, y1 - y0) }; var area: Double { (x1 - x0) * (y1 - y0) } }

    private static func covering(_ loop: [Point], at p: Point?, except above: [[Point]]) -> [Shape] {
        let sides = Array(zip(loop, loop.dropFirst() + loop.prefix(1))), long = sides.max { ($0.1 - $0.0).length < ($1.1 - $1.0).length }!
        let turn = tilt(long.0, long.1), flat = loop.map { $0.rotated(by: -turn) }, over = above.map { $0.map { $0.rotated(by: -turn) } }
        func made(_ b: Box, _ up: Side?) -> Shape {
            var r = Shape.roof(.gable, Point(b.x0, b.y0), Point(b.x1, b.y1), up: up)
            r.rotate(by: turn, around: Point(0, 0))
            return r
        }
        func stops(_ v: [Double]) -> [Double] { v.sorted().reduce(into: []) { out, x in if out.last.map({ x - $0 > 0.5 }) ?? true { out.append(x) } } }
        let corners = flat + over.flatMap { $0 }, xs = stops(corners.map(\.x)), ys = stops(corners.map(\.y))
        let (x0, x1, y0, y1) = (flat.map(\.x).min()!, flat.map(\.x).max()!, flat.map(\.y).min()!, flat.map(\.y).max()!)
        let square = zip(flat, flat.dropFirst() + flat.prefix(1)).allSatisfy { min(abs($0.x - $1.x), abs($0.y - $1.y)) < 0.5 }
        // One simple roof over anything with slanted walls or very many corners.
        guard square, xs.count <= 16, ys.count <= 16 else { return [made(Box(x0: x0, y0: y0, x1: x1, y1: y1), nil)] }

        let inside = Shape(polygon: flat), upper = over.map { Shape(polygon: $0) }, (w, h) = (xs.count - 1, ys.count - 1)
        var open = (0..<w).map { i in
            (0..<h).map { j in
                let c = Point((xs[i] + xs[i + 1]) / 2, (ys[j] + ys[j + 1]) / 2)
                return inside.contains(c, slop: 0) && !upper.contains { $0.contains(c, slop: 0) }
            }
        }
        if let q = p?.rotated(by: -turn) {
            // Only the part around the click.
            guard let i = (0..<w).last(where: { xs[$0] <= q.x }), let j = (0..<h).last(where: { ys[$0] <= q.y }), open[i][j] else { return [] }
            var near = open.map { $0.map { _ in false } }, todo = [(i, j)]
            while let (i, j) = todo.popLast() {
                guard (0..<w).contains(i), (0..<h).contains(j), open[i][j], !near[i][j] else { continue }
                near[i][j] = true
                todo += [(i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)]
            }
            open = near
        }
        /// Every box of open cells.
        var boxes: [(i: ClosedRange<Int>, j: ClosedRange<Int>, box: Box)] = []
        for i0 in 0..<w { for j0 in 0..<h where open[i0][j0] {
            var last = h - 1
            for i1 in i0..<w {
                var j1 = j0
                while j1 <= last, open[i1][j1] { j1 += 1 }
                guard j1 > j0 else { break }
                last = j1 - 1
                boxes.append((i0...i1, j0...last, Box(x0: xs[i0], y0: ys[j0], x1: xs[i1 + 1], y1: ys[last + 1])))
            }
        } }
        var bare = open, placed: [Box] = [], out: [Shape] = []
        /// The part of a box no roof covers yet.
        func rest(_ b: (i: ClosedRange<Int>, j: ClosedRange<Int>, box: Box)) -> Box? {
            let c = b.i.flatMap { i in b.j.filter { bare[i][$0] }.map { (i, $0) } }
            guard let i0 = c.map(\.0).min(), let i1 = c.map(\.0).max(), let j0 = c.map(\.1).min(), let j1 = c.map(\.1).max() else { return nil }
            return Box(x0: xs[i0], y0: ys[j0], x1: xs[i1 + 1], y1: ys[j1 + 1])
        }
        while out.count < 12 {
            // The widest first: its ridge is the highest, so the rest run into its side.
            let next = boxes.compactMap { b in rest(b).map { (b, $0) } }.filter { $0.1.short >= 24 && $0.0.box.short >= 24 }
                .max { a, b in (a.0.box.short.rounded(), a.1.area.rounded(), a.0.box.area) < (b.0.box.short.rounded(), b.1.area.rounded(), b.0.box.area) }
            guard let (pick, _) = next else { break }
            var b = pick.box, up: Side?
            for m in placed where b.x0 < m.x1 - 1 && b.x1 > m.x0 + 1 && b.y0 < m.y1 - 1 && b.y1 > m.y0 + 1 {
                let (west, east, north, south) = (b.x0 < m.x0 - 1, b.x1 > m.x1 + 1, b.y0 < m.y0 - 1, b.y1 > m.y1 + 1)
                if north != south, !west || !east {
                    if south { b.y0 = max(b.y0, (m.y0 + m.y1) / 2) } else { b.y1 = min(b.y1, (m.y0 + m.y1) / 2) }
                    up = .east
                } else if west != east {
                    if east { b.x0 = max(b.x0, (m.x0 + m.x1) / 2) } else { b.x1 = min(b.x1, (m.x0 + m.x1) / 2) }
                    up = .north
                }
            }
            placed.append(b)
            out.append(made(b, up))
            for i in pick.i { for j in pick.j { bare[i][j] = false } }
        }
        return out
    }

    // MARK: Keeping up with the walls

    /// Where the sides of a roof go when the walls they lay on move: west, east, north, south of its middle, before rotation.
    /// Nil for a side with no walls on it, or with walls that no longer agree.
    private func followed(_ r: Shape, from before: Drawing) -> [Double?] {
        let c = r.center, x = Point(1, 0).rotated(by: r.rotation), y = Point(0, 1).rotated(by: r.rotation)
        var found: [[Double]] = [[], [], [], []]
        for w in before.shapes where w.kind == .wall && w.length > 0 {
            guard let now = self[w.id], now.length > 0 else { continue }
            for (p, q) in zip(before.outline(of: w), outline(of: now)) {
                let (u, v) = ((p - c).dot(x), (p - c).dot(y)), (nu, nv) = ((q - c).dot(x), (q - c).dot(y))
                if abs(v) < r.depth / 2 + 1 {
                    if abs(u + r.width / 2) < 0.05 { found[0].append(nu) }
                    if abs(u - r.width / 2) < 0.05 { found[1].append(nu) }
                }
                if abs(u) < r.width / 2 + 1 {
                    if abs(v + r.depth / 2) < 0.05 { found[2].append(nv) }
                    if abs(v - r.depth / 2) < 0.05 { found[3].append(nv) }
                }
            }
        }
        return found.map { v in v.isEmpty || v.max()! - v.min()! > 0.1 ? nil : v[0] }
    }

    /// Roofs that weren't changed themselves stay on the walls they were fitted to. `factor` is for a rescaled drawing.
    mutating func followWalls(from before: Drawing, scaled factor: Double? = nil) {
        for i in shapes.indices where shapes[i].kind == .roof && (factor != nil || !shapes[i].locked) {
            guard let was = before[shapes[i].id], was.isDrawable, factor != nil || was == shapes[i] else { continue }
            let now = shapes[i], c = was.center, x = Point(1, 0).rotated(by: was.rotation), y = Point(0, 1).rotated(by: was.rotation)
            let m = Point((now.center - c).dot(x), (now.center - c).dot(y)), s = followed(was, from: before)
            let (x0, x1) = (s[0] ?? m.x - now.width / 2, s[1] ?? m.x + now.width / 2), (y0, y1) = (s[2] ?? m.y - now.depth / 2, s[3] ?? m.y + now.depth / 2)
            guard s.contains(where: { $0 != nil }), x1 - x0 > 1, y1 - y0 > 1 else { continue }
            let middle = c + x * ((x0 + x1) / 2) + y * ((y0 + y1) / 2), half = Point((x1 - x0) / 2, (y1 - y0) / 2)
            let moved = middle - half
            guard !moved.isNear(now.a, 1e-6) || !(middle + half).isNear(now.b, 1e-6) else { continue }
            (shapes[i].a, shapes[i].b) = (moved, middle + half)
        }
    }
}
