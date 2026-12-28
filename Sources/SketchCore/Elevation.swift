import Foundation

/// One side of a wall, to be looked at straight on. `side` is 1 or -1 for the two sides, and `near` is how far along the wall to look,
/// from 0 to 1, since a long wall can pass several rooms.
public struct WallFace: Equatable {
    public var wall: UUID, side: Double, near: Double
    /// Set to look at a slope of a roof instead: the way it climbs. `wall` is then the roof, and `side` is 1 from outside.
    public var slope: Side?
    public init(_ wall: UUID, side: Double, near: Double = 0.5, slope: Side? = nil) { (self.wall, self.side, self.near, self.slope) = (wall, side, near, slope) }
}

/// An upright box on a wall: x to the viewer's right, y up from the floor.
public struct Box: Equatable {
    public var x0, y0, x1, y1: Double
    public init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { (self.x0, self.y0, self.x1, self.y1) = (min(x0, x1), min(y0, y1), max(x0, x1), max(y0, y1)) }
    public var width: Double { x1 - x0 }
    public var height: Double { y1 - y0 }
    public var middle: Double { (x0 + x1) / 2 }
    public var corners: [Point] { [Point(x0, y0), Point(x1, y0), Point(x1, y1), Point(x0, y1)] }
    public func moved(_ dx: Double, _ dy: Double) -> Box { Box(x0 + dx, y0 + dy, x1 + dx, y1 + dy) }
    public func contains(_ p: Point, slop: Double = 0) -> Bool { p.x >= x0 - slop && p.x <= x1 + slop && p.y >= y0 - slop && p.y <= y1 + slop }
}

/// A wall seen straight on, with everything that meets it. Walls that carry on in line with it come along.
public struct Elevation {
    public struct Level { public var name: String, x0, x1, top, low: Double }
    public var face: WallFace
    /// Outlines, already cut to the slope under an A-frame.
    public var outlines: [[Point]] = []
    public var openings: [(id: UUID, box: Box)] = []
    /// Floors, inside walls and stairs that meet it, and the walls and openings of other floors in line with it.
    public var levels: [Level] = []
    public var crossings: [Box] = []
    public var stairs: [[Point]] = []
    public var otherWalls: [Box] = []
    public var otherOpenings: [Box] = []
    /// Their outlines, and corners to line up with of windows here that aren't rectangles.
    public var otherPanes: [[Point]] = []
    private var corners: [(id: UUID, at: [Point])] = []
    /// The underside of the roof resting on it.
    public var roof: [Point] = []
    /// The ground outside, at its two ends.
    public var ground: (Point, Point)?
    /// Where it is level in front of the wall instead, from left to right.
    public var groundSteps: [(x0: Double, x1: Double, y: Double)] = []
    /// Under the peak of an A-frame.
    public var peak: Double?
    public var isOutside = false
    public var isSettled = false
    /// Such as "South side" or "Kitchen, north wall".
    public var title = ""
    public var width = 0.0
    public var height: Double { outlines.joined().map(\.y).max() ?? 0 }
    private var start = Point(0, 0), right = Point(1, 0)
    /// The slope, if it isn't a wall.
    private var on: (frame: RoofFrame, side: RoofFrame.Slope)?
    public var isSlope: Bool { on != nil }
    /// The walls themselves, from center to center of their corners.
    private var runs: [(wall: Shape, lo: Double, hi: Double)] = []

    /// How far along the wall a spot on the plan is.
    public func x(_ p: Point) -> Double { (p - start).dot(right) }

    init(face: WallFace) { self.face = face }
    mutating func look(from start: Point, right: Point, on: (frame: RoofFrame, side: RoofFrame.Slope)) { (self.start, self.right, self.on) = (start, right, on) }

    public init?(_ house: [Drawing], main: Int, floor i: Int, face: WallFace) {
        if face.slope != nil {
            guard let e = Elevation(house, floor: i, slope: face) else { return nil }
            self = e
            return
        }
        guard house.indices.contains(i), let first = house[i][face.wall], first.kind == .wall, first.length > 0 else { return nil }
        self.init(face: face)
        isSettled = first.settled
        let z = Solids.levels(house), level = z.levels[i]
        func frames(_ j: Int) -> [RoofFrame] {
            (0...j).flatMap { k in house[k].shapes.filter { $0.kind == .roof && $0.isDrawable && $0.roof == .aFrame }.map { RoofFrame($0, plate: z.levels[k]) } }
        }
        let met = house.indices.map { house[$0].meeting(frames($0), level: z.levels[$0]).filled }
        let d = met[i].raised(to: frames(i), level: level, under: Array(met[(i + 1)...]))
        // Along an A-frame the slope is the wall.
        guard d[face.wall] != nil else { return nil }

        let u = (first.b - first.a) * (1 / first.length), out = Point(-u.y, u.x) * face.side
        right = Point(out.y, -out.x)
        start = first.a
        func off(_ p: Point) -> Double { (p - first.a).dot(out) }
        // Everything that carries on in line.
        var run = [first], left = house[i].shapes.filter { $0.kind == .wall && $0.length > 0 && $0.id != first.id && abs(off($0.a)) < 0.5 && abs(off($0.b)) < 0.5 && d[$0.id] != nil }
        while let k = left.firstIndex(where: { w in run.contains { r in min(x(w.a), x(w.b)) <= max(x(r.a), x(r.b)) + 1 && max(x(w.a), x(w.b)) >= min(x(r.a), x(r.b)) - 1 } }) { run.append(left.remove(at: k)) }
        let ids = Set(run.map(\.id)), solid = d.shapes.filter { ids.contains($0.id) }
        let ends = solid.map { w in d.outline(of: w).map(x) }
        let lo = ends.joined().min()!
        start = first.a + right * lo
        width = ends.joined().max()! - lo
        runs = run.map { ($0, min(x($0.a), x($0.b)), max(x($0.a), x($0.b))) }.sorted { $0.lo < $1.lo }

        // One outline for as long as the top runs level.
        var parts: [(lo: Double, hi: Double, height: Double)] = []
        for (w, e) in zip(solid, ends).sorted(by: { $0.1.min()! < $1.1.min()! }) {
            let (a, b) = (e.min()! - lo, e.max()! - lo)
            if let last = parts.last, abs(last.height - w.height) < 0.01, a <= last.hi + 1 { parts[parts.count - 1].hi = max(last.hi, b) } else { parts.append((a, b, w.height)) }
        }
        let start = start, right = right
        func at(_ x: Double) -> Point { start + right * x }
        let over = frames(i).first { f in solid.contains { f.covers($0.center) } }
        for p in parts {
            let sheet = Sheet(points: [Point3(at(p.lo), level), Point3(at(p.hi), level), Point3(at(p.hi), level + p.height), Point3(at(p.lo), level + p.height)], edges: [true, true, true, true])
            if let cut = sheet.within(over?.underside ?? []) { outlines.append(cut.points.map { Point((Point($0.x, $0.y) - start).dot(right), $0.z - level) }) }
        }
        guard !outlines.isEmpty else { return nil }
        if let over, solid.contains(where: { over.end(of: $0) != nil }) { peak = x(over.center) }

        openings = house[i].shapes.filter { $0.isOpening && $0.host.map(ids.contains) ?? false }.map { o in (o.id, Box(x(o.a), o.lift, x(o.b), o.lift + o.height)) }
        corners = openings.compactMap { o in house[i][o.id].flatMap { $0.isOdd ? (o.id, outline(of: $0, in: o.box)) : nil } }

        // What stands on either side.
        let inner = Solids.rooms(house, floor: i), deep = (solid.map(\.thickness).max() ?? 0) / 2, reach = deep + 6, steps = (0...48).map { width * (Double($0) + 0.01) / 48.02 }
        for w in d.shapes where w.kind == .wall && w.length > 0 && !ids.contains(w.id) {
            guard let p = [w.a, w.b].min(by: { abs(off($0)) < abs(off($1)) }), abs(off(p)) < deep + 1, abs((w.b - w.a).dot(right)) < 0.9 * w.length else { continue }
            let c = x(p), half = w.thickness / 2
            // The walls at its own two ends are part of its outline.
            guard c - half > 1, c + half < width - 1 else { continue }
            crossings.append(Box(c - half, 0, c + half, min(w.height, top(at: c))))
        }
        for s in house[i].shapes where s.kind == .stairs && s.isDrawable && s.corners.contains(where: { abs(off($0)) < deep + 12 }) {
            let xs = s.corners.map(x), (a, b) = (x(s.path(0)), x(s.path(1)))
            guard xs.max()! > 0, xs.min()! < width else { continue }
            if abs(b - a) < 0.7 * (s.path(1) - s.path(0)).length { stairs.append(Box(xs.min()!, 0, xs.max()!, s.height).corners); continue }
            let n = s.risers
            stairs.append([Point(a, 0)] + (0..<(n - 1)).flatMap { k in
                let y = s.height * Double(k + 1) / Double(n)
                return [Point(a + (b - a) * Double(k) / Double(n - 1), y), Point(a + (b - a) * Double(k + 1) / Double(n - 1), y)]
            } + [Point(b, 0)])
        }
        for j in house.indices where j != i {
            let there = Solids.rooms(house, floor: j), lofts = house[j].shapes.filter { $0.kind == .loft }, y = z.levels[j] - level
            let on = steps.filter { t in [reach, -reach].contains { r in
                let p = at(t) + out * r
                return there.contains { $0.contains(p) } || lofts.contains { $0.contains(p, slop: 0) }
            } }
            // The floor below shows as this one's own slab.
            if j > i, let a = on.first, let b = on.last { levels.append(Level(name: "", x0: a < width * 0.03 ? 0 : a, x1: b > width * 0.97 ? width : b, top: y, low: y - z.slabs[j])) }
            for w in met[j].shapes where w.kind == .wall && w.length > 0 && abs(off(w.a)) < 12 && abs(off(w.b)) < 12 {
                let e = met[j].outline(of: w).map(x)
                guard e.max()! > 1, e.min()! < width - 1 else { continue }
                if !frames(j).contains(where: { $0.covers(w.center) }) { otherWalls.append(Box(e.min()!, y, e.max()!, y + w.height)) }
                for o in met[j].shapes where o.host == w.id {
                    let b = Box(x(o.a), y + o.lift, x(o.b), y + o.lift + o.height)
                    otherOpenings.append(b)
                    otherPanes.append(outline(of: o, in: b))
                }
            }
        }
        for j in house.indices where j >= i {
            for f in house[j].shapes.filter({ $0.kind == .roof && $0.isDrawable && $0.roof != .aFrame }).map({ RoofFrame($0, plate: z.levels[j] + house[j].storey) }) where f.covers(at(width / 2)) {
                let line = steps.map { t in Point(t, f.underside.indices.map { f.height($0, at(t), 0) }.min()! - level) }
                roof = line.indices.filter { k in k == 0 || k == line.count - 1 || abs(line[k - 1].y + line[k + 1].y - 2 * line[k].y) > 1e-6 }.map { line[$0] }
            }
        }

        // From the outside if there is nothing on this side of it.
        let mid = x(first.a + (first.b - first.a) * face.near), here = inner.first { $0.contains(at(mid) + out * reach) }, behind = inner.first { $0.contains(at(mid) - out * reach) }
        isOutside = here == nil
        let way = Self.compass(isOutside ? out : out * -1)
        title = isOutside ? (behind == nil && !inner.isEmpty || inner.isEmpty ? "Wall from the \(way)" : "\(way.capitalized) side") : "\(here!.name.isEmpty ? "Room" : here!.name), \(way) wall"
        if here == nil || behind == nil, let t = Solids.terrain(house, main: main) {
            let o = out * (here == nil ? deep : -deep), g = t.base, front = out * (here == nil ? deep + 1 : -deep - 1)
            ground = (Point(0, g.height(at(0) + o) - level), Point(width, g.height(at(width) + o) - level))
            var all: [(x0: Double, x1: Double, y: Double)] = []
            for pad in t.pads { for piece in pad.pieces {
                var (lo, hi) = (-Double.infinity, Double.infinity)
                for h in Solids.upright(piece) {
                    let c = h(Point3(at(0) + front, 0)), k = Point(h.n.x, h.n.y).dot(right)
                    if abs(k) < 1e-9 { if c > 0 { hi = -.infinity } } else if k > 0 { hi = min(hi, -c / k) } else { lo = max(lo, -c / k) }
                }
                if hi - lo > 0.1 { all.append((lo, hi, pad.z - level)) }
            } }
            for s in all.sorted(by: { $0.x0 < $1.x0 }) {
                if let last = groundSteps.last, abs(last.x1 - s.x0) < 0.1, last.y == s.y { groundSteps[groundSteps.count - 1].x1 = s.x1 } else { groundSteps.append(s) }
            }
        }
    }

    static func compass(_ d: Point) -> String {
        ["east", "southeast", "south", "southwest", "west", "northwest", "north", "northeast"][(Int((atan2(d.y, d.x) / (.pi / 4)).rounded()) + 8) % 8]
    }

    /// Where an opening on one of these walls is, seen from the front.
    public func box(of s: Shape) -> Box? {
        if let on {
            guard s.kind == .skylight, s.host == face.wall, s.up == on.side.up else { return nil }
            return seen(on.side.box(of: s))
        }
        guard let r = runs.first(where: { $0.wall.id == s.host }) else { return nil }
        let c = x(r.wall.a + (r.wall.b - r.wall.a) * (s.along / r.wall.length))
        return Box(c - s.span / 2, s.lift, c + s.span / 2, s.lift + s.height)
    }

    /// From the inside, left and right trade places.
    private func seen(_ b: Box) -> Box { face.side > 0 ? b : Box(width - b.x1, b.y0, width - b.x0, b.y1) }

    /// How high the wall is at a spot along it.
    public func top(at x: Double) -> Double {
        var top = 0.0
        for p in outlines {
            for (a, b) in zip(p, p.dropFirst() + p.prefix(1)) where min(a.x, b.x) <= x && x <= max(a.x, b.x) {
                let run = b.x - a.x
                top = max(top, abs(run) < 1e-9 ? max(a.y, b.y) : a.y + (b.y - a.y) * (x - a.x) / run)
            }
        }
        return top
    }

    private func surrounds(_ loop: [Point]) -> Bool {
        let b = Box(around: loop)
        return b.y0 > -0.01 && b.width > 0 && b.height > 0 && outlines.contains { p in
            // Outlines are convex, and run around from left to right along the bottom.
            let sides = zip(p, p.dropFirst() + p.prefix(1)).map { (from: $0, way: $1 - $0) }
            return loop.allSatisfy { c in sides.allSatisfy { s in s.way.cross(c - s.from) > -0.02 * max(1, s.way.length) } }
        }
    }
    /// The wall that could hold something with these corners, if they all lie inside the outline.
    func host(_ loop: [Point]) -> Shape? {
        let b = Box(around: loop)
        return surrounds(loop) ? runs.first { b.x0 > $0.lo - 0.01 && b.x1 < $0.hi + 0.01 }?.wall : nil
    }
    /// How far a window can go along its own wall.
    func reach(of s: Shape) -> (lo: Double, hi: Double)? { runs.first { $0.wall.id == s.host }.map { ($0.lo, $0.hi) } }
    /// Whether there is room for a box, or for a window that isn't one with its box there.
    public func holds(_ b: Box, _ s: Shape? = nil) -> Bool { on != nil ? surrounds(b.corners) : host(outline(of: s, in: b)) != nil }

    /// As close to `b` as fits, sliding along whatever is in the way. `from` is a place that is fine.
    public func fit(_ b: Box, from: Box, _ s: Shape? = nil) -> Box {
        func inside(_ b: Box) -> Box {
            func away(_ lo: Double, _ hi: Double) -> Double { max(0, lo - b.middle, b.middle - hi) }
            let runs: [(lo: Double, hi: Double)] = on != nil ? [(0, width)] : runs.map { ($0.lo, $0.hi) }
            guard let r = runs.min(by: { away($0.lo, $0.hi) < away($1.lo, $1.hi) }), b.width <= r.hi - r.lo else { return b }
            let dx = max(0, r.lo - b.x0) + min(0, r.hi - b.x1)
            return b.moved(dx, max(0, -b.y0) + min(0, height - b.y1))
        }
        let near = inside(b)
        return [near, inside(from.moved(near.x0 - from.x0, 0)), inside(from.moved(0, near.y0 - from.y0))].first { holds($0, s) } ?? from
    }

    /// Puts a door or window where a box is. It may cross to another wall in line with its own.
    public func put(_ id: UUID, at b: Box, in d: inout Drawing) {
        if let on {
            if holds(b) { d.update([id]) { on.side.put(&$0, seen(b), on: on.frame.shape) } }
            return
        }
        guard let s = d[id], let wall = host(outline(of: s, in: b)) else { return }
        d.place(id, on: wall, at: start + right * b.middle, box: b)
    }

    /// A new door or window. A click makes one of the usual size.
    public func opening(_ kind: Shape.Kind, _ b: Box, settled: Bool = false) -> Shape? {
        if let on {
            guard kind == .window, holds(b) else { return nil }
            var s = Shape(.skylight, Point(0, 0), Point(1, 1))
            s.settled = settled
            on.side.put(&s, seen(b), on: on.frame.shape)
            return s
        }
        guard let wall = host(b.corners) else { return nil }
        var s = Shape(kind, on: wall, along: (start + right * b.middle - wall.a).length)
        (s.span, s.height, s.lift, s.settled) = (b.width, b.height, b.y0, settled)
        return s
    }

    /// Lines to catch on: sides, middles and heights of everything else here.
    public func guides(except id: UUID?) -> (sides: [Double], middles: [Double], heights: [Double]) {
        let near = openings.filter { $0.id != id }.map(\.box) + otherOpenings
        let odd = corners.filter { $0.id != id }.flatMap(\.at)
        return (near.flatMap { [$0.x0, $0.x1] } + odd.map(\.x) + crossings.flatMap { [$0.x0, $0.x1] }, near.map(\.middle) + [peak ?? width / 2],
                near.flatMap { [$0.y0, $0.y1] } + odd.map(\.y) + levels.flatMap { [$0.low, $0.top] } + [0])
    }

    /// Every wall face around the same outside, or in the same room, in the order they come when moving on to the next.
    public static func neighbors(_ house: [Drawing], main: Int, floor i: Int, of face: WallFace) -> [WallFace] {
        guard let now = Elevation(house, main: main, floor: i, face: face) else { return [] }
        let rooms = Solids.rooms(house, floor: i), d = house[i], slopes = Solids.roofs(house, over: i).map(\.frame)
        // Around the slopes of one roof. An A-frame's are walls too, and come in turn with the rest.
        if let on = now.on, !on.frame.isAFrame {
            return order(on.frame.sides.map { s in
                let c = s.outline.reduce(Point(0, 0), +) * (1 / Double(s.outline.count))
                return (WallFace(face.wall, side: face.side, near: s.up == face.slope ? face.near : 0.5, slope: s.up), s.at(c))
            }, from: face)
        }
        func spot(_ w: Shape, _ side: Double, _ near: Double) -> Point {
            let u = (w.b - w.a) * (1 / w.length)
            return w.a + (w.b - w.a) * near + Point(-u.y, u.x) * (side * (w.thickness / 2 + 6))
        }
        /// The middle of the stretch of a wall that has the same place beside it.
        func stretch(_ w: Shape, _ side: Double, _ mine: Int?) -> Double? {
            let on = (0..<40).map { (Double($0) + 0.5) / 40 }.filter { place(spot(w, side, $0)) == mine && (mine != nil || rooms.isEmpty || place(spot(w, -side, $0)) != nil) }
            return on.isEmpty ? nil : on[on.count / 2]
        }
        func place(_ p: Point) -> Int? { rooms.firstIndex { $0.contains(p) } }
        let first = face.slope == nil ? d[face.wall] : nil
        let mine = first.map { place(spot($0, face.side, face.near)) }
            ?? now.on.flatMap { on in now.isOutside ? nil : probe(on.frame, on.side, house, floor: i, near: face.near).flatMap(place) }
        var found: [(face: WallFace, at: Point)] = [], seen: [[UUID]] = []
        for f in slopes where f.isAFrame {
            for s in f.sides {
                if f.shape.id == face.wall, s.up == face.slope { found.append((face, s.at(Point(s.width * face.near, 0)))); continue }
                let on = mine == nil ? [0.5] : (0..<40).map { (Double($0) + 0.5) / 40 }.filter { k in probe(f, s, house, floor: i, near: k).flatMap(place) == mine }
                guard !on.isEmpty else { continue }
                let near = on[on.count / 2]
                found.append((WallFace(f.shape.id, side: mine == nil ? 1 : -1, near: near, slope: s.up), s.at(Point(s.width * near, 0))))
            }
        }
        for w in [first].compactMap({ $0 }) + d.shapes.filter({ $0.kind == .wall && $0.length > 0 && $0.id != first?.id }) {
            for side in w.id == first?.id ? [face.side] : [1.0, -1] {
                guard let near = w.id == first?.id ? face.near : stretch(w, side, mine) else { continue }
                let f = WallFace(w.id, side: side, near: near)
                guard let e = f == face ? now : Elevation(house, main: main, floor: i, face: f) else { continue }
                // Walls in line are one view.
                let key = e.runs.map(\.wall.id).sorted { $0.uuidString < $1.uuidString }
                guard !seen.contains(key) || rooms.isEmpty else { continue }
                seen.append(key)
                found.append((f, w.a + (w.b - w.a) * near))
            }
        }
        return order(found, from: face)
    }

    private static func order(_ found: [(face: WallFace, at: Point)], from face: WallFace) -> [WallFace] {
        var c = Point(0, 0)
        for f in found { c = c + f.at * (1 / Double(found.count)) }
        // Walking around a house to the next corner, and turning to the right inside a room, both go clockwise on the page.
        func angle(_ p: Point) -> Double { atan2(p.y - c.y, p.x - c.x) }
        let order = found.sorted { angle($0.at) < angle($1.at) }.map(\.face)
        guard let k = order.firstIndex(of: face) else { return order }
        return Array(order[k...] + order[..<k])
    }

    /// The better side to look at a wall from: the outside, or for an inside wall the side a point is on.
    public static func face(_ w: Shape, _ house: [Drawing], floor i: Int, near p: Point?) -> WallFace {
        let u = (w.b - w.a) * (1 / w.length), n = Point(-u.y, u.x), rooms = Solids.rooms(house, floor: i), p = p ?? w.center
        let near = min(max((p - w.a).dot(u) / w.length, 0.01), 0.99), spot = w.a + (w.b - w.a) * near
        let open = [1.0, -1].filter { s in !rooms.contains { $0.contains(spot + n * (s * (w.thickness / 2 + 6))) } }
        return WallFace(w.id, side: open.count == 1 ? open[0] : (p - w.a).dot(n) >= 0 ? 1 : -1, near: near)
    }
}
