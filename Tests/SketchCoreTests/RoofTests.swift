import Foundation
import Testing
@testable import SketchCore

@Suite struct RoofTests {
    typealias Shape = SketchCore.Shape

    /// 24 by 32 feet, ridge running north-south, with end walls only and a loft over the north half.
    private func cabin() -> [Drawing] {
        var d = Drawing(), loft = Drawing()
        let south = Shape(.wall, Point(0, 381.75), Point(288, 381.75)), north = Shape(.wall, Point(0, 2.25), Point(288, 2.25))
        var window = Shape(.window, on: south, along: 144)
        (window.span, window.height, window.lift) = (96, 72, 110)
        d.add([south, north, Shape(.door, on: south, along: 144), window, Shape(.wall, Point(0, 190), Point(288, 190)), .stairs(at: Point(200, 200), up: .north)])
        d.add([.roof(.aFrame, Point(0, 0), Point(288, 384))])
        var rail = Shape(.wall, Point(80, 190), Point(208, 190))
        rail.height = 36
        loft.add([Shape(.wall, Point(80, 2.25), Point(208, 2.25)), rail])
        return [d, loft]
    }

    private func house(_ style: RoofStyle) throws -> Drawing {
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 288, depth: 204, thickness: 4.5)
        d.add([Shape(.window, on: d.shapes[0], along: 60)])
        d.add([.roof(style, Point(-4.5, -4.5), Point(292.5, 208.5))])
        return d
    }

    private func ell() throws -> Drawing {
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 360, depth: 180, thickness: 4.5)
        try d.addRoom(at: Point(0, 184.5), width: 150, depth: 160, thickness: 4.5)
        d.add([.roof(.gable, Point(-4.5, -4.5), Point(364.5, 184.5)), .roof(.gable, Point(-4.5, 90), Point(154.5, 349), up: .east)])
        return d
    }

    private func top(_ faces: [Face], _ id: UUID) -> Double { faces.filter { $0.shape == id }.flatMap(\.points).map(\.z).max() ?? 0 }

    @Test func peaksAreWhereArithmeticSays() throws {
        #expect(abs(Shape.roof(.aFrame, Point(0, 0), Point(288, 384)).roofRise - 144 * 3.0.squareRoot()) < 1e-9)   // 20 feet 9 and a bit
        #expect(Shape.roof(.gable, Point(0, 0), Point(384, 288)).roofRise == 72)
        for (style, rise) in [(RoofStyle.gable, 53.25), (.hip, 53.25), (.shed, 53.25), (.flat, 0)] {
            let d = try house(style), id = d.shapes.last!.id, r = d.shapes.last!
            #expect(abs(r.roofRise - rise) < 1e-9)
            let thick = 10 * (1 + r.pitch * r.pitch).squareRoot(), over = style == .shed ? 12 * r.pitch : 0
            #expect(abs(top(Solids.picture(of: [d], corner: 0, roof: .on), id) - (96 + rise + thick + over)) < 1e-6, "\(style)")
            #expect(!Solids.picture(of: [d], corner: 0).contains { $0.shape == id })
        }
    }

    @Test func anAFrameTrimsItsWallsAndHoldsALoft() throws {
        let h = cabin(), south = h[0].shapes[0].id
        for corner in 0..<4 {
            let faces = Solids.picture(of: h, corner: corner)
            // The south wall goes to the peak by itself. The loft is over the north half only, 9 feet up.
            #expect(abs(top(faces, south) - 144 * 3.0.squareRoot()) < 0.01)
            #expect(top(faces, h[0].shapes[1].id) <= 96.01)
            // Nothing sticks out through the slope.
            let r = RoofFrame(h[0].shapes.last!, plate: 0), s = Solids.standing(h, corner: corner)
            for f in s.faces where Set(h.flatMap(\.shapes).filter { $0.kind == .wall }.map(\.id)).contains(f.shape) {
                for p in f.points { #expect(r.underside.allSatisfy { Half(spun($0.n, corner), $0.c)(p) < 0.01 }) }
            }
        }
        let s = Solids.standing(h, corner: 0)
        #expect(s.closed[0].rooms.count == 2 && s.closed[1].rooms.count == 1)
        let loft = try #require(s.closed[1].rooms.first)
        // Clear width where the slope meets a floor 108 up: 288 less 108 / tan 60 on each side.
        #expect(abs(loft.width - (288 - 2 * 108 / 3.0.squareRoot())) < 0.01, "\(loft.width)")
        let lines = h[0].shapes.last!.headroom(level: 108)
        #expect(lines.count == 2 && abs((lines[0].0 - lines[1].0).length - (288 - 2 * 168 / 3.0.squareRoot())) < 0.01)
    }

    private func spun(_ n: Point3, _ turn: Int) -> Point3 { (0..<turn).reduce(n) { p, _ in Point3(p.y, -p.x, p.z) } }

    /// Painted order against the nearest face, with crossing roofs, torn ones and an A-frame.
    @Test(arguments: 0..<4) func roofsHideWhatTheyShould(corner: Int) throws {
        for (name, h) in [("cabin", cabin()), ("ell", [try ell()]), ("hip", [try house(.hip)]), ("shed", [try house(.shed)]), ("wing", try wing()), ("loft", lofted())] {
            for view in [RoofView.cutaway, .on] {
                let faces = Solids.picture(of: h, corner: corner, roof: view), outlines = faces.map(\.outline), all = outlines.flatMap { $0 }
                let (x0, x1) = (all.map(\.x).min()!, all.map(\.x).max()!), (y0, y1) = (all.map(\.y).min()!, all.map(\.y).max()!)
                var checked = 0, wrong = 0
                for i in 0..<30 {
                    for j in 0..<30 {
                        let p = Point(x0 + (x1 - x0) * (Double(i) + 0.37) / 30, y0 + (y1 - y0) * (Double(j) + 0.61) / 30)
                        let u = p.x / cos(.pi / 6), base = Point3(p.y + u / 2, p.y - u / 2, 0)
                        let over = faces.indices.filter { k in
                            let o = outlines[k]
                            let t = o.indices.map { (o[($0 + 1) % o.count] - o[$0]).cross(p - o[$0]) / max((o[($0 + 1) % o.count] - o[$0]).length, 1e-9) }
                            return t.allSatisfy { $0 > 0.01 } || t.allSatisfy { $0 < -0.01 }
                        }
                        let near = over.map { faces[$0].normal.dot(faces[$0].points[0] - base) / faces[$0].normal.dot(Solids.viewer) }
                        guard let last = near.last else { continue }
                        checked += 1
                        if last < near.max()! - 0.02 { wrong += 1 }
                    }
                }
                #expect(checked > 250 && wrong == 0, "\(name) \(view): \(wrong) of \(checked)")
            }
        }
    }

    /// Straight down onto the L: roof everywhere over the walls, and only one thickness of it.
    @Test func crossingRoofsLeaveNoGapsAndNoHiddenPieces() throws {
        let d = try ell(), roofs = Set(d.shapes.filter { $0.kind == .roof }.map(\.id)), frames = d.shapes.filter { $0.kind == .roof }.map { RoofFrame($0, plate: 96) }
        var tops: [Face] = []
        for corner in [0, 2] {
            let s = Solids.standing([d], corner: corner, roof: .on)
            tops += s.faces.filter { roofs.contains($0.shape) && $0.normal.z > 0.1 }.map { f in
                var g = f
                if corner == 2 { (g.points, g.normal) = (f.points.map { Point3(-$0.x, -$0.y, $0.z) }, Point3(-f.normal.x, -f.normal.y, f.normal.z)) }
                return g
            }
        }
        for x in stride(from: 3.3, to: 360, by: 11.7) {
            for y in stride(from: 1.7, to: 345, by: 9.1) where y < 180 || x < 150 {
                let p = Point(x, y)
                let want = frames.filter { $0.covers(p) }.map { f in f.top.map { $0.c - $0.n.x * x - $0.n.y * y }.min()! }.max()!
                let seen = tops.filter { f in
                    let o = f.points.map { Point($0.x, $0.y) }, t = o.indices.map { (o[($0 + 1) % o.count] - o[$0]).cross(p - o[$0]) }
                    return t.allSatisfy { $0 > -1e-6 } || t.allSatisfy { $0 < 1e-6 }
                }.map { f in let c = f.normal; return f.points[0].z - (c.x * (x - f.points[0].x) + c.y * (y - f.points[0].y)) / c.z }
                #expect(seen.contains { abs($0 - want) < 0.05 }, "\(p): \(seen), not \(want)")
            }
        }
    }

    @Test func eavesKeepOutTheHighSun() throws {
        func share(_ overhang: Double?, _ season: Daylight.Season) throws -> Double {
            var d = Drawing()
            try d.addRoom(at: Point(0, 0), width: 200, depth: 160, thickness: 4.5)
            let south = try #require(d.shapes.first { $0.a.y > 100 && $0.b.y > 100 })
            var w = Shape(.window, on: south, along: 100)
            w.span = 72
            d.add([w])
            if let overhang {
                var r = Shape.roof(.gable, Point(-4.5, -4.5), Point(204.5, 164.5))
                r.overhang = overhang
                d.add([r])
            }
            return Solids.sunOnFloors([d], light: Daylight(.midday, season))[0][0].share
        }
        #expect(try share(30, .between) < share(nil, .between) - 0.01)
        #expect(try share(30, .winter) > 0.02)
    }

    /// Points in a line, out of order by a rounding error, don't cost the outline a corner.
    @Test func outlinesKeepTheirCorners() {
        let e = 1e-14, p = [Point(0, 0), Point(10 - e, -5), Point(10, 5), Point(10 + e, -5), Point(10 - 2 * e, 5), Point(10 + 2 * e, 0)]
        for shift in 0..<p.count {
            let hull = Light.hull(Array(p[shift...] + p[..<shift]))
            for c in [Point(0, 0), Point(10, -5), Point(10, 5)] { #expect(hull.contains { $0.isNear(c) }) }
            #expect(abs(Room.area(hull) - 50) < 1e-6)
        }
    }

    /// The cabin with a floor that fits itself in, pulled back into a loft with a railing.
    private func lofted(rail: Bool = true) -> [Drawing] {
        var h = [cabin()[0], Drawing()]
        h[1].add(Solids.lofts(h, floor: 1))
        let id = h[1].shapes[0].id, open = h[1].shapes[0].handles[0].y > 200 ? 0 : 1
        h[1].moveCorner(open, of: id, to: Point(144, 192))
        guard rail else { return h }
        var w = Shape(.wall, Point(90, 189.75), Point(200, 189.75))
        w.height = 36
        h[1].add([w])
        return h
    }

    private func isAt(_ s: Shape, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Bool { s.a.isNear(Point(x0, y0), 0.01) && s.b.isNear(Point(x1, y1), 0.01) }

    @Test func aFloorFitsItselfIntoAnAFrame() throws {
        // Between the inside of the end walls, and between the slopes 108 up.
        let k = 1 / 3.0.squareRoot()
        var h = [cabin()[0], Drawing()]
        h[1].add(Solids.lofts(h, floor: 1))
        let whole = h[1].shapes[0]
        #expect(isAt(whole, 108 * k, 4.5, 288 - 108 * k, 379.5), "\(whole.a) \(whole.b)")
        #expect(Solids.openEnds(h, floor: 1, of: whole) == [false, false])
        let room = try #require(Solids.rooms(h, floor: 1).first)
        #expect(abs(room.width - whole.width) < 0.02 && abs(room.depth - whole.depth) < 0.02)
        #expect(Solids.lofts([try house(.gable), Drawing()], floor: 1).isEmpty)

        let l = lofted(), loft = l[1].shapes[0]
        #expect(isAt(loft, 108 * k, 4.5, 288 - 108 * k, 192))
        #expect(Solids.rooms(l, floor: 1).count == 1 && Solids.openEnds(l, floor: 1, of: loft).filter { $0 }.count == 1)
        // The railing goes with the edge.
        var moved = l[1]
        moved.moveCorner(loft.handles[0].y > 100 ? 0 : 1, of: loft.id, to: Point(100, 240))
        #expect(moved.shapes[1].a.y == 237.75 && moved.shapes[0].b.y == 240)

        // A steeper roof makes it wider; the end at the wall follows the wall and the open edge stays.
        var g = l
        let roof = g[0].shapes.last!.id, north = g[0].shapes[1].id
        g[0].update([roof]) { $0.pitch = 2 }
        g = Solids.fitLofts(g, from: l)
        #expect(isAt(g[1].shapes[0], 54, 4.5, 234, 192))
        var n = l
        n[0].move([north], by: Point(0, -48))
        n = Solids.fitLofts(n, from: l)
        #expect(n[0][roof]!.a.y == -48 && isAt(n[1].shapes[0], 108 * k, -43.5, 288 - 108 * k, 192), "\(n[1].shapes[0].a)")
        // Moved as a whole, it comes along.
        var m = l
        m[0].move(Set(m[0].shapes.map(\.id)), by: Point(50, 60))
        m = Solids.fitLofts(m, from: l)
        #expect(isAt(m[1].shapes[0], 50 + 108 * k, 64.5, 338 - 108 * k, 252), "\(m[1].shapes[0].a) \(m[1].shapes[0].b)")
        // Fitting again changes nothing.
        #expect(Solids.fitLofts(l, from: l) == l)
    }

    @Test func roofsAreSaved() throws {
        var f = Floor(name: "Floor 1")
        f.drawing = cabin()[0]
        let file = SketchFile(setup: Setup(.house), floors: [f])
        #expect(file.version == 3)
        #expect(try SketchFile(data: file.data()) == file)
        f.drawing = lofted()[1]
        #expect(try SketchFile(data: SketchFile(setup: Setup(.house), floors: [f]).data()).floors[0] == f)
    }

    /// A window over a door, sharing part of its width, keeps its whole size, and the wall has a hole just where they are.
    @Test func windowsCanSitOverDoors() throws {
        var d = Drawing()
        let w = Shape(.wall, Point(0, 0), Point(200, 0))
        var door = Shape(.door, on: w, along: 90), window = Shape(.window, on: w, along: 100)
        (door.span, door.height, window.span, window.height, window.lift) = (40, 50, 80, 30, 60)
        d.add([w, door, window])
        let faces = Solids.picture(of: [d], corner: 0)
        let glass = faces.filter(\.isGlass).flatMap(\.points)
        #expect(abs(glass.map(\.x).max()! - glass.map(\.x).min()! - 80) < 1e-6 && glass.map(\.z).min() == 60 && glass.map(\.z).max() == 90)
        let front = faces.filter { !$0.isGlass && $0.shape == w.id && $0.normal.y > 0.99 && abs($0.points[0].y - 2.25) < 1e-6 }
        let area = front.reduce(0) { $0 + abs(Room.area($1.points.map { Point($0.x, $0.z) })) }
        #expect(abs(area - (200 * 96 - 40 * 50 - 80 * 30)) < 1e-6, "\(area)")
        // Lines all the way around both holes, and around the wall: count their lengths.
        var lines = 0.0
        for f in front { for i in f.points.indices where f.edges[i] { let v = f.points[(i + 1) % f.points.count] - f.points[i]; lines += v.dot(v).squareRoot() } }
        #expect(abs(lines - (2 * (200 + 96) - 40 + 2 * 50 + 40 + 2 * (80 + 30))) < 1e-6, "\(lines)")
    }

    /// Two floors, with a one-story wing to the east that has its own roof.
    private func wing() throws -> [Drawing] {
        var d = Drawing(), up = Drawing()
        try d.addRoom(at: Point(0, 0), width: 200, depth: 220, thickness: 4.5)
        try d.addRoom(at: Point(204.5, 40), width: 130, depth: 140, thickness: 4.5)
        try up.addRoom(at: Point(0, 0), width: 200, depth: 220, thickness: 4.5)
        d.add(d.roofs(at: Point(270, 100), under: up))
        up.add(up.roofs(at: Point(100, 100)))
        return [d, up]
    }

    private func box(_ s: Shape) -> [Double] { [s.a.x, s.a.y, s.b.x, s.b.y].map { ($0 * 100).rounded() / 100 } }

    @Test func oneClickCoversTheHouse() throws {
        var d = try house(.gable)
        d.shapes.removeLast()
        var r = d.roofs(at: Point(50, 50))
        #expect(r.map(box) == [[-4.5, -4.5, 292.5, 208.5]] && r[0].ridgeIsLevel)
        #expect(d.roofs(at: Point(400, 50)).isEmpty)

        // An L: the wing runs into the middle of the main part, with its ridge the other way.
        var l = try ell()
        l.shapes.removeAll { $0.kind == .roof }
        for p in [Point(300, 50), Point(50, 300)] {
            r = l.roofs(at: p)
            #expect(r.map(box) == [[-4.5, -4.5, 364.5, 184.5], [-4.5, 90, 154.5, 349]], "\(r.map(box))")
            #expect(r.map(\.ridgeIsLevel) == [true, false])
        }
        // The same house drawn at a slant.
        l.rotate(Set(l.shapes.map(\.id)), by: 0.3, around: Point(0, 0))
        r = l.roofs(at: Point(50, 50).rotated(by: 0.3))
        #expect(r.count == 2 && r.allSatisfy { abs($0.rotation - 0.3) < 1e-6 })
        #expect(r[0].center.isNear(Point(180, 90).rotated(by: 0.3), 0.01) && abs(r[0].width - 369) < 0.01)

        // Upstairs keeps its part; the wing gets the rest.
        let w = try wing()
        #expect(w[0].shapes.filter { $0.kind == .roof }.map(box) == [[204.5, 35.5, 339, 184.5]], "\(w[0].shapes.last.map(box) ?? [])")
        #expect(w[0].roofs(under: w[1]).map(box) == [[204.5, 35.5, 339, 184.5]])

        // Only the two end walls of an A-frame.
        var ends = cabin()[0]
        ends.shapes.removeAll { $0.kind != .wall }
        r = ends.roofs(at: Point(100, 100))
        #expect(r.map(box) == [[0, 0, 288, 384]] && !r[0].ridgeIsLevel)
        #expect(Drawing().roofs(at: Point(0, 0)).isEmpty)
    }

    @Test func roofsStayOnTheirWalls() throws {
        var d = try house(.gable)
        let id = d.shapes.last!.id, east = try #require(d.shapes.first { $0.kind == .wall && $0.a.x > 280 && $0.b.x > 280 })
        d.move([east.id], by: Point(24, 0))
        #expect(box(d[id]!) == [-4.5, -4.5, 316.5, 208.5])
        let north = try #require(d.shapes.first { $0.kind == .wall && $0.a.y < 0 && $0.b.y < 0 })
        d.set(.length, of: north.id, to: north.length)
        let wide = d[id]!.width
        d.set(.length, of: north.id, to: d[north.id]!.length + 12)
        #expect(abs(d[id]!.width - wide - 12) < 0.01)
        // Rescaled, it still meets the outside of walls that kept their thickness.
        d.rescale(by: 2, around: Point(0, 0))
        let out = d.shapes.filter { $0.kind == .wall }.flatMap(d.outline)
        #expect(abs(d[id]!.b.x - out.map(\.x).max()!) < 0.01 && abs(d[id]!.a.y - out.map(\.y).min()!) < 0.01)
        // One placed somewhere else, or locked, stays there.
        var e = try house(.gable)
        e.update([e.shapes.last!.id]) { $0.a.x = 20; $0.locked = true }
        let was = e.shapes.last!
        e.move([e.shapes.first { $0.kind == .wall }!.id], by: Point(0, -30))
        #expect(e[was.id] == was)
    }

    @Test func slopesAreTypedTheWayBuildersSayThem() {
        let u = UnitSystem.imperial
        for (text, pitch) in [("6/12", 0.5), ("4:12", 1.0 / 3), ("7.5 in 12", 0.625), ("6", 0.5), ("45°", 1), ("45 degrees", 1)] {
            #expect(abs(u.parseSlope(text, degrees: false)! - pitch) < 1e-9, "\(text)")
        }
        #expect(abs(u.parseSlope("60", degrees: true)! - 3.0.squareRoot()) < 1e-9)
        for bad in ["", "steep", "0", "6/0", "90°", "-3/12"] { #expect(u.parseSlope(bad, degrees: false) == nil, "\(bad)") }
        #expect(u.formatSlope(0.5, degrees: false) == "6/12" && u.formatSlope(tan(.pi / 3), degrees: true) == "60°")
        var r = Shape.roof(.gable, Point(0, 0), Point(200, 100))
        r.setRoof(.aFrame)
        #expect(abs(r.pitch - 3.0.squareRoot()) < 1e-9)
        r.setRoof(.gable)
        r.pitch = 0.4
        r.setRoof(.hip)
        #expect(r.pitch == 0.4)
    }

    @Test func thePlanShowsRidgesAndHeadroom() throws {
        // Where the wing meets the main roof, neither runs on under the other.
        let l = try ell(), r = l.shapes.filter { $0.kind == .roof }
        let main = l.roofLines(r[0]), side = l.roofLines(r[1])
        #expect(!(main.eaves + side.eaves).contains { Shape(polygon: [Point(0, 0), Point(360, 0), Point(360, 180), Point(0, 180)]).contains(($0.0 + $0.1) * 0.5, slop: -5) })
        #expect(abs(side.ridges[0].0.y - 105) < 3 || abs(side.ridges[0].1.y - 105) < 3, "\(side.ridges)")   // 80 across is as high as 105 up the main slope... from its far eave
        // Clicking the ridge finds the roof; clicking a room or a wall doesn't.
        let h = try house(.gable), roof = h.shapes.last!
        #expect(h.hit(Point(200, 102), slop: 2)?.id == roof.id && h.hit(Point(200, 60), slop: 2) == nil)
        #expect(h.hit(Point(200, -16.5), slop: 2)?.id == roof.id && h.hit(Point(200, -2), slop: 2)?.kind == .wall)
        // The loft of the cabin: 108 up, plus 60 to stand.
        let lines = Solids.headroom(cabin(), floor: 1, clear: 60)
        #expect(lines.filter(\.isFoot).count == 2 && lines.count == 4)
        for line in lines { #expect(abs(abs(line.a.x - 144) - (144 - (line.isFoot ? 108 : 168) / 3.0.squareRoot())) < 0.01) }
        #expect(Solids.headroom(cabin(), floor: 0, clear: 60).count == 2)
        #expect(Solids.rooms(cabin(), floor: 0).count == 2 && Solids.rooms(cabin(), floor: 1).count == 1)
    }

    /// Compares shadows with rays traced from the spot toward the sun, past every roof and wall.
    @Test func roofShadowsFallWhereTheSunIsBlocked() throws {
        let lights: [Daylight?] = [nil, Daylight(.midday, .between), Daylight(.morning, .winter, latitude: 50, north: 25), Daylight(.afternoon, .summer)]
        for (name, h) in [("cabin", cabin()), ("ell", [try ell()]), ("hip", [try house(.hip)]), ("wing", try wing()), ("loft", lofted())] {
            for (corner, light) in lights.enumerated() {
                let s = Solids.standing(h, corner: corner, light: light, roof: .on), all = s.blocks + s.roofBlocks
                var (lit, dark, wrong) = (0, 0, 0)
                for f in s.faces where !f.isGlass && f.sunlight > 0.01 {
                    let (u, v) = f.axes, p = f.points[0]
                    func flat(_ q: Point3) -> Point { Point((q - p).dot(u), (q - p).dot(v)) }
                    func holds(_ loop: [Point], _ q: Point, _ slack: Double) -> Bool {
                        let t = loop.indices.map { (loop[($0 + 1) % loop.count] - loop[$0]).cross(q - loop[$0]) / max((loop[($0 + 1) % loop.count] - loop[$0]).length, 1e-9) }
                        return t.allSatisfy { $0 > slack } || t.allSatisfy { $0 < -slack }
                    }
                    let own = f.points.map(flat), shade = f.shadows.map { loop in
                        // Corners that all but coincide have no direction between them to test against.
                        let q = loop.map(flat)
                        return q.indices.filter { !q[$0].isNear(q[($0 + 1) % q.count], 1e-4) }.map { q[$0] }
                    }
                    let (x0, x1) = (own.map(\.x).min()!, own.map(\.x).max()!), (y0, y1) = (own.map(\.y).min()!, own.map(\.y).max()!)
                    for i in 0..<9 {
                        for j in 0..<9 {
                            let q = Point(x0 + (x1 - x0) * (Double(i) + 0.43) / 9, y0 + (y1 - y0) * (Double(j) + 0.57) / 9)
                            guard holds(own, q, 0.15) else { continue }
                            let inside = shade.contains { holds($0, q, 0.15) }, near = shade.contains { holds($0, q, -0.15) }
                            guard inside == near else { continue }
                            let from = p + u * q.x + v * q.y + f.normal * 0.05
                            if inside { dark += 1 } else { lit += 1 }
                            if all.contains(where: { $0.stops(from, toward: s.sun) }) != inside { wrong += 1 }
                        }
                    }
                }
                #expect(lit + dark > 500 && dark > 150 && wrong == 0, "\(name) \(corner): \(wrong) wrong of \(lit) lit and \(dark) dark")
            }
        }
    }
}
