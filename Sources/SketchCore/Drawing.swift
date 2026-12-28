import Foundation

public enum Measure { case length, width, depth, thickness, drop, height, sill }

/// Everything on one floor.
public struct Drawing: Codable, Equatable {
    public var shapes: [Shape] = []
    public init() {}

    public subscript(id: UUID) -> Shape? { shapes.first { $0.id == id } }

    /// With `areas`, broken outlines are areas, which lie under everything else.
    public func hit(_ p: Point, slop: Double, areas: Bool = false) -> Shape? {
        func top(_ test: (Shape) -> Bool) -> Shape? { shapes.last { test($0) && $0.contains(p, slop: slop) } }
        let large: Set<Shape.Kind> = [.roof, .loft, .skylight]
        if let s = top({ $0.kind == .grade }) ?? top(\.isOpening) ?? top(\.isLinear) { return s }
        if let s = top({ !large.contains($0.kind) && !(areas && $0.isArea) }) ?? top({ $0.kind == .skylight }) { return s }
        // Only the lines of a roof, or nothing under it could be reached.
        for s in shapes.reversed() where s.kind == .roof && s.isDrawable {
            let l = roofLines(s)
            if (l.eaves + l.ridges).contains(where: { p.distance(toSegment: $0.0, $0.1) <= 2 * slop }) { return s }
        }
        if areas {
            for s in shapes.reversed() where s.isArea {
                let l = s.loop
                if zip(l, l.dropFirst() + l.prefix(1)).contains(where: { p.distance(toSegment: $0, $1) <= slop }) { return s }
            }
            if let s = area(at: p) { return s }
        }
        return top { $0.kind == .loft }
    }

    /// Adds the rest of any group that is partly in `ids`.
    public func withGroups(_ ids: Set<UUID>) -> Set<UUID> {
        let groups = Set(shapes.filter { ids.contains($0.id) }.compactMap(\.group))
        return ids.union(shapes.filter { $0.group.map(groups.contains) ?? false }.map(\.id))
    }

    /// Runs after every change: locked shapes stay put, and doors and windows stay in their walls.
    mutating func tidy(from before: Drawing, keepLocked: Bool = true) {
        let old = Dictionary(before.shapes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if keepLocked {
            for i in shapes.indices where shapes[i].locked && !shapes[i].isOpening && shapes[i].kind != .skylight {
                if let was = old[shapes[i].id], was.locked { shapes[i] = was }
            }
        }
        let walls = Dictionary(shapes.filter { $0.kind == .wall }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        shapes.removeAll { s in s.isOpening && s.host.flatMap { walls[$0] } == nil }
        for i in shapes.indices where shapes[i].isOpening {
            let w = walls[shapes[i].host!]!
            guard w.length > 0 else { continue }
            // `along` counts from the first end. If only that end moved, the opening itself shouldn't.
            if let was = old[w.id], !was.a.isNear(w.a), was.b.isNear(w.b) { shapes[i].along += w.length - was.length }
            shapes[i].span = min(shapes[i].span, w.length)
            let half = shapes[i].span / 2, u = (w.b - w.a) * (1 / w.length)
            shapes[i].along = min(max(shapes[i].along, half), w.length - half)
            shapes[i].a = w.a + u * (shapes[i].along - half)
            shapes[i].b = w.a + u * (shapes[i].along + half)
            shapes[i].thickness = w.thickness
        }
        if shapes.contains(where: { $0.kind == .roof }) { followWalls(from: before) }
    }

    public mutating func add(_ new: [Shape]) {
        shapes += new
        tidy(from: self)
    }

    /// Moves a door or window to a spot on a wall, with the size of a box seen from the front.
    mutating func place(_ id: UUID, on wall: Shape, at p: Point, box: Box) {
        guard let i = shapes.firstIndex(where: { $0.id == id }), shapes[i].isOpening else { return }
        // On a wall that runs the other way, a door still opens as it did.
        if let old = shapes[i].host.flatMap({ self[$0] }), (old.b - old.a).dot(wall.b - wall.a) < 0 {
            if shapes[i].kind == .door { shapes[i].swing ^= 3 } else { shapes[i].mirror() }
        }
        shapes[i].host = wall.id
        shapes[i].along = (p - wall.a).dot(wall.b - wall.a) / wall.length
        (shapes[i].span, shapes[i].height, shapes[i].lift) = (box.width, box.height, Swift.max(0, box.y0))
        tidy(from: self)
    }

    public mutating func delete(_ some: Set<UUID>) {
        let ids = withMarks(some)
        shapes.removeAll { ids.contains($0.id) }
        tidy(from: self)
    }

    /// Changes looks or grouping, not position.
    public mutating func update(_ ids: Set<UUID>, _ change: (inout Shape) -> Void) {
        for i in shapes.indices where ids.contains(shapes[i].id) { change(&shapes[i]) }
    }

    /// Copies with fresh identities; groups and doors point at the copies.
    public static func copies(of shapes: [Shape]) -> [Shape] {
        var ids: [UUID: UUID] = [:], groups: [UUID: UUID] = [:]
        for s in shapes {
            ids[s.id] = UUID()
            if let g = s.group, groups[g] == nil { groups[g] = UUID() }
        }
        return shapes.map { s in
            var c = s
            c.id = ids[s.id]!
            c.group = s.group.map { groups[$0]! }
            c.locked = false
            if let h = s.host {
                c.host = ids[h] ?? h
                if ids[h] == nil { c.along += s.span }
            }
            return c
        }
    }

    /// A line inside a group, such as a resistor's lead, isn't stretched by lines outside that group.
    private static func holds(_ s: Shape, against groups: Set<UUID>) -> Bool {
        s.kind == .line && s.group.map { !groups.contains($0) } ?? false
    }

    // MARK: Sizes

    /// Sets one exact size, which settles the shape. Rooms stay closed: walls joined to the moving end
    /// come along. Lines do the same with other lines. Walls and lines don't pull on each other.
    public mutating func set(_ dimension: Measure, of id: UUID, to value: Double) {
        guard value > 0 || dimension == .drop, let i = shapes.firstIndex(where: { $0.id == id }), !shapes[i].locked else { return }
        let before = self
        shapes[i].settled = true
        switch dimension {
        case .thickness: shapes[i].thickness = value
        case .drop, .sill: shapes[i].lift = value
        case .height: shapes[i].height = value
        case .width where shapes[i].isOpening || shapes[i].kind == .skylight:
            let old = shapes[i].span
            shapes[i].span = value
            widened(id, from: old)
        case .width: shapes[i].resize(width: value)
        case .depth: shapes[i].resize(depth: value)
        case .length:
            let s = shapes[i]
            guard s.length > 0 else { return }
            let delta = (s.b - s.a) * (value / s.length - 1)
            shapes[i].b = s.b + delta
            pushWalls(from: s, by: delta)
        }
        tidy(from: before)
    }

    /// Walls running the same way as the push stretch; walls at an angle to it slide over whole.
    private mutating func pushWalls(from origin: Shape, by delta: Point) {
        guard delta.length > 0 else { return }
        let before = shapes
        var slid: Set<UUID> = [origin.id]
        var queue: [(Point, Point)] = [(origin.b, origin.b)]
        while let (p, q) = queue.popLast() {
            for i in before.indices where before[i].kind == origin.kind && !slid.contains(before[i].id)
                && !Self.holds(before[i], against: Set([origin.group].compactMap { $0 })) {
                let w = before[i]
                let aMoves = w.a.distance(toSegment: p, q) < 0.001 && !w.a.isNear(origin.a)
                let bMoves = w.b.distance(toSegment: p, q) < 0.001 && !w.b.isNear(origin.a)
                guard aMoves || bMoves, w.length > 0 else { continue }
                let parallel = abs((w.b - w.a).cross(delta)) < 0.001 * w.length * delta.length
                let touchesAnchor = w.a.isNear(origin.a) || w.b.isNear(origin.a)
                if parallel || touchesAnchor {
                    if aMoves { shapes[i].a = w.a + delta }
                    if bMoves { shapes[i].b = w.b + delta }
                } else {
                    slid.insert(w.id)
                    shapes[i].a = w.a + delta
                    shapes[i].b = w.b + delta
                    queue.append((w.a, w.b))
                }
            }
        }
    }

    /// "This line is really 12 feet": scales every position. Wall thickness, heights and door widths are
    /// real-world sizes, not sketched ones, so they stay as they are.
    public mutating func rescale(by factor: Double, around anchor: Point) {
        guard factor > 0, factor.isFinite else { return }
        let before = self
        for i in shapes.indices { shapes[i].scale(factor, around: anchor) }
        tidy(from: self, keepLocked: false)
        followWalls(from: before, scaled: factor)
    }

    // MARK: Moving

    /// Moves shapes; ends of other walls that touch a moved wall follow, unless detached.
    /// A lone joined wall moves only sideways, so its neighbours stay straight.
    /// Doors and windows slide along their wall.
    public mutating func move(_ some: Set<UUID>, by raw: Point, detached: Bool = false) {
        let before = self, ids = withMarks(some)
        let moving = shapes.filter { ids.contains($0.id) && $0.isLinear }
        func follows(_ p: Point, _ kind: Shape.Kind) -> Bool {
            !detached && moving.contains { $0.kind == kind && p.distance(toSegment: $0.a, $0.b) < 0.001 }
        }
        let groups = Set(moving.compactMap(\.group))
        let others = shapes.indices.filter { shapes[$0].isLinear && !ids.contains(shapes[$0].id) && !Self.holds(shapes[$0], against: groups) }
        var delta = raw
        if ids.count == 1, let w = moving.first, w.length > 0,
           others.contains(where: { follows(shapes[$0].a, shapes[$0].kind) || follows(shapes[$0].b, shapes[$0].kind) }) {
            let along = (w.b - w.a) * (1 / w.length)
            delta = raw - along * raw.dot(along)
        }
        // Sliding sideways, a wall leaves behind any wall that carries on in line with it, instead of tilting it.
        let across = delta.length > 0 && !moving.isEmpty && moving.allSatisfy { abs((($0.b - $0.a)).dot(delta)) < 0.001 * $0.length * delta.length }
        func inLine(_ s: Shape) -> Bool { across && s.length > 0 && abs((s.b - s.a).dot(delta)) < 0.001 * s.length * delta.length }
        func goes(_ s: Shape, from p: Point, to far: Point) -> Bool {
            guard follows(p, s.kind) else { return false }
            guard across else { return true }
            if inLine(s) { return false }
            // Shortening this wall would open a gap at the corner of the one left behind, unless another fills it.
            let corner = others.map { before.shapes[$0] }.filter { $0.id != s.id && $0.kind == s.kind && ($0.a.isNear(p) || $0.b.isNear(p)) }
            return (far - p).dot(delta) <= 0 || !corner.contains(where: inLine)
                || corner.contains { (($0.a.isNear(p) ? $0.b : $0.a) - p).dot(delta) < -0.001 }
        }
        for i in others {
            let s = before.shapes[i]
            let (a, b) = (goes(s, from: s.a, to: s.b), goes(s, from: s.b, to: s.a))
            if a { shapes[i].a = shapes[i].a + delta }
            if b { shapes[i].b = shapes[i].b + delta }
        }
        for i in shapes.indices where ids.contains(shapes[i].id) {
            if shapes[i].kind == .loft { continue }  // it goes where its A-frame goes
            if !shapes[i].isOpening {
                shapes[i].translate(delta)
            } else if let h = shapes[i].host, !ids.contains(h), let w = before[h], w.length > 0 {
                shapes[i].along += raw.dot(w.b - w.a) / w.length
            }
        }
        tidy(from: before)
    }

    /// Drags one corner. Wall ends joined at that corner move together.
    public mutating func moveCorner(_ index: Int, of id: UUID, to p: Point) {
        guard let i = shapes.firstIndex(where: { $0.id == id }) else { return }
        let before = self, s = shapes[i]
        if s.isOpening {
            guard let w = s.host.flatMap({ before[$0] }), w.length > 0 else { return }
            let t = min(max((p - w.a).dot(w.b - w.a) / w.length, 0), w.length)
            let fixed = s.along + (index == 0 ? s.span / 2 : -s.span / 2)
            shapes[i].span = abs(t - fixed)
            shapes[i].along = (t + fixed) / 2
        } else if s.isLinear {
            let old = s.corners[index]
            for j in shapes.indices where shapes[j].kind == s.kind && !Self.holds(shapes[j], against: Set([s.group].compactMap { $0 })) {
                if shapes[j].a.isNear(old) { shapes[j].a = p }
                if shapes[j].b.isNear(old) { shapes[j].b = p }
            }
        } else if s.kind == .loft {
            // One end moves along the ridge.
            let ends = s.handles, u = (ends[1] - ends[0]) * (1 / s.loftLength), fixed = ends[1 - index], way = index == 0 ? -1.0 : 1
            let long = Swift.max(12, (p - fixed).dot(u) * way), c = fixed + u * (way * long / 2)
            let half = s.ridgeIsLevel ? Point(long / 2, s.depth / 2) : Point(s.width / 2, long / 2)
            (shapes[i].a, shapes[i].b) = (c - half, c + half)
            // A railing goes along.
            let rails = before.railings(of: s, end: index), by = shapes[i].handles[index] - ends[index]
            for j in shapes.indices where rails.contains(shapes[j].id) { shapes[j].translate(by) }
        } else {
            shapes[i].moveCorner(index, to: p)
        }
        tidy(from: before)
    }

    public mutating func rotate(_ some: Set<UUID>, by angle: Double, around c: Point) {
        let before = self, ids = withMarks(some)
        for i in shapes.indices where ids.contains(shapes[i].id) && !shapes[i].isOpening && shapes[i].kind != .loft && shapes[i].kind != .skylight { shapes[i].rotate(by: angle, around: c) }
        tidy(from: before)
    }

    /// Bounding box of some shapes.
    public func bounds(of ids: Set<UUID>) -> (min: Point, max: Point)? {
        let c = shapes.filter { ids.contains($0.id) }.flatMap(\.corners)
        guard let f = c.first else { return nil }
        return c.reduce((f, f)) { (Point(Swift.min($0.0.x, $1.x), Swift.min($0.0.y, $1.y)), Point(Swift.max($0.1.x, $1.x), Swift.max($0.1.y, $1.y))) }
    }

    /// How far a wall runs past each end to fill the corner where it meets another wall. Zero at a free end.
    public func extensions(of w: Shape) -> (a: Double, b: Double) {
        guard w.kind == .wall, w.length > 0 else { return (0, 0) }
        let u = (w.b - w.a) * (1 / w.length)
        func extra(_ p: Point) -> Double {
            shapes.filter {
                $0.kind == .wall && $0.id != w.id && $0.length > 0 && p.distance(toSegment: $0.a, $0.b) < 0.001
                    && abs(($0.b - $0.a).cross(u)) > 0.01 * $0.length
            }.map { $0.thickness / 2 }.max() ?? 0
        }
        return (extra(w.a), extra(w.b))
    }

    /// Outline of a wall, extended at joined ends so corners fill in. Free ends stay exact.
    public func outline(of w: Shape) -> [Point] {
        guard w.kind == .wall, w.length > 0 else { return w.corners }
        let u = (w.b - w.a) * (1 / w.length), n = Point(-u.y, u.x) * (w.thickness / 2), e = extensions(of: w)
        let a = w.a - u * e.a, b = w.b + u * e.b
        return [a + n, b + n, b - n, a - n]
    }

    /// Clear length between the walls at a wall's ends, or nil if both ends are free.
    public func insideLength(of w: Shape) -> Double? {
        let e = extensions(of: w), inside = w.length - e.a - e.b
        return e.a + e.b > 0 && inside > 0 ? inside : nil
    }

    /// The real faces and corners of walls, for measuring between them.
    public var wallFaces: (edges: [(Point, Point)], corners: [Point]) {
        let walls = shapes.filter { $0.kind == .wall && $0.length > 0 }, outlines = walls.map(outline)
        let sides = outlines.map { [($0[0], $0[1]), ($0[2], $0[3])] }
        var corners = outlines.flatMap { $0 }
        for i in walls.indices {
            for j in walls.indices where j > i {
                let (v, w) = (walls[i], walls[j]), d = v.b - v.a, e = w.b - w.a, det = d.cross(e)
                let touching = [v.a, v.b].contains { $0.distance(toSegment: w.a, w.b) < 0.001 }
                    || [w.a, w.b].contains { $0.distance(toSegment: v.a, v.b) < 0.001 }
                guard touching, abs(det) > 0.01 * d.length * e.length else { continue }
                for (p, _) in sides[i] { for (q, _) in sides[j] { corners.append(p + d * ((q - p).cross(e) / det)) } }
            }
        }
        return (sides.flatMap { $0 }, corners)
    }

    /// Everything that gets drawn, including wall thickness and door swings.
    public var extent: (min: Point, max: Point)? {
        let c = shapes.flatMap { s -> [Point] in
            if s.kind == .wall { return outline(of: s) }
            if s.kind == .roof, s.isDrawable { return s.eaves }
            guard s.kind == .door, s.length > 0 else { return s.corners }
            let n = Point(s.a.y - s.b.y, s.b.x - s.a.x) * (s.swing & 2 == 0 ? 1 : -1) * (s.isGarage ? s.height / s.length : 1)
            return [s.a, s.b, s.a + n, s.b + n]
        }
        guard let f = c.first else { return nil }
        return c.reduce((f, f)) { (Point(Swift.min($0.0.x, $1.x), Swift.min($0.0.y, $1.y)), Point(Swift.max($0.1.x, $1.x), Swift.max($0.1.y, $1.y))) }
    }
}
