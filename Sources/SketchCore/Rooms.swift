import Foundation

public enum Side: String, CaseIterable {
    case north, east, south, west
    /// Up the page is north.
    public var out: Point {
        switch self {
        case .north: Point(0, -1)
        case .south: Point(0, 1)
        case .west: Point(-1, 0)
        case .east: Point(1, 0)
        }
    }
    /// The way the side itself runs: always west to east, or north to south.
    public var along: Point { self == .north || self == .south ? Point(1, 0) : Point(0, 1) }
}

/// A space closed in by walls. Rooms aren't stored: they are worked out from the walls, so they are right after any change.
public struct Room {
    /// Corners of the clear floor, between the faces of the walls.
    public var inside: [Point]
    /// Corners along the middle of the walls.
    var middle: [Point]
    public var name = ""
    public var min: Point { inside.reduce(inside[0]) { Point(Swift.min($0.x, $1.x), Swift.min($0.y, $1.y)) } }
    public var max: Point { inside.reduce(inside[0]) { Point(Swift.max($0.x, $1.x), Swift.max($0.y, $1.y)) } }
    public var width: Double { max.x - min.x }
    public var depth: Double { max.y - min.y }
    public var area: Double { abs(Self.area(inside)) }
    public var isBox: Bool { abs(area - width * depth) < 1 }

    static func area(_ p: [Point]) -> Double {
        zip(p, p.dropFirst() + p.prefix(1)).reduce(0) { $0 + ($1.0 - p[0]).cross($1.1 - p[0]) } / 2
    }

    /// Whether the room, out to the middle of its walls, holds a point.
    public func contains(_ p: Point) -> Bool { Shape(polygon: middle).contains(p, slop: 0) }
}

extension Drawing {
    /// Every closed space, named by the words written in it.
    public var rooms: [Room] {
        var found = loops().compactMap { loop in
            Room.area(loop.map(\.p)) > 1 ? Self.inset(loop).map { Room(inside: $0, middle: loop.map(\.p)) } : nil
        }.filter { Room.area($0.inside) > 1 }
        // An area inside a room keeps its words to itself.
        let spaces = found.map(Space.init) + areaShapes.map(Space.init)
        let words = shapes.filter { $0.kind == .text }.map { ($0, Space.named(by: $0.center, spaces)) }
        for i in found.indices {
            found[i].name = words.filter { $0.1.contains(i) }.map(\.0).map { $0.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " / ")
        }
        return found.sorted { ($0.min.y.rounded(), $0.min.x) < ($1.min.y.rounded(), $1.min.x) }
    }

    /// Outlines of everything the walls close in, out to the outside of the walls.
    var footprints: [[Point]] {
        // The loop around the outside runs the other way, so moving it "in" moves it out.
        loops().filter { Room.area($0.map(\.p)) < -1 }.compactMap(Self.inset).map { $0.reversed() }
    }

    /// Every way around the walls, turning as tightly as possible: once around each room, and once around the outside.
    private func loops() -> [[(p: Point, thickness: Double)]] {
        let walls = shapes.filter { $0.kind == .wall && $0.length > 0 }
        var nodes: [Point] = [], next: [[Int: Double]] = []
        func node(_ p: Point) -> Int {
            if let i = nodes.firstIndex(where: { $0.isNear(p, 0.01) }) { return i }
            nodes.append(p)
            next.append([:])
            return nodes.count - 1
        }
        // Cut walls wherever another one meets or crosses them.
        for w in walls {
            let d = w.b - w.a
            var cuts = [0.0, 1.0]
            for v in walls where v.id != w.id {
                for p in [v.a, v.b] where p.distance(toSegment: w.a, w.b) < 0.01 { cuts.append((p - w.a).dot(d) / d.dot(d)) }
                let e = v.b - v.a, det = d.cross(e)
                guard abs(det) > 1e-6 * d.length * e.length else { continue }
                let t = (v.a - w.a).cross(e) / det, s = (v.a - w.a).cross(d) / det
                if t > 0, t < 1, s > 0, s < 1 { cuts.append(t) }
            }
            let ids = cuts.sorted().map { node(w.a + d * Swift.min(1, Swift.max(0, $0))) }
            for (i, j) in zip(ids, ids.dropFirst()) where i != j {
                next[i][j] = w.thickness
                next[j][i] = w.thickness
            }
        }
        // Walls that lead nowhere don't close anything in.
        while let i = next.firstIndex(where: { $0.count == 1 }) {
            next[next[i].keys.first!][i] = nil
            next[i] = [:]
        }
        let turns = next.indices.map { i in
            next[i].keys.sorted { atan2(nodes[$0].y - nodes[i].y, nodes[$0].x - nodes[i].x) < atan2(nodes[$1].y - nodes[i].y, nodes[$1].x - nodes[i].x) }
        }
        var seen: Set<[Int]> = [], found: [[(p: Point, thickness: Double)]] = []
        for i in next.indices {
            for j in turns[i] where !seen.contains([i, j]) {
                var loop: [(p: Point, thickness: Double)] = [], (a, b) = (i, j)
                while seen.insert([a, b]).inserted {
                    loop.append((nodes[a], next[a][b]!))
                    let around = turns[b], k = around.firstIndex(of: a)!
                    (a, b) = (b, around[(k + around.count - 1) % around.count])
                }
                found.append(loop)
            }
        }
        return found
    }

    /// Moves every side in by half its wall.
    private static func inset(_ loop: [(p: Point, thickness: Double)]) -> [Point]? {
        var sides: [(a: Point, b: Point)] = []
        for (i, s) in loop.enumerated() {
            let q = loop[(i + 1) % loop.count].p, u = (q - s.p) * (1 / (q - s.p).length), n = Point(-u.y, u.x) * (s.thickness / 2)
            sides.append((s.p + n, q + n))
        }
        var corners: [Point] = []
        for i in sides.indices {
            let s = sides[(i + sides.count - 1) % sides.count], t = sides[i], d = s.b - s.a, e = t.b - t.a, det = d.cross(e)
            if abs(det) > 1e-6 * d.length * e.length {
                corners.append(s.a + d * ((t.a - s.a).cross(e) / det))
            } else if !s.b.isNear(t.a, 0.01) {
                corners += [s.b, t.a]  // a thick wall carrying on as a thin one
            }
        }
        return corners.count > 2 ? corners : nil
    }

    /// The wall on one side of a room: its inside face, and how far that runs. If a side has steps, the outermost part.
    public func face(_ side: Side, of room: Room) -> (at: Double, from: Double, to: Double)? {
        let sides = zip(room.inside, room.inside.dropFirst() + room.inside.prefix(1)).filter { a, b in
            let d = b - a
            return d.length > 0.01 && Point(d.y, -d.x).dot(side.out) > 0.999 * d.length
        }
        guard let far = sides.map({ $0.0.dot(side.out) }).max() else { return nil }
        let run = sides.filter { $0.0.dot(side.out) > far - 0.01 }.flatMap { [$0.0.dot(side.along), $0.1.dot(side.along)] }
        return (far * side.out.dot(Point(1, 1)), run.min()!, run.max()!)
    }

    /// Walls whose face on the room's side lies at `at`, and that run past part of `from`...`to`.
    public func walls(_ side: Side, at: Double, from: Double, to: Double) -> [Shape] {
        let sign = side.out.dot(Point(1, 1)), across = Point(abs(side.out.x), abs(side.out.y))
        return shapes.filter { w in
            guard w.kind == .wall, w.length > 0, abs((w.b - w.a).cross(side.along)) < 0.001 * w.length else { return false }
            let (p, q) = (w.a.dot(side.along), w.b.dot(side.along))
            return abs(w.a.dot(across) - sign * w.thickness / 2 - at) < 0.01 && Swift.max(p, q) > from + 0.01 && Swift.min(p, q) < to - 0.01
        }
    }

    // MARK: Making rooms

    public struct Refusal: LocalizedError {
        public var errorDescription: String?
        public init(_ why: String) { errorDescription = why }
    }

    /// Where the inside corner of a new room goes, to share the wall on one side of `room`.
    public func corner(beside room: Room, _ side: Side, align: Double, shift: Double, width: Double, depth: Double) throws -> Point {
        guard let f = face(side, of: room), let wall = walls(side, at: f.at, from: f.from, to: f.to).first else {
            throw Refusal("the \(side.rawValue) side of \(room.name) isn't a straight wall")
        }
        let size = side.along.x > 0 ? width : depth
        let along = f.from + (f.to - f.from - size) * align + shift
        let edge = f.at + side.out.dot(Point(1, 1)) * wall.thickness
        switch side {
        case .north: return Point(along, edge - depth)
        case .south: return Point(along, edge)
        case .west: return Point(edge - width, along)
        case .east: return Point(edge, along)
        }
    }

    /// Walls around a clear space of exactly this size. A wall that is already there is shared, not doubled.
    public mutating func addRoom(at p: Point, width: Double, depth: Double, thickness: Double) throws {
        let q = p + Point(width, depth), c = (p + q) * 0.5
        let crossed = shapes.contains { $0.kind == .wall && Self.passes($0.a, $0.b, through: p, q) }
        if crossed || rooms.contains(where: { $0.contains(c) }) { throw Refusal("it would overlap what is already there") }

        let reach = [Side.north: (p.y, p.x, q.x), .south: (q.y, p.x, q.x), .west: (p.x, p.y, q.y), .east: (q.x, p.y, q.y)]
        var line: [Side: (at: Double, thickness: Double, there: [Shape])] = [:]
        for (side, r) in reach {
            let there = walls(side, at: r.0, from: r.1, to: r.2), t = there.first?.thickness ?? thickness
            line[side] = (r.0 + side.out.dot(Point(1, 1)) * t / 2, t, there)
        }
        var new: [Shape] = []
        for side in Side.allCases {
            let l = line[side]!, level = side.along.x > 0
            let (from, to) = level ? (line[.west]!.at, line[.east]!.at) : (line[.north]!.at, line[.south]!.at)
            var open = [(from, to)]
            for w in l.there {
                let ends = [w.a.dot(side.along), w.b.dot(side.along)].sorted()
                open = open.flatMap { [($0.0, Swift.min($0.1, ends[0])), (Swift.max($0.0, ends[1]), $0.1)] }.filter { $0.1 - $0.0 > 0.01 }
            }
            for (a, b) in open {
                var w = Shape(.wall, level ? Point(a, l.at) : Point(l.at, a), level ? Point(b, l.at) : Point(l.at, b))
                w.thickness = l.thickness
                new.append(w)
            }
        }
        add(new)
    }

    /// Whether a line runs through the open middle of a box, not only along its edge.
    private static func passes(_ a: Point, _ b: Point, through p: Point, _ q: Point) -> Bool {
        let d = b - a
        var (lo, hi) = (0.0, 1.0)
        for (from, step, low, high) in [(a.x, d.x, p.x + 0.01, q.x - 0.01), (a.y, d.y, p.y + 0.01, q.y - 0.01)] {
            if abs(step) < 1e-9 {
                if from <= low || from >= high { return false }
            } else {
                let t = [(low - from) / step, (high - from) / step].sorted()
                (lo, hi) = (Swift.max(lo, t[0]), Swift.min(hi, t[1]))
            }
        }
        return lo < hi
    }

    // MARK: Changing rooms

    /// Puts a door or window in one side of a room. `near` is its distance from the west or north corner, inside; nil centers it,
    /// on the part shared with `other` if that is given.
    @discardableResult
    public mutating func addOpening(_ kind: Shape.Kind, in room: Room, _ side: Side, to other: Room? = nil, near: Double? = nil, width: Double, height: Double? = nil, sill: Double? = nil,
                                    hingeAtEnd: Bool = false, opensOut: Bool = false) throws -> Shape {
        guard let f = face(side, of: room) else { throw Refusal("\(room.name) has no straight \(side.rawValue) wall") }
        var (from, to) = (f.from, f.to)
        if let other {
            let opposite: Side = side == .north ? .south : side == .south ? .north : side == .east ? .west : .east
            guard let g = face(opposite, of: other), abs(g.at - f.at) < 24, Swift.min(to, g.to) - Swift.max(from, g.from) > 0.01 else {
                throw Refusal("\(other.name) isn't on the \(side.rawValue) side of \(room.name)")
            }
            (from, to) = (Swift.max(from, g.from), Swift.min(to, g.to))
        }
        let start = near.map { f.from + $0 } ?? (from + to - width) / 2, end = start + width
        guard start >= from - 0.01, end <= to + 0.01 else { throw Refusal("a \(Int(width))\" \(kind.rawValue) doesn't fit there") }
        guard let wall = walls(side, at: f.at, from: start, to: end).first(where: {
            let ends = [$0.a.dot(side.along), $0.b.dot(side.along)].sorted()
            return ends[0] <= start + 0.01 && ends[1] >= end - 0.01
        }) else { throw Refusal("the wall there is in two pieces that meet behind the \(kind.rawValue); put it to one side") }
        let forward = (wall.b - wall.a).dot(side.along) > 0, first = wall.a.dot(side.along)
        var s = Shape(kind, on: wall, along: abs((start + end) / 2 - first))
        s.span = width
        if let height { s.height = height }
        if let sill { s.lift = sill }
        for o in shapes where o.host == wall.id && abs(o.along - s.along) < (o.span + width) / 2 - 0.01 && o.lift < s.lift + s.height - 0.01 && s.lift < o.lift + o.height - 0.01 {
            throw Refusal("there is already a \(o.kind.rawValue) there")
        }
        for w in shapes where w.kind == .wall && w.id != wall.id {
            for p in [w.a, w.b] where p.distance(toSegment: wall.a, wall.b) < 0.01 {
                if abs(abs(p.dot(side.along) - first) - s.along) < (width + w.thickness) / 2 - 0.01, abs((w.b - w.a).cross(side.along)) > 0.01 * w.length {
                    throw Refusal("another wall meets it there")
                }
            }
        }
        if kind == .door {
            if hingeAtEnd == forward { s.swing |= 1 }
            // A door opens to the left of its wall's direction, as numbered here, unless bit 1 is set.
            let d = wall.b - wall.a, normal = Point(-d.y, d.x)
            if (normal.dot(side.out) > 0) != opensOut { s.swing |= 2 }
        }
        add([s])
        return self[s.id]!
    }

    /// Slides one side of a room outward, or inward if `by` is negative. The room beyond it gives or gains the space.
    public mutating func moveWall(_ side: Side, of room: Room, by distance: Double) throws {
        guard let f = face(side, of: room) else { throw Refusal("\(room.name) has no straight \(side.rawValue) wall") }
        let ids = Set(walls(side, at: f.at, from: f.from, to: f.to).map(\.id)), before = self, was = rooms
        guard !ids.isEmpty else { throw Refusal("\(room.name) has no straight \(side.rawValue) wall") }
        if shapes.contains(where: { ids.contains($0.id) && $0.locked }) { throw Refusal("that wall is locked") }
        move(ids, by: side.out * distance)
        // Pushed past another wall, rooms vanish or fold over.
        let sideways = shapes.contains { w in
            guard w.kind == .wall, let old = before[w.id] else { return false }
            return (w.b - w.a).dot(old.b - old.a) <= 0 || abs((w.b - w.a).cross(old.b - old.a)) > 0.001 * w.length * old.length
        }
        for o in before.shapes where o.isOpening && !ids.contains(o.host!) {
            if let new = self[o.id], !new.center.isNear(o.center, 0.01) || abs(new.span - o.span) > 0.01 {
                self = before
                throw Refusal("a \(o.kind.rawValue) in the next wall is in the way")
            }
        }
        if sideways || rooms.count != was.count || rooms.contains(where: { Swift.min($0.width, $0.depth) < 6 }) {
            self = before
            throw Refusal("the \(side.rawValue) wall of \(room.name) can't move that far without breaking a room")
        }
    }
}
