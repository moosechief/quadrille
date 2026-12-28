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
    /// Where the ground is cut open.
    public var isEarth = false
    /// Where other things keep the sun off it. See `Light.shadows`.
    public var shadows: [[Point3]] = []
    /// How squarely the sun strikes it, 0 to 1, leaving shadows out.
    public var sunlight = 0.0
    /// Lit by a real sun, which can leave both walls in view dark.
    public var isDaylit = false
    var normal = Point3(0, 0, 1)
    /// Set for the broken outline of an area, which only draws its edges.
    public var mark: Mark?
    /// Set for words lying on a floor, which show as far as this piece reaches.
    public var name: FlatName?
    /// Drawn on a surface, not one itself.
    public var isInk: Bool { mark != nil || name != nil }
    public struct Mark { public var loop: [Point3]; public var style: LineStyle }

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
    var blocks: [Block] = []
    /// The ground around a basement, which keeps out the real sun even where it is cut away.
    private(set) var earthBlocks: [Block] = []
    private var terrain = Terrain(), cellars: [(planes: [Half], low: Double)] = [], away: [[Half]] = []
    /// Roofs stand apart, because they can be hidden and still keep the sun out.
    private(set) var roofBlocks: [Block] = []
    /// How high each floor shown is, and its plan with any A-frame closing the sides.
    private(set) var bases: [Double] = []
    private(set) var closed: [Drawing] = []
    /// Planes that cut off whatever is being added, and the way the wall being cut runs.
    private var trims: [Half] = [], trimAlong = Point(1, 0), trimmed = UUID()
    /// The shapes of windows being cut out of a wall, as the planes around convex pieces of them.
    private var voids: [[Half]] = []
    /// Toward the sun, turned the same way as the faces.
    private(set) var sun = Light.sun
    private let turn: Int
    /// The box around everything that was added, seen or not, before turning.
    private var built: (lo: Point3, hi: Point3)?
    private(set) var frame = Frame()

    /// The part of the projection a picture should show.
    public struct Frame: Equatable {
        public var center = Point(0, 0), half = Point(0, 0)
    }
    public struct Scene {
        public var faces: [Face] = [], frame = Frame()
        public init() {}
    }


    /// `corner` 0...3 picks which corner of the drawing is nearest. Floors stack, lowest first.
    /// `only` shows a single floor of the house.
    /// Without `light`, the sun follows the viewer. With it, the sun is real, and gets indoors only through openings.
    public static func picture(of house: [Drawing], only: Int? = nil, corner: Int, light: Daylight? = nil, roof: RoofView = .off, areas: Bool = true, main: Int = 0, ground: GroundView = .cutaway) -> [Face] {
        sorted(standing(house, only: only, corner: corner, light: light, roof: roof, areas: areas, main: main, ground: ground).faces)
    }

    /// The same with what goes around it: how to frame it, and the names of rooms and areas lying on their floors.
    public static func scene(of house: [Drawing], only: Int? = nil, corner: Int, light: Daylight? = nil, roof: RoofView = .off, areas: Bool = true, names: Bool = true, main: Int = 0, ground: GroundView = .cutaway) -> Scene {
        let s = standing(house, only: only, corner: corner, light: light, roof: roof, areas: areas, names: names, main: main, ground: ground)
        var out = Scene()
        (out.faces, out.frame) = (sorted(s.faces), s.frame)
        return out
    }

    /// The way a direction on the page points in the 3/4 view from a corner.
    public static func onScreen(_ way: Point, corner: Int) -> Point { Face.project(Solids(turn: ((corner % 4) + 4) % 4).spin(Point3(way, 0))) }

    /// `main` is the floor the ground is measured from. Those below it are basements.
    static func standing(_ house: [Drawing], only: Int? = nil, corner: Int, light: Daylight? = nil, roof view: RoofView = .off, areas: Bool = true, names: Bool = false, main: Int = 0, ground groundView: GroundView = .cutaway) -> Solids {
        var s = Solids(turn: ((corner % 4) + 4) % 4)
        if let light { s.sun = s.spin(light.sun) }
        let shown = only.map { $0...$0 } ?? 0...max(0, house.count - 1)
        guard house.indices.contains(shown.lowerBound) else { return s }

        // How high each floor is, and the slab under it, from the lowest one shown.
        var (levels, slabs) = Self.levels(house)
        levels = levels.map { $0 - levels[shown.lowerBound] }

        let roofs = house.indices.map { i in
            house[i].shapes.filter { $0.kind == .roof && $0.isDrawable }.map { RoofFrame($0, plate: levels[i] + ($0.roof == .aFrame ? 0 : house[i].storey)) }
        }
        func frames(_ i: Int) -> [RoofFrame] { roofs[...i].joined().filter(\.isAFrame) }
        let met = house.indices.map { house[$0].meeting(frames($0), level: levels[$0]) }

        let skylights = Dictionary(grouping: house.flatMap(\.shapes).filter { $0.kind == .skylight && $0.host != nil }) { $0.host! }
        var landscape: [Shape] = [], floors: [Slab] = [], decks: [Slab] = []
        // By itself, a floor with others under it just stands on something flat.
        let real = shown.lowerBound == 0 && house.indices.contains(main) && (main > 0 || house[main].hasGround)
        if real { s.terrain = Self.terrain(house[main], level: levels[main], slab: slabs[main]) }
        var upper: Set<UUID> = [], ceiling = 0.0, wallIDs: Set<UUID> = []
        for i in shown {
            let d = met[i].filled.raised(to: frames(i), level: levels[i], under: met[(i + 1)...].map(\.filled)), base = levels[i]
            wallIDs.formUnion(d.shapes.filter { $0.kind == .wall }.map(\.id))
            var outlines: [[Point]] = []
            for l in house[i].shapes where l.kind == .loft && l.isDrawable {
                guard let f = frames(i).first(where: { $0.shape.id == l.host }) else { outlines.append(l.corners); continue }
                let e = met[i].filled.reach(l, f).edge, t = (l.ridgeIsLevel ? l.depth : l.width) / 2 + f.over.t
                outlines.append([f.at(e.0, -t), f.at(e.1, -t), f.at(e.1, t), f.at(e.0, t)])
            }
            outlines = outlines.map { Room.area($0) > 0 ? $0 : $0.reversed() }
            outlines += met[i].closed.footprints.filter { loop in
                let c = loop.reduce(Point(0, 0), +) * (1 / Double(loop.count))
                return !outlines.contains { Shape(polygon: $0).contains(c, slop: 0) }
            }
            for f in roofs[i] where f.isAFrame && !outlines.contains(where: { Shape(polygon: $0).contains(f.center, slop: 0) }) {
                outlines.append(f.box(f.half.s, f.half.t + f.over.t))
            }
            let stairs = i > 0 ? house[i - 1].shapes.filter { $0.kind == .stairs && $0.isDrawable } : []
            s.addFloor(outlines, thickness: slabs[i], openings: stairs, at: base)
            floors += outlines.map { Slab(loop: $0, top: base, low: base - slabs[i]) }
            if real, i == 0 { for o in outlines { s.addFoundation(o, under: base - slabs[i], s.terrain) } }
            for a in areas ? house[i].areaShapes : [] {
                if a.style == .dotted { landscape.append(a); continue }
                let loop = a.loop, sides = loop + zip(loop, loop.dropFirst() + loop.prefix(1)).map { ($0 + $1) * 0.5 }
                // Past the walls it brings its own floor.
                if !outlines.contains(where: { o in sides.allSatisfy { Shape(polygon: o).contains($0, slop: 0.01) } }) {
                    s.addFloor([loop], thickness: slabs[i], openings: stairs, at: base, round: a.kind == .ellipse)
                    decks.append(Slab(loop: loop, top: base, low: base - slabs[i]))
                    if real, i == 0 { s.addFoundation(loop, under: base - slabs[i], s.terrain, round: a.kind == .ellipse) }
                }
                s.mark(a, on: Grade(z: base))
            }
            s.bases.append(base)
            s.closed.append(met[i].closed)
            s.add(d, at: base, under: frames(i), areas: areas)
            if light != nil {
                // A ceiling nobody sees, too thin to shade the tops of the walls it rests on. An A-frame is its own ceiling.
                let top = base + house[i].storey
                let lit = roofs[i].filter { !$0.isAFrame }.flatMap { f in skylights[f.shape.id] ?? [] }
                // A room under a skylight is open to the roof.
                let open = lit.isEmpty ? [] : met[i].closed.rooms.filter { r in lit.contains { s in (s.corners + [s.center]).contains(where: r.contains) } }
                    .map { Room.area($0.inside) > 0 ? $0.inside : $0.inside.reversed() }.flatMap { loop in Self.convexPieces(loop).map { $0.map { loop[$0] } } }
                let rooms = outlines.filter { loop in !frames(i).contains { f in Shape(polygon: loop).contains(f.center, slop: 0) || f.covers(loop.reduce(Point(0, 0), +) * (1 / Double(loop.count))) } }
                for loop in rooms {
                    let whole = convexPieces(loop).map { $0.map { loop[$0] } }
                    for p in open.reduce(whole, { all, h in all.flatMap { Self.cut(h, from: $0) } }) { s.block(p, top, top + 0.005) }
                }
                if i == shown.upperBound {
                    ceiling = top
                    upper = Set(d.shapes.filter { t in t.kind == .stairs && rooms.contains { Shape(polygon: $0).contains(t.center, slop: 0) } }.map(\.id))
                }
            }
        }
        let above = shown.flatMap { i in roofs[i] } + (shown.lowerBound > 0 ? frames(shown.lowerBound - 1) : [])
        // The upper floors a lower wing's roof runs up against. An A-frame goes right over them.
        let upstairs = shown.flatMap { i in
            roofs[i].map { r in r.isAFrame ? [] : house.indices.filter { $0 > i && $0 <= shown.upperBound }.flatMap { j in
                met[j].closed.footprints.flatMap { loop in convexPieces(loop).map { $0.map { loop[$0] } } }
            } }
        } + Array(repeating: [], count: above.count)
        s.addRoofs(above, beside: upstairs, skylights, show: view)
        s.addGround(landscape, around: Array(house[shown]), real ? (floors, decks) : nil, open: groundView == .cutaway, lit: light != nil)
        for a in landscape { s.markGround(a) }
        if names { for i in shown { s.addNames(house, floor: i, at: levels[i], ground: s.terrain) } }
        for i in s.faces.indices where !s.faces[i].isGlass && !s.faces[i].isInk {
            let f = s.faces[i]
            s.faces[i].sunlight = max(0, f.normal.dot(s.sun))
            s.faces[i].isDaylit = light != nil
            // A hidden roof keeps out real sun, but the walls it rests on stay light, to read well. A cut one lets the usual light in.
            let roofed = light != nil ? !(view == .off && wallIDs.contains(f.shape) && f.normal.z > 0.1) : view == .on || (view == .cutaway && f.isGround)
            s.faces[i].shadows = Light.shadows(on: f, from: s.blocks + (roofed ? s.roofBlocks : []) + (f.isEarth ? [] : s.earthBlocks), sun: s.sun)
            // Stairs climb past the ceiling, into a floor that isn't shown. They are still indoors.
            if upper.contains(f.shape), f.points.contains(where: { $0.z > ceiling + 0.01 }) { s.faces[i].shadows.append(f.points) }
        }
        return s
    }

    // MARK: Roofs

    private mutating func addRoofs(_ roofs: [RoofFrame], beside upstairs: [[[Point]]], _ skylights: [UUID: [Shape]], show view: RoofView) {
        guard let main = roofs.max(by: { $0.half.s * $0.half.t < $1.half.s * $1.half.t }) else { return }
        let toward = unspin(Self.viewer), reach = 2 * roofs.flatMap { $0.box($0.half.s, $0.half.t) }.map { ($0 - main.center).length }.max()!
        let torn = view == .cutaway ? main.broken(toward: Point(toward.x, toward.y), reach: reach) : []
        let bite = torn.isEmpty ? [] : Self.convexPieces(torn).map { piece in Self.upright(piece.map { torn[$0] }) }

        for (k, r) in roofs.enumerated() {
            // An A-frame stands on its floor, or on the lowest floor shown.
            let foot = r.isAFrame ? [Half(Point3(0, 0, -1), -max(r.plate, 0))] : []
            let others = roofs.indices.filter { $0 != k && roofs[$0].plate < r.plate + 200 }.map { roofs[$0].inside } + upstairs[k].map(Self.upright)
            func show(_ points: [Point3], _ edges: [Bool], toward n: Point3, bitten: Bool = true, less holes: [[Half]] = []) -> [Sheet] {
                guard let whole = Sheet(points: points, edges: edges).within(foot) else { return [] }
                var pieces = [whole]
                for o in others + (bitten ? bite : []) + holes { pieces = pieces.flatMap { $0.minus(o) } }
                return pieces.map { Self.turned($0, toward: n) }
            }
            var sheets: [Sheet] = [], panes: [(Sheet, UUID)] = []
            let edge = (s: r.half.s + r.over.s, t: r.half.t + r.over.t)
            for (i, plan) in r.plans.enumerated() where plan.count > 2 {
                let up0 = r.sides[i].up, lights = (skylights[r.shape.id] ?? []).filter { $0.up == up0 }.compactMap { s in r.opening(s).map { (s.id, $0) } }, holes = lights.map(\.1.planes)
                func up(_ p: Point, _ lift: Double) -> Point3 { Point3(p, r.height(i, p, lift)) }
                let slope = r.top[i].n, all = plan.map { _ in true }
                // Hidden or cut open, it takes up the same space, so the house holds still when that changes.
                extend(plan.map { Point3($0, max(r.height(i, $0, r.rise), r.isAFrame ? max(r.plate, 0) : r.plate)) })
                for p in upstairs[k].reduce([plan], { all, h in all.flatMap { Self.cut(h, from: $0) } }) { roofBlock(p, r, i, foot, holes) }
                guard view != .off else { continue }
                sheets += show(plan.map { up($0, r.rise) }, all, toward: slope, less: holes) + show(plan.map { up($0, 0) }, all, toward: slope * -1, less: holes)
                for (id, o) in lights {
                    // The sides of the opening, through the roof, and the glass near the outside.
                    let deep = o.out * r.shape.thickness, middle = (o.corners[0] + o.corners[2]) * 0.5
                    for k in 0..<4 {
                        let (p, q) = (o.corners[k], o.corners[(k + 1) % 4])
                        sheets += show([p, q, q + deep, p + deep], [true, true, true, true], toward: middle - (p + q) * 0.5)
                    }
                    panes += show(o.corners.map { $0 + deep * 0.8 }, [false, false, false, false], toward: o.out).map { ($0, id) }
                }
                for (p, q) in zip(plan, plan.dropFirst() + plan.prefix(1)) {
                    let (a, b) = (r.local(p), r.local(q)), mid = ((a.s + b.s) / 2, (a.t + b.t) / 2)
                    let side: Point? = abs(abs(mid.0) - edge.s) < 0.01 && abs(a.s - b.s) < 0.01 ? r.s * (mid.0 > 0 ? 1 : -1)
                        : abs(abs(mid.1) - edge.t) < 0.01 && abs(a.t - b.t) < 0.01 ? r.t * (mid.1 > 0 ? 1 : -1) : nil
                    guard let side else { continue }
                    // The side of the roof, open only at a ridge.
                    func isRim(_ p: Point) -> Bool { let l = r.local(p); return abs(abs(l.s) - edge.s) < 0.01 && abs(abs(l.t) - edge.t) < 0.01 }
                    sheets += show([up(p, 0), up(q, 0), up(q, r.rise), up(p, r.rise)], [true, isRim(q), true, isRim(p)], toward: Point3(side, 0))
                }
                // The torn edge, as thick as the roof.
                let area = Self.upright(plan)
                for (p, q) in zip(torn, torn.dropFirst() + torn.prefix(1)) {
                    guard let bit = Sheet(points: [Point3(p, 0), Point3(q, 0), Point3(q, 1), Point3(p, 1)], edges: [true, true, true, true]).within(area, edge: false) else { continue }
                    let low = bit.points.filter { $0.z < 0.5 }.map { Point($0.x, $0.y) }
                    guard low.count == 2, (low[1] - low[0]).length > 1e-3 else { continue }
                    let d = q - p, inward = Point(-d.y, d.x)
                    sheets += show([up(low[0], 0), up(low[1], 0), up(low[1], r.rise), up(low[0], r.rise)], [true, false, true, false], toward: Point3(inward, 0), bitten: false)
                }
            }
            for s in sheets { place(s.points, s.edges, r.shape.id) }
            for (s, id) in panes { place(s.points, s.points.map { _ in false }, id, glass: true, twoSided: true) }
            if !r.isAFrame { addGables(r, show: view != .off, others, bite) }
        }
    }

    /// Walls between the top of the ordinary walls and the slope.
    private mutating func addGables(_ r: RoofFrame, show: Bool, _ others: [[Half]], _ bite: [[Half]]) {
        let (a, b, t) = (r.half.s, r.half.t, 4.5)
        let sides = [(r.at(-a, -b), r.at(-a, b), r.s), (r.at(a, -b), r.at(a, b), r.s * -1), (r.at(-a, -b), r.at(a, -b), r.t), (r.at(-a, b), r.at(a, b), r.t * -1)]
        for (p, q, inward) in sides {
            let peak = [p, q, (p + q) * 0.5].map { m in r.underside.map { $0.c - $0.n.x * m.x - $0.n.y * m.y }.min()! }.max()!
            guard peak > r.plate + 0.1 else { continue }
            let loop = [p, q, q + inward * t, p + inward * t]
            roofBlocks.append(Block(loop: loop.map(flatSpin), from: r.plate, to: peak, cuts: r.underside.map(spin)))
            guard show else { continue }
            for (i, side) in [inward * -1, inward].enumerated() {
                let (m, n) = i == 0 ? (p, q) : (loop[3], loop[2])
                guard let s = Sheet(points: [Point3(m, r.plate), Point3(n, r.plate), Point3(n, peak), Point3(m, peak)], edges: [false, true, true, true]).within(r.underside) else { continue }
                var pieces = [s]
                for o in others { pieces = pieces.flatMap { $0.minus(o) } }
                for s in pieces.map({ Self.turned($0, toward: Point3(side, 0)) }) { place(s.points, s.edges, r.shape.id) }
            }
            // The top of the wall, where the roof is lifted off it.
            for i in r.underside.indices where !bite.isEmpty {
                let rest = r.underside.indices.filter { $0 != i }.map { r.underside[$0] } + [Half(Point3(0, 0, -1), -r.plate)]
                guard let top = Sheet(points: loop.map { Point3($0, r.height(i, $0, 0)) }, edges: loop.map { _ in true }).within(rest) else { continue }
                var pieces = bite.compactMap { top.within($0, edge: false) }
                for o in others { pieces = pieces.flatMap { $0.minus(o) } }
                for s in pieces { let s = Self.turned(s, toward: r.underside[i].n); place(s.points, s.edges, r.shape.id) }
            }
        }
    }

    private mutating func roofBlock(_ plan: [Point], _ r: RoofFrame, _ i: Int, _ foot: [Half], _ holes: [[Half]]) {
        let z = plan.flatMap { [r.height(i, $0, 0), r.height(i, $0, r.rise)] }
        func part(_ more: [Half]) -> Block { Block(loop: plan.map(flatSpin), from: z.min()!, to: z.max()!, cuts: ([r.top[i], -r.underside[i]] + foot + more).map(spin)) }
        roofBlocks += Self.around(holes) { part($0).isEmpty }.map(part).filter { !$0.isEmpty }
    }

    /// What is left around some convex holes, as the planes that cut each piece: one on every side of every hole.
    private static func around(_ holes: [[Half]], isEmpty: ([Half]) -> Bool) -> [[Half]] {
        holes.reduce([[]]) { all, h in all.flatMap { (cuts: [Half]) in isEmpty(cuts + h) ? [cuts] : h.indices.map { k in cuts + h[..<k] + [-h[k]] } } }
    }

    /// The planes around a convex outline.
    static func upright(_ loop: [Point]) -> [Half] {
        let way = Room.area(loop) > 0 ? 1.0 : -1
        return zip(loop, loop.dropFirst() + loop.prefix(1)).compactMap { p, q in
            let d = q - p
            return d.length > 1e-9 ? Half(Point3(Point(d.y, -d.x) * (way / d.length), 0), through: Point3(p, 0)) : nil
        }
    }

    /// Winds a sheet so that it faces `n`.
    private static func turned(_ s: Sheet, toward n: Point3) -> Sheet {
        var m = Point3(0, 0, 0)
        for i in s.points.indices { m = m + (s.points[i] - s.points[0]).cross(s.points[(i + 1) % s.points.count] - s.points[0]) }
        return m.dot(n) >= 0 ? s : Sheet(points: s.points.reversed(), edges: reversed(s.edges))
    }

    static let usualThickness = 12.0
    /// Between a floor's walls and the floor above. Stairs say how thick that is: they climb right through it.
    static func thickness(above d: Drawing) -> Double {
        let walls = d.storey
        let climb = d.shapes.filter { $0.kind == .stairs }.map(\.height).max()
        return climb.map { max(4, $0 - walls) } ?? usualThickness
    }

    /// What everything stands on, wide enough to catch the shadows.
    /// It lies the same way whichever corner is nearest, so it turns with the house.
    /// With `house`, it is the real ground, which can hide part of it. Otherwise it is only something to stand on.
    private mutating func addGround(_ landscape: [Shape], around drawn: [Drawing], _ house: (floors: [Slab], decks: [Slab])?, open: Bool, lit: Bool) {
        let flat = landscape.flatMap(\.loop), z0 = built?.lo.z ?? 0, z1 = built?.hi.z ?? 0
        let x = flat.map(\.x) + (built.map { [$0.lo.x, $0.hi.x] } ?? []), y = flat.map(\.y) + (built.map { [$0.lo.y, $0.hi.y] } ?? [])
        guard let x0 = x.min(), let x1 = x.max(), let y0 = y.min(), let y1 = y.max() else { return }
        let span = max(x1 - x0, y1 - y0)
        if house == nil { terrain = Terrain(base: Grade(z: z0)) }
        // A hair lower than the lowest things, which may be flat themselves.
        terrain.lower(by: span * 1e-4)
        let land = terrain, g = land.base
        // How far the house stands out of the ground, where it stands out most.
        let high = max(0, z1 - (built.map { b in [Point(b.lo.x, b.lo.y), Point(b.hi.x, b.lo.y), Point(b.hi.x, b.hi.y), Point(b.lo.x, b.hi.y)].map(g.height).min()! } ?? z1))
        // The light that follows the viewer throws shadows every way in turn.
        let m = span * 0.06 + high * max(abs(Light.sun.x), abs(Light.sun.y)) / Light.sun.z
        func box(_ w: Double, _ n: Double, _ e: Double, _ s: Double) -> [Point] {
            [Point(x0 - w, y0 - n), Point(x1 + e, y0 - n), Point(x1 + e, y1 + s), Point(x0 - w, y1 + s)]
        }
        let usual = box(m, m, m, m)
        var loop = usual
        if sun != Light.sun {
            // Low winter sun casts shadows far longer than the house. Let those run off the edge.
            let s = unspin(sun), reach = min(high / s.z, span * 0.45 / max(hypot(s.x, s.y), 1e-9)), edge = span * 0.06
            loop = box(max(m, edge + s.x * reach), max(m, edge + s.y * reach), max(m, edge - s.x * reach), max(m, edge - s.y * reach))
        }

        // The middle of the house stays put, and one scale fits every corner. Neither depends on where the shadows fall.
        let walls = drawn.flatMap(\.shapes).filter { $0.kind == .wall }.flatMap(\.corners)
        let px = walls.isEmpty ? [x0, x1] : walls.map(\.x), py = walls.isEmpty ? [y0, y1] : walls.map(\.y)
        let pivot = Point3((px.min()! + px.max()!) / 2, (py.min()! + py.max()!) / 2, 0)
        var all = usual.map(g.on) + land.pads.flatMap { pad in pad.outline.map(pad.grade.on) }
        if let b = built { for x in [b.lo.x, b.hi.x] { for y in [b.lo.y, b.hi.y] { for z in [b.lo.z, b.hi.z] { all.append(Point3(x, y, z)) } } } }
        let seen = (0..<4).flatMap { t in let s = Solids(turn: t); return all.map { Face.project(s.spin($0 - pivot)) } }
        let top = seen.map(\.y).min()!, bottom = seen.map(\.y).max()!
        frame = Frame(center: Face.project(spin(pivot)) + Point(0, (top + bottom) / 2), half: Point(seen.map { abs($0.x) }.max()!, (bottom - top) / 2))

        let slabs = (house?.floors ?? []) + (house?.decks ?? [])
        func pieces(_ loop: [Point]) -> [[Point]] { Self.convexPieces(loop).map { $0.map { loop[$0] } } }
        // No ground inside the house.
        cellars = slabs.flatMap { s in pieces(s.loop).map { (Self.upright($0), s.low + 0.01) } }
        let dug = cellars.map { $0.planes + [Half(Point3(0, 0, -1), -$0.low)] }
        // Whole ground hides the outside of the house under it, and all of a floor that is buried to its ceiling.
        // The rooms of any other can show through its windows. By itself, a basement is open from above.
        if let floors = house?.floors, let up = floors.map(\.top).max(), !(open && isBuried(floors, land)), floors.contains(where: { s in s.top == up && land.heights(around: s.loop).allSatisfy { $0 < up + 1 } }) {
            let insides = slabs.flatMap { pieces($0.loop).map(Self.upright) }
            faces = faces.flatMap { f -> [Face] in
                let mid = unspin(f.points.reduce(Point3(0, 0, 0), +) * (1 / Double(f.points.count))), out = mid + unspin(f.normal)
                let ceiling = floors.filter { $0.low > mid.z - 0.01 }.min { $0.low < $1.low }
                let isDeep = ceiling.map { c in land.heights(around: c.loop).allSatisfy { $0 > c.low - 1 } } ?? false
                guard isDeep || !insides.contains(where: { $0.allSatisfy { $0(out) <= 0 } }) else { return [f] }
                // What the ground just in front of it leaves in view.
                let whole = Sheet(points: f.points.map(unspin), edges: f.edges), n = unspin(f.normal)
                return land.split(whole, nudge: Point3(n.x, n.y, 0)).compactMap { s, g in
                    guard let s = s.within([g.above], edge: false) else { return nil }
                    var f = f
                    (f.points, f.edges) = (s.points.map(spin), s.edges)
                    return f
                }
            }
        }
        let id = UUID(), first = faces.count
        if let floors = house?.floors, let low = slabs.map(\.low).min(), floors.contains(where: { s in land.heights(around: s.loop).contains { $0 > s.top + 1 } }) {
            // The sides of the ground, down to the bottom of the basement.
            let hi = max(loop.map(g.height).max()!, land.pads.map(\.z).max() ?? -.infinity) + 1, rim = Self.upright(loop)
            func side(_ p: Point, _ q: Point, _ out: Point, _ edges: [Bool], less: [[Half]]) {
                guard let s = Sheet(points: [Point3(p, low), Point3(q, low), Point3(q, hi), Point3(p, hi)], edges: edges).within(rim) else { return }
                let under = land.split(s).compactMap { s, g in s.within([g.below]) }
                for s in less.reduce(under, { all, h in all.flatMap { $0.minus(h) } }) {
                    let s = Self.turned(s, toward: Point3(out, 0))
                    place(s.points, s.edges, id)
                }
            }
            if open, isBuried(floors, land) {
                let near = nearSide(floors.filter { s in land.heights(around: s.loop).contains { $0 > s.top + 1 } }, reach: 2 * span + 4 * m), n = unspin(Point3(1, 1, 0))
                away = pieces(near.region).map(Self.upright)
                // Where the earth is no deeper than the basement's own floor, its edge is line enough.
                for (p, q) in zip(near.line, near.line.dropFirst()) where max(g.height(p), g.height(q)) - low > 14 { side(p, q, Point(n.x, n.y), [true, false, true, false], less: dug) }
            }
            for (p, q) in zip(loop, loop.dropFirst() + loop.prefix(1)) { side(p, q, Point(q.y - p.y, p.x - q.x), [true, true, true, true], less: away) }
            for i in first..<faces.count { faces[i].isEarth = true }
        }
        let surface = faces.count
        for (whole, g) in land.lay(loop, [false, false, false, false], lips: true) { for s in cutGround(whole, on: g, edge: true) { place(s.points, s.edges, id) } }
        for i in surface..<faces.count { faces[i].isGround = true }
        let step = faces.count
        for (whole, out) in land.steps(beside: slabs.map(\.loop)) {
            for s in (dug + away).reduce([whole], { all, h in all.flatMap { $0.minus(h) } }) {
                let s = Self.turned(s, toward: Point3(out, 0))
                place(s.points, s.edges, id)
            }
        }
        for i in step..<faces.count { faces[i].isEarth = true }

        // Real sun can't come through the ground, which goes on far past the edge of the picture.
        guard lit, let low = slabs.map(\.low).min() else { return }
        let far = 40 * max(12, loop.map(g.height).max()! - low), wide = [Point(x0 - far, y0 - far), Point(x1 + far, y0 - far), Point(x1 + far, y1 + far), Point(x0 - far, y1 + far)]
        let left = slabs.flatMap { pieces($0.loop) }.reduce([wide]) { all, h in all.flatMap { Self.cut(h, from: $0) } }
        func bury(_ pieces: [[Point]], _ g: Grade) {
            for p in pieces {
                let b = Block(loop: p.map(flatSpin), from: min(low, p.map(g.height).min()!) - 1, to: p.map(g.height).max()!, cuts: [spin(g.below)])
                if !b.isEmpty { earthBlocks.append(b) }
            }
        }
        bury(land.pads.flatMap(\.pieces).reduce(left) { all, h in all.flatMap { Self.cut(h, from: $0) } }, g)
        for pad in land.pads { bury(slabs.flatMap { pieces($0.loop) }.reduce(pad.pieces) { all, h in all.flatMap { Self.cut(h, from: $0) } }, pad.grade) }
    }

    /// What is left of something lying on the ground, outside the house and past the break.
    private func cutGround(_ s: Sheet, on g: Grade, edge: Bool) -> [Sheet] { (cellars.map { $0.planes + [g.higher(than: $0.low)] } + away).reduce([s]) { all, h in all.flatMap { $0.minus(h, edge: edge) } } }

    mutating func addName(_ name: FlatName, _ box: [Point3], _ id: UUID, inGround g: Grade?) {
        let from = faces.count, s = Sheet(points: box, edges: [false, false, false, false])
        for s in g.map({ cutGround(s, on: $0, edge: false) }) ?? [s] { place(s.points, s.edges, id) }
        for i in from..<faces.count { faces[i].name = name }
    }

    /// The outline of an area, flat on what it lies on.
    private mutating func mark(_ s: Shape, on g: Grade) {
        let loop = s.loop, n = loop.count, from = faces.count
        for t in Self.convexPieces(loop) {
            let whole = Sheet(points: t.map { g.on(loop[$0]) }, edges: t.indices.map { (t[($0 + 1) % t.count] - t[$0] + n) % n == 1 })
            place(whole.points, whole.edges, s.id)
        }
        for i in from..<faces.count { faces[i].mark = Face.Mark(loop: loop.map { spin(g.on($0)) }, style: s.style) }
    }

    /// The outline of an area outside, following the ground from one level to another.
    private mutating func markGround(_ s: Shape) {
        let loop = s.loop, n = loop.count
        for t in Self.convexPieces(loop) {
            for (whole, g) in terrain.lay(t.map { loop[$0] }, t.indices.map { (t[($0 + 1) % t.count] - t[$0] + n) % n == 1 }) {
                let from = faces.count
                for p in cutGround(whole, on: g, edge: false) { place(p.points, p.edges, s.id) }
                for i in from..<faces.count { faces[i].mark = Face.Mark(loop: loop.map { spin(g.on($0)) }, style: s.style) }
            }
        }
    }

    func spin(_ p: Point3) -> Point3 {
        switch turn {
        case 1: Point3(p.y, -p.x, p.z)
        case 2: Point3(-p.x, -p.y, p.z)
        case 3: Point3(-p.y, p.x, p.z)
        default: p
        }
    }

    func unspin(_ p: Point3) -> Point3 { (0..<(4 - turn) % 4).reduce(p) { p, _ in Point3(p.y, -p.x, p.z) } }
    func spin(_ h: Half) -> Half { Half(spin(h.n), h.c) }
    func flatSpin(_ p: Point) -> Point { let q = spin(Point3(p, 0)); return Point(q.x, q.y) }

    private mutating func block(_ loop: [Point], _ from: Double, _ to: Double) {
        guard to - from > 1e-6 else { return }
        let b = Block(loop: loop.map(flatSpin), from: from, to: to, cuts: trims.map(spin))
        guard !b.isEmpty else { return }
        if voids.isEmpty { blocks.append(b) } else {
            func part(_ more: [Half]) -> Block { Block(loop: loop.map(flatSpin), from: from, to: to, cuts: (trims + more).map(spin)) }
            blocks += Self.around(voids) { part($0).isEmpty }.map(part).filter { !$0.isEmpty }
        }
        // Where a slope cuts it, close it with a sloping top.
        guard !trims.isEmpty else { return }
        let solid = Sheet.solid(loop, from, to, trims)
        for h in trims {
            let on = solid.flatMap(\.points).filter { abs(h($0)) < 1e-4 }
            guard on.count > 2, abs(h.n.z) > 1e-6 else { continue }
            let flat = Light.hull(on.map { Point($0.x, $0.y) })
            guard flat.count > 2, abs(Room.area(flat)) > 0.01 else { continue }
            let top = flat.map { Point3($0, (h.c - h.n.x * $0.x - h.n.y * $0.y) / h.n.z) }
            let sides = flat.indices.map { i in let d = flat[(i + 1) % flat.count] - flat[i]; return abs(d.cross(trimAlong)) < 1e-3 * d.length }
            let s = Self.turned(Sheet(points: top, edges: sides), toward: h.n)
            place(s.points, s.edges, trimmed)
        }
    }

    /// A slab under everything the walls close in, with openings where stairs come up from below.
    private mutating func addFloor(_ outlines: [[Point]], thickness: Double, openings: [Shape], at z: Double, round: Bool = false) {
        let id = UUID(), low = z - thickness
        for loop in outlines {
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
            for (a, b) in zip(loop, loop.dropFirst() + loop.prefix(1)) { face([Point3(a, low), Point3(b, low), Point3(b, z), Point3(a, z)], [true, !round, true, !round], id) }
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
        guard !trims.isEmpty || !voids.isEmpty else { return place(points, edges, id, glass: glass, twoSided: twoSided) }
        guard let whole = Sheet(points: points, edges: edges).within(trims, edge: !glass) else { return }
        for s in voids.reduce([whole], { all, h in all.flatMap { $0.minus(h, edge: !glass) } }) { place(s.points, s.edges, id, glass: glass, twoSided: twoSided) }
    }

    private mutating func extend(_ points: [Point3]) {
        for p in points {
            guard let b = built else { built = (p, p); continue }
            built = (Point3(min(b.lo.x, p.x), min(b.lo.y, p.y), min(b.lo.z, p.z)), Point3(max(b.hi.x, p.x), max(b.hi.y, p.y), max(b.hi.z, p.z)))
        }
    }

    mutating func place(_ points: [Point3], _ edges: [Bool], _ id: UUID, glass: Bool = false, twoSided: Bool = false) {
        extend(points)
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

    private mutating func add(_ d: Drawing, at z: Double, under frames: [RoofFrame], areas: Bool) {
        let hair = d.extent.map { max($0.max.x - $0.min.x, $0.max.y - $0.min.y) * 0.0015 } ?? 0
        for s in d.shapes where !(areas && s.isArea) {
            switch s.kind {
            case .wall:
                if let f = frames.first(where: { $0.covers(s.center) }), s.length > 0 {
                    (trims, trimAlong, trimmed) = (f.underside, (s.b - s.a) * (1 / s.length), s.id)
                }
                addWall(s, in: d, at: z)
                trims = []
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
            case .line, .text, .door, .window, .roof, .loft, .grade, .skylight: break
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

        // Windows that aren't rectangles are cut out of the finished wall. Everything else is built around.
        let odd = d.shapes.filter { $0.host == w.id && $0.isOdd }.map(\.pane)
        func pieces(_ pane: [Point]) -> [[Point]] { Self.convexPieces(pane).map { $0.map { pane[$0] } } }
        voids = odd.flatMap(pieces).map { p in
            zip(p, p.dropFirst() + p.prefix(1)).map { a, b in let e = (b - a) * (1 / max((b - a).length, 1e-9)); return Half(Point3(u * e.y, -e.x), through: at(a.x, 0, a.y)) }
        }
        defer {
            voids = []
            let rest = trims
            trims.append(Half(Point3(0, 0, 1), z + top))
            for pane in odd {
                for (a, b) in zip(pane, pane.dropFirst() + pane.prefix(1)) where (b - a).length > 1e-6 {
                    face([at(b.x, -half, b.y), at(a.x, -half, a.y), at(a.x, half, a.y), at(b.x, half, b.y)], [true, true, true, true], w.id)
                }
                for p in pieces(pane) { face(p.map { at($0.x, 0, $0.y) }, p.map { _ in false }, w.id, glass: true, twoSided: true) }
            }
            trims = rest
        }

        struct Hole { var from, to, sill, head: Double; var garage: Shape? }
        let holes = d.shapes.filter { $0.host == w.id && !$0.isOdd }.compactMap { o -> Hole? in
            let sill = min(max(o.lift, 0), top)
            let h = Hole(from: max(o.along - o.span / 2, start), to: min(o.along + o.span / 2, end), sill: sill, head: min(sill + o.height, top), garage: o.isGarage ? o : nil)
            return h.to > h.from && h.head > h.sill ? h : nil
        }.sorted { $0.from < $1.from }

        // The wall in upright strips between the sides of the holes, each with the stretches of it that are solid.
        var stops: [Double] = []
        for t in ([start, end] + holes.flatMap { [$0.from, $0.to] }).sorted() where stops.last.map({ t - $0 > 1e-6 }) ?? true { stops.append(t) }
        let strips = zip(stops, stops.dropFirst()).map { t0, t1 -> (from: Double, to: Double, solid: [(Double, Double)]) in
            var solid: [(Double, Double)] = [], z = 0.0
            for h in holes.filter({ $0.from < (t0 + t1) / 2 && $0.to > (t0 + t1) / 2 }).sorted(by: { $0.sill < $1.sill }) {
                if h.sill - z > 1e-6 { solid.append((z, h.sill)) }
                z = max(z, h.head)
            }
            if top - z > 1e-6 { solid.append((z, top)) }
            return (t0, t1, solid)
        }
        for c in strips {
            for (low, high) in c.solid {
                block([w.a + u * c.from - n * half, w.a + u * c.to - n * half, w.a + u * c.to + n * half, w.a + u * c.from + n * half], z + low, z + high)
            }
        }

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
            /// Up a side of strip `i`, each point with whether the line after it shows: beside a hole, or where the wall ends.
            func upright(_ i: Int, _ t: Double, _ low: Double, _ high: Double, beside j: Int) -> [(Double, Bool)] {
                guard strips.indices.contains(j) else { return [(low, ends(t, s))] }
                let next = strips[j].solid, cuts = next.flatMap { [$0.0, $0.1] }.filter { $0 > low + 1e-6 && $0 < high - 1e-6 }.sorted()
                return zip([low] + cuts, cuts + [high]).map { a, b in (a, !next.contains { $0.0 < (a + b) / 2 && (a + b) / 2 < $0.1 }) }
            }
            for (i, c) in strips.enumerated() {
                for (low, high) in c.solid {
                    let right = upright(i, c.to, low, high, beside: i + 1), left = upright(i, c.from, low, high, beside: i - 1)
                    let foot = run(c.from, c.to, low < 1e-6 ? hidden : []), head = run(c.to, c.from, high > top - 1e-6 ? hidden : [])
                    // Walked back down, a point's line is the one below it.
                    let down = left.indices.reversed().map { k in (c.from, k + 1 < left.count ? left[k + 1].0 : high, left[k].1) }
                    side(foot.map { ($0.0, low, $0.1) } + right.map { (c.to, $0.0, $0.1) } + head.map { ($0.0, high, $0.1) } + down)
                }
            }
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
            if let g = h.garage { addGarageDoor(g, w, from: h.from, to: h.to, top: h.head, at: at) }
            face([at(h.from, -half, h.sill), at(h.from, half, h.sill), at(h.from, half, h.head), at(h.from, -half, h.head)], all, w.id)
            face([at(h.to, half, h.sill), at(h.to, -half, h.sill), at(h.to, -half, h.head), at(h.to, half, h.head)], all, w.id)
            if h.sill > 1e-6 {
                face([at(h.from, -half, h.sill), at(h.to, -half, h.sill), at(h.to, half, h.sill), at(h.from, half, h.sill)], all, w.id)
                face([at(h.from, 0, h.sill), at(h.to, 0, h.sill), at(h.to, 0, h.head), at(h.from, 0, h.head)], [false, false, false, false], w.id, glass: true, twoSided: true)
            }
        }
    }

    /// A closed garage door, set back to the inside of the wall: two inches thick, in rows of panels.
    private mutating func addGarageDoor(_ g: Shape, _ w: Shape, from: Double, to: Double, top: Double, at: (Double, Double, Double) -> Point3) {
        let inside = g.swing & 2 == 0 ? 1.0 : -1.0, back = inside * w.thickness / 2, front = back - inside * min(2, w.thickness)
        let (low, high) = (min(front, back), max(front, back)), z = at(0, 0, 0).z, n = g.panels
        func flat(_ t: Double, _ s: Double) -> Point { let p = at(t, s, 0); return Point(p.x, p.y) }
        block([flat(from, low), flat(to, low), flat(to, high), flat(from, high)], z, z + top)
        func both(_ t0: Double, _ t1: Double, _ z0: Double, _ z1: Double, _ bottom: Bool, _ sides: Bool, _ head: Bool) {
            face([at(t0, low, z0), at(t1, low, z0), at(t1, low, z1), at(t0, low, z1)], [bottom, sides, head, sides], w.id)
            face([at(t1, high, z0), at(t0, high, z0), at(t0, high, z1), at(t1, high, z1)], [bottom, sides, head, sides], w.id)
        }
        // Each section is one row, with long panels set into it.
        let row = top / Double(n.up), wide = (to - from) / Double(n.across), rail = min(4, row / 4), stile = min(4, wide / 4)
        for k in 0..<n.up {
            let z0 = row * Double(k), z1 = z0 + row
            both(from, to, z0, z0 + rail, true, false, false)
            both(from, to, z1 - rail, z1, false, false, true)
            for i in 0..<n.across {
                let t = from + wide * Double(i)
                both(t, t + stile, z0 + rail, z1 - rail, false, false, false)
                both(t + stile, t + wide - stile, z0 + rail, z1 - rail, true, true, true)
                both(t + wide - stile, t + wide, z0 + rail, z1 - rail, false, false, false)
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
        let h = Half(p.normal, through: p.points[0])
        if f.points.allSatisfy({ abs(h($0)) <= Sheet.tolerance }) { return level.append(f) }
        let (beyond, within) = Sheet(points: f.points, edges: f.edges).cut(h, edge: false)
        for (piece, isFront) in [(beyond, true), (within, false)] {
            guard let piece else { continue }
            var g = f
            (g.points, g.edges) = (piece.points, piece.edges)
            if isFront { front.append(g) } else { back.append(g) }
        }
    }
}
