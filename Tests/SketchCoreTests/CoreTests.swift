import Foundation
import Testing
@testable import SketchCore

final class CoreTests {
    @Test func readsLengths() {
        let cases: [(String, Double)] = [
            ("12' 6\"", 150), ("12'6", 150), ("12’ 6”", 150), ("12 ft 6 in", 150), ("12.5'", 150),
            ("12' 6 1/2\"", 150.5), ("3 5/16\"", 3.3125), ("3-5/16", 3.3125), ("5/16", 0.3125), ("7", 7), ("1 m", 1000 / 25.4),
        ]
        for (text, inches) in cases { #expect(abs((UnitSystem.imperial.parse(text) ?? -1) - inches) < 1e-9, "\(text)") }
        #expect(abs(UnitSystem.metric.parse("40")! - 400 / 25.4) < 1e-9)
        for bad in ["", "abc", "0", "1/0", "-4", "12 6", "'"] { #expect(UnitSystem.imperial.parse(bad) == nil, "\(bad)") }
    }

    @Test func roundsAndFormats() {
        #expect(UnitSystem.imperial.parse("1.03") == 1)
        let f = UnitSystem.imperial.format
        #expect(f(150) == "12' 6\"")
        #expect(f(144) == "12'")
        #expect(f(144.5) == "12' 0 1/2\"")
        #expect(f(3.3125) == "3 5/16\"")
        #expect(f(11.99) == "1'")
        #expect(UnitSystem.metric.format(3810 / 25.4) == "3.81 m")
        for n in 1...4000 { #expect(UnitSystem.imperial.parse(f(Double(n) / 16)) == Double(n) / 16) }
    }

    @Test func decimalInches() {
        #expect(UnitSystem.decimal.parse("0.1") == 0.1)
        #expect(UnitSystem.decimal.parse("1.2345") == 1.235 || UnitSystem.decimal.parse("1.2345") == 1.234)
        #expect(UnitSystem.decimal.format(0.35) == "0.35\"")
        #expect(UnitSystem.decimal.format(120) == "120\"")
    }

    @Test func everyBundleOpensOnItsOwnSquare() {
        for p in Setup.Project.allCases {
            for u in UnitSystem.allCases {
                var s = Setup(p)
                s.units = u
                #expect(abs(Grid(pointsPerInch: 16 / s.square, units: u).step - s.square) < 1e-9, "\(p) \(u)")
            }
        }
    }

    @Test func joinedLinesStayJoinedAndIgnoreWalls() {
        var d = Drawing()
        d.shapes = [Shape(.line, Point(0, 0), Point(10, 0)), Shape(.line, Point(10, 0), Point(10, 5)), Shape(.wall, Point(10, 0), Point(10, -50))]
        d.set(.length, of: d.shapes[0].id, to: 12)
        #expect(d.shapes[1].a == Point(12, 0))
        #expect(d.shapes[2].a == Point(10, 0))
    }

    @Test func gridGetsFinerWhenZoomedIn() {
        #expect(Grid(pointsPerInch: 32.0 / 12, units: .imperial).step == 6)
        #expect(Grid(pointsPerInch: 200, units: .imperial).step == 1.0 / 16)
        #expect(Grid(pointsPerInch: 0.05, units: .imperial).snap == 12)
    }

    private func room() -> Drawing {
        var d = Drawing()
        let p = [Point(0, 0), Point(120, 0), Point(120, 96), Point(0, 96)]
        d.shapes = (0..<4).map { Shape(.wall, p[$0], p[($0 + 1) % 4]) }
        return d
    }

    private func assertClosed(_ d: Drawing, _ w: Double, _ h: Double) {
        for i in 0..<4 { #expect(d.shapes[i].b.isNear(d.shapes[(i + 1) % 4].a)) }
        for (i, l) in [w, h, w, h].enumerated() { #expect(abs(d.shapes[i].length - l) < 1e-6) }
    }

    @Test func typingAWallLengthKeepsTheRoomClosedAndSquare() {
        var d = room()
        d.set(.length, of: d.shapes[0].id, to: 150)
        assertClosed(d, 150, 96)
        d.set(.length, of: d.shapes[3].id, to: 100)
        assertClosed(d, 150, 100)
    }

    @Test func draggingAWallStretchesItsNeighbours() {
        var d = room()
        d.move([d.shapes[1].id], by: Point(12, 7))
        assertClosed(d, 132, 96)
        var loose = room()
        loose.move([loose.shapes[1].id], by: Point(12, 7), detached: true)
        #expect(loose.shapes[0].length == 120)
        #expect(loose.shapes[1].a == Point(132, 7))
    }

    @Test func rescaleKeepsWallThickness() {
        var d = room()
        d.rescale(by: 1.5, around: Point(0, 0))
        assertClosed(d, 180, 144)
        #expect(d.shapes[0].thickness == 4.5)
    }

    @Test func freeWallEndsAreExactAndJoinedEndsFill() {
        var d = Drawing()
        d.shapes = [Shape(.wall, Point(0, 0), Point(120, 0))]
        #expect(d.outline(of: d.shapes[0]).map(\.x).max() == 120)
        d.shapes.append(Shape(.wall, Point(120, 0), Point(120, 96)))
        #expect(d.outline(of: d.shapes[0]).map(\.x).max() == 122.25)
    }

    @Test func snapping() {
        var d = Drawing()
        d.shapes = [Shape(.wall, Point(0, 0), Point(50.3125, 0))]
        let s = Snapper(grid: 6, reach: 3)
        #expect(s.snap(Point(51, 1), in: d) == Point(50.3125, 0))
        #expect(s.snap(Point(51, 40), in: d) == Point(50.3125, 42))
        #expect(s.snap(Point(80, 0.5), in: d, start: Point(50.3125, 0)) == Point(80.3125, 0))
        d.shapes = [Shape(.line, Point(0, 0), Point(60, 30))]
        let onEdge = s.snap(Point(31, 15), in: d)
        #expect(onEdge.distance(toSegment: Point(0, 0), Point(60, 30)) < 1e-9)
    }

    @Test func movingCatchesOnCorners() {
        var d = Drawing()
        d.shapes = [Shape(.rectangle, Point(0, 0), Point(10, 10)), Shape(.rectangle, Point(40.3, 0), Point(50, 10))]
        let s = Snapper(grid: 6, reach: 2)
        #expect(s.move([d.shapes[0].id], by: Point(29.5, 0.4), in: d).isNear(Point(30.3, 0)))
        #expect(s.move([d.shapes[0].id], by: Point(13, 0.4), in: d) == Point(12, 0))
    }

    @Test func isometricPaperKeepsTrueLengths() {
        let s = Snapper(grid: 6, reach: 0.1, isometric: true), d = Drawing()
        for axis in [30.0, 90, 150, -30] {
            let along = Point(1, 0).rotated(by: axis * .pi / 180) * 25
            #expect(abs(s.snap(along, in: d).length - 24) < 1e-9, "\(axis)")
            #expect(abs(s.straighten(along + Point(0.5, 0.5), from: Point(0, 0), square: false).length - 24) < 1e-9)
        }
        for angle in stride(from: 5.0, to: 360, by: 10) {
            let end = Point(1, 0).rotated(by: angle * .pi / 180) * 50, box = Iso.box(from: Point(0, 0), to: end)
            #expect(box[2].isNear(end))
            #expect(Shape(polygon: box).isDrawable)
        }
    }

    @Test func openingsStayInTheirWall() {
        var d = room()
        let wall = d.shapes[0]
        d.add([Shape(.door, on: wall, along: 40)])
        let door = d.shapes[4].id
        #expect(d[door]!.a == Point(24, 0))
        d.move([door], by: Point(10, 50))
        #expect(d[door]!.a == Point(34, 0))
        d.move([door], by: Point(900, 0))
        #expect(d[door]!.b == Point(120, 0))
        d.set(.width, of: door, to: 30)
        d.move([wall.id], by: Point(0, -12))
        #expect(d[door]!.a.y == -12 && d[door]!.span == 30)
        // Dragging the wall's first corner leaves the door where it is.
        let was = d[door]!.a
        d.moveCorner(0, of: wall.id, to: Point(-24, -12))
        #expect(d[door]!.a.isNear(was))
        d.delete([wall.id])
        #expect(d[door] == nil)
    }

    @Test func rescalingKeepsDoorsRealSized() {
        var d = room()
        d.add([Shape(.door, on: d.shapes[0], along: 60)])
        d.rescale(by: 2, around: Point(120, 0))
        #expect(d.shapes[4].span == 32)
        #expect(d.shapes[4].center.isNear(Point(0, 0)))
    }

    @Test func rotatedBoxesKeepTheirAnchor() {
        var d = Drawing()
        d.shapes = [Shape(.rectangle, Point(0, 0), Point(20, 10))]
        let id = d.shapes[0].id
        d.rotate([id], by: .pi / 6, around: d.shapes[0].center)
        let corner = d[id]!.corners[0]
        d.set(.width, of: id, to: 40)
        #expect(d[id]!.corners[0].isNear(corner, 1e-9) && abs(d[id]!.width - 40) < 1e-9)
        let far = d[id]!.corners[2]
        d.moveCorner(0, of: id, to: Point(-30, -30))
        #expect(d[id]!.corners[2].isNear(far, 1e-9) && d[id]!.corners.contains { $0.isNear(Point(-30, -30), 1e-9) })
    }

    @Test func lockedShapesDontMove() {
        var d = room()
        let id = d.shapes[1].id
        d.update([id]) { $0.locked = true }
        let was = d[id]
        d.set(.length, of: d.shapes[0].id, to: 200)
        d.set(.length, of: id, to: 10)
        #expect(d[id] == was)
    }

    @Test func copiesAreIndependent() {
        var d = room()
        d.add([Shape(.window, on: d.shapes[0], along: 60)])
        let g = UUID()
        d.update(Set(d.shapes.map(\.id))) { $0.group = g }
        let c = Drawing.copies(of: d.shapes)
        #expect(Set(c.map(\.id)).isDisjoint(with: d.shapes.map(\.id)))
        #expect(c[4].host == c[0].id && c[0].group != g && Set(c.map(\.group)).count == 1)
        #expect(d.withGroups([d.shapes[2].id]).count == 5)
    }

    @Test func hitTesting() {
        let l = Shape(polygon: [Point(0, 0), Point(20, 0), Point(20, 10), Point(10, 10), Point(10, 20), Point(0, 20)])
        #expect(l.contains(Point(5, 15), slop: 0) && !l.contains(Point(15, 15), slop: 0))
        let e = Shape(.ellipse, Point(0, 0), Point(20, 10))
        #expect(e.contains(Point(10, 5), slop: 0) && !e.contains(Point(1, 1), slop: 0))
    }

    @Test func filesRoundTrip() throws {
        var f = Floor(name: "Ground")
        f.drawing = room()
        f.drawing.add([Shape(.door, on: f.drawing.shapes[0], along: 40), Shape(polygon: Iso.box(from: Point(0, 0), to: Point(7, 1))),
                       Shape(text: "Kitchen \"new\" é", at: Point(3, 1.0 / 3), textSize: 6, size: Point(30, 8))])
        f.drawing.rotate([f.drawing.shapes[6].id], by: 0.1, around: Point(0, 0))
        let file = SketchFile(setup: Setup(.house), floors: [f, Floor(name: "Upstairs")])
        #expect(try SketchFile(data: file.data()) == file)
    }

    /// A real version 1 file, word for word. If this fails, people's saved drawings no longer open.
    @Test func versionOneFilesStillOpen() throws {
        let file = try SketchFile(data: Data(#"""
        {"version":1,"setup":{"project":"house","units":"imperial","paper":"square","wallThickness":4.5,"look":"asMarked"},
        "floors":[{"id":"7E0C1A52-6B3E-4E0E-9C5B-0A4F3F1B2C3D","name":"Floor 1","drawing":{"shapes":[
        {"id":"7E0C1A52-6B3E-4E0E-9C5B-0A4F3F1B2C31","kind":"wall","a":{"x":0,"y":0},"b":{"x":150,"y":0},"thickness":4.5,"height":96}]}}]}
        """#.utf8))
        #expect(file.setup.paper == .square && file.setup.look == .asMarked && file.floors[0].drawing.shapes[0].length == 150)
        #expect((SketchFile.Problem.damaged as NSError).localizedFailureReason?.contains("damaged") == true)
    }

    @Test func badFilesAreRefused() throws {
        #expect(throws: SketchFile.Problem.self) { try SketchFile(data: Data("hello".utf8)) }
        #expect(throws: SketchFile.Problem.self) { try SketchFile(data: Data(#"{"version":99}"#.utf8)) }
        #expect(throws: SketchFile.Problem.self) { try SketchFile(data: Data(#"{"version":1}"#.utf8)) }
        // A shape missing the optional fields still opens.
        let bare = #"{"id":"7E0C1A52-6B3E-4E0E-9C5B-0A4F3F1B2C3D","kind":"line","a":{"x":0,"y":0},"b":{"x":5,"y":0}}"#
        #expect(try JSONDecoder().decode(Shape.self, from: Data(bare.utf8)).length == 5)
    }

    @Test func insideSizesAndWallFaces() {
        let d = room()
        #expect(d.insideLength(of: d.shapes[0]) == 115.5)
        var free = Drawing()
        free.shapes = [Shape(.wall, Point(0, 0), Point(120, 0))]
        #expect(free.insideLength(of: free.shapes[0]) == nil)
        let c = d.wallFaces.corners
        for p in [Point(2.25, 2.25), Point(117.75, 93.75), Point(-2.25, -2.25)] { #expect(c.contains { $0.isNear(p) }, "\(p)") }
    }

    @Test func threeQuarterHeights() throws {
        var d = room()
        d.add([Shape(.window, on: d.shapes[0], along: 60)])
        d.shapes.append(Shape(.rectangle, Point(30, 30), Point(60, 50)))
        d.shapes[5].height = 30
        let one = Solids.picture(of: [d], corner: 0)
        #expect(one.flatMap(\.points).map(\.z).max() == 96)
        #expect(one.filter { $0.shape == d.shapes[5].id }.flatMap(\.points).map(\.z).max() == 30)
        let glass = one.filter(\.isGlass).flatMap(\.points).map(\.z)
        #expect(glass.min() == 32 && glass.max() == 80)
        let two = try #require(Solids.picture(of: [d, d], corner: 2).flatMap(\.points).map(\.z).max())
        #expect(abs(two - (96 + 12 + 96)) < 1e-6, "\(two)")
    }

    /// Compares the painted order with a direct check of which face is nearest, at many spots and from all four corners.
    @Test func threeQuarterViewHidesWhatItShould() {
        var d = room()
        d.add([Shape(.wall, Point(60, 0), Point(60, 96)), Shape(.door, on: d.shapes[2], along: 40), Shape(.window, on: d.shapes[1], along: 48)])
        var l = Shape(polygon: [Point(10, 10), Point(50, 10), Point(50, 25), Point(25, 25), Point(25, 60), Point(10, 60)])
        l.height = 36
        var e = Shape(.ellipse, Point(70, 30), Point(105, 65))
        e.height = 29
        var r = Shape(.rectangle, Point(30, 40), Point(55, 80))
        r.rotation = 0.4
        r.height = 20
        d.shapes += [l, e, r]
        func covers(_ f: Face, _ p: Point) -> Bool {
            let o = f.outline
            let t = o.indices.map { (o[($0 + 1) % o.count] - o[$0]).cross(p - o[$0]) / max((o[($0 + 1) % o.count] - o[$0]).length, 1e-9) }
            return t.allSatisfy { $0 > 0.01 } || t.allSatisfy { $0 < -0.01 }
        }
        func nearness(_ f: Face, _ p: Point) -> Double {
            // The sight line through p: (x, y, 0) + k(1, 1, 1).
            let u = p.x / cos(.pi / 6), base = Point3(p.y + u / 2, p.y - u / 2, 0)
            return f.normal.dot(f.points[0] - base) / f.normal.dot(Solids.viewer)
        }
        for corner in 0..<4 {
            let faces = Solids.picture(of: [d, d], corner: corner), all = faces.flatMap(\.outline)
            let (x0, x1) = (all.map(\.x).min()!, all.map(\.x).max()!), (y0, y1) = (all.map(\.y).min()!, all.map(\.y).max()!)
            var checked = 0, wrong = 0
            for i in 0..<45 {
                for j in 0..<45 {
                    let p = Point(x0 + (x1 - x0) * (Double(i) + 0.37) / 45, y0 + (y1 - y0) * (Double(j) + 0.61) / 45)
                    let over = faces.filter { covers($0, p) }
                    guard let last = over.last else { continue }
                    checked += 1
                    if nearness(last, p) < over.map({ nearness($0, p) }).max()! - 0.01 { wrong += 1 }
                }
            }
            #expect(checked > 500 && wrong == 0, "corner \(corner): \(wrong) of \(checked)")
        }
    }

    /// Compares each shadow with a ray from the spot toward the sun.
    @Test func shadowsFallWhereTheSunIsBlocked() throws {
        var d = room()
        d.add([Shape(.wall, Point(60, 0), Point(60, 96)), Shape(.door, on: d.shapes[2], along: 40), Shape(.window, on: d.shapes[1], along: 48)])
        var r = Shape(.rectangle, Point(20, 30), Point(45, 60))
        (r.rotation, r.height) = (0.4, 30)
        d.add([r, .stairs(at: Point(75, 5), width: 30, run: 80, up: .north)])
        let real: [Daylight?] = [nil, Daylight(.midday, .between), Daylight(.morning, .winter, latitude: 50, north: 25), Daylight(.afternoon, .summer, latitude: -30)]
        for (corner, light) in Array(0..<4).map({ ($0, nil) }) + real.enumerated().map({ ($0, $1) }) {
            let s = Solids.standing([d, d], corner: corner, light: light)
            let ceiling = light == nil ? Double.infinity : s.bases[1] + 96
            var (lit, dark, wrong) = (0, 0, 0)
            for f in s.faces where !f.isGlass && f.sunlight > 0.01 && f.points.allSatisfy({ $0.z < ceiling + 0.01 }) {
                let (u, v) = f.axes, p = f.points[0]
                func flat(_ q: Point3) -> Point { Point((q - p).dot(u), (q - p).dot(v)) }
                func holds(_ loop: [Point], _ q: Point, _ slack: Double) -> Bool {
                    let t = loop.indices.map { (loop[($0 + 1) % loop.count] - loop[$0]).cross(q - loop[$0]) / max((loop[($0 + 1) % loop.count] - loop[$0]).length, 1e-9) }
                    return t.allSatisfy { $0 > slack } || t.allSatisfy { $0 < -slack }
                }
                let own = f.points.map(flat), shade = f.shadows.map { $0.map(flat) }
                let (x0, x1) = (own.map(\.x).min()!, own.map(\.x).max()!), (y0, y1) = (own.map(\.y).min()!, own.map(\.y).max()!)
                for i in 0..<9 {
                    for j in 0..<9 {
                        let q = Point(x0 + (x1 - x0) * (Double(i) + 0.43) / 9, y0 + (y1 - y0) * (Double(j) + 0.57) / 9)
                        guard holds(own, q, 0.1) else { continue }
                        let inside = shade.contains { holds($0, q, 0.1) }, near = shade.contains { holds($0, q, -0.1) }
                        guard inside == near else { continue }  // on a shadow's very edge
                        let from = p + u * q.x + v * q.y + f.normal * 0.05
                        let blocked = s.blocks.contains { b in
                            // The stretch of the ray that is between the block's heights, and inside each of its sides.
                            var (t0, t1) = (max(0, (b.from - from.z) / s.sun.z), (b.to - from.z) / s.sun.z)
                            let way = Room.area(b.loop) > 0 ? 1.0 : -1
                            for k in b.loop.indices {
                                let c = b.loop[k], side = (b.loop[(k + 1) % b.loop.count] - c) * way
                                let start = side.cross(Point(from.x, from.y) - c), slope = side.cross(Point(s.sun.x, s.sun.y))
                                if abs(slope) < 1e-12 { if start <= 0 { return false } } else if slope > 0 { t0 = max(t0, -start / slope) } else { t1 = min(t1, -start / slope) }
                            }
                            return t1 - t0 > 1e-6
                        }
                        if inside { dark += 1 } else { lit += 1 }
                        if blocked != inside { wrong += 1 }
                    }
                }
            }
            #expect(lit > 200 && dark > 200 && wrong == 0, "corner \(corner): \(wrong) wrong of \(lit) lit and \(dark) dark")
        }
    }

    @Test func floorsFillTheHouseAndOpenForStairs() throws {
        var d = Drawing(), up = Drawing()
        for i in 0..<2 {
            var f = Drawing()
            try f.addRoom(at: Point(0, 0), width: 144, depth: 200, thickness: 4.5)
            if i == 0 { f.add([.stairs(at: Point(50, 40), up: .north)]); d = f } else { up = f }
        }
        #expect(d.footprints.count == 1 && abs(Room.area(d.footprints[0]) - 153 * 209) < 0.01)
        func top(_ z: Double, _ faces: [Face]) -> Double {
            faces.filter { !$0.isGround && $0.isLevelGround && $0.points.allSatisfy { abs($0.z - z) < 1e-6 } }.reduce(0) { $0 + abs(Room.area($1.points.map { Point($0.x, $0.y) })) }
        }
        let both = Solids.picture(of: [d, up], corner: 1)
        #expect(abs(top(0, both) - 153 * 209) < 0.1)
        // The stairs climb 9 feet, so that is where the next floor is, less the opening.
        #expect(abs(top(108, both) - (153 * 209 - 36 * 130)) < 0.1)
        #expect(abs(top(0, Solids.picture(of: [d, up], only: 1, corner: 0)) - (153 * 209 - 36 * 130)) < 0.1)
        #expect(Solids.picture(of: [Drawing()], corner: 0).isEmpty)
    }

    @Test func uprightLinesShowOnlyWhereTheHouseTurns() throws {
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 100, depth: 100, thickness: 4)
        try d.addRoom(at: Point(104, 0), width: 80, depth: 100, thickness: 4)
        let walls = Set(d.shapes.map(\.id))
        for corner in 0..<4 {
            var spots: Set<String> = []
            for f in Solids.picture(of: [d], corner: corner) where walls.contains(f.shape) && !f.isLevelGround {
                for i in f.points.indices where f.edges[i] {
                    let (p, q) = (f.points[i], f.points[(i + 1) % f.points.count])
                    if abs(p.z - q.z) > 1 { spots.insert("\(Int(p.x.rounded())) \(Int(p.y.rounded()))") }
                }
            }
            // Three of the four outer corners can be seen, and nothing where the rooms meet.
            #expect(spots.count == 3, "\(spots)")
        }
    }

    @Test func theSunIsWhereItShouldBe() {
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.1 }
        // Noon height is 90 less the latitude, give or take the tilt of the Earth.
        #expect(near(Daylight(.midday, .summer).height, 73.44) && near(Daylight(.midday, .between).height, 50) && near(Daylight(.midday, .winter).height, 26.56))
        #expect(near(Daylight(.midday, .winter).bearing, 180) && near(Daylight(.morning, .between).bearing, 122.7) && near(Daylight(.afternoon, .between).bearing, 237.3))
        #expect(near(Daylight(.midday, .summer, latitude: -40).height, 73.44) && near(Daylight(.midday, .winter, latitude: -40).bearing, 0))
        for latitude in stride(from: -90.0, through: 90, by: 15) {
            for time in Daylight.Time.allCases { for season in Daylight.Season.allCases {
                let l = Daylight(time, season, latitude: latitude, north: 33)
                #expect(l.height > 3 && abs(l.sun.dot(l.sun) - 1) < 1e-9, "\(l)")
            } }
        }
        // Page: x right, y down. Noon sun is from true south, wherever that is on the page.
        let up = Daylight(.midday, .between).sun, right = Daylight(.midday, .between, north: 90).sun
        #expect(abs(up.x) < 1e-9 && up.y > 0.5 && right.x < -0.5 && abs(right.y) < 1e-9)
    }

    @Test func sunGetsInOnlyThroughOpenings() throws {
        func share(_ side: Int?, _ light: Daylight) throws -> Double {
            var d = Drawing()
            try d.addRoom(at: Point(0, 0), width: 144, depth: 144, thickness: 4.5)
            if let side {
                let wall = try #require(d.shapes.first { [$0.a, $0.b].allSatisfy { side > 0 ? $0.y > 100 : $0.y < 20 } })
                d.add([Shape(.window, on: wall, along: wall.length / 2)])
            }
            let rooms = Solids.sunOnFloors([d], light: light)[0]
            return try #require(rooms.first).share
        }
        #expect(try share(nil, Daylight(.midday, .summer)) == 0)
        let (summer, between, winter) = (try share(1, Daylight(.midday, .summer)), try share(1, Daylight(.midday, .between)), try share(1, Daylight(.midday, .winter)))
        #expect(between > summer && winter > summer && winter > 0.02, "\(summer) \(between) \(winter)")
        #expect(try share(-1, Daylight(.midday, .winter)) == 0)
        // The same window faces the noon sun once the house is turned around, or south of the equator.
        #expect(try share(-1, Daylight(.midday, .winter, north: 180)) > 0.02)
        #expect(try share(-1, Daylight(.midday, .winter, latitude: -40)) > 0.02)
    }

    @Test func realSunShadowsStayPutAsTheViewTurns() {
        let d = room(), light = Daylight(.morning, .between, north: 20)
        for corner in 0..<4 {
            let s = Solids.standing([d], corner: corner, light: light), way = Solids.onScreen(Point(light.sun.x, light.sun.y), corner: corner)
            #expect(Face.project(Point3(s.sun.x, s.sun.y, 0)).isNear(way))
        }
    }
}
