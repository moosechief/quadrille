import Foundation
import Testing
@testable import SketchCore

@Suite struct GroundTests {
    /// A room on each of two floors, 20' x 16', with a window in the south wall of each.
    private func house(_ marks: [SketchCore.Shape] = []) throws -> [Drawing] {
        var f = Drawing()
        try f.addRoom(at: Point(0, 0), width: 240, depth: 192, thickness: 4.5)
        let south = try #require(f.shapes.first { $0.kind == .wall && $0.a.y > 180 && $0.b.y > 180 })
        f.add([Shape(.window, on: south, along: 120)])
        var top = f
        top.add(marks)
        return [f, top]
    }
    private let north = Point(120, -4.5), south = Point(120, 196.5)

    @Test func marksMakeAPlane() {
        var d = Drawing()
        #expect(Solids.grade(d, level: 100, slab: 12).height(Point(50, 70)) == 88)
        d.add([.grade(at: Point(0, 0), below: 48)])
        #expect(Solids.grade(d, level: 100, slab: 12).height(Point(500, 70)) == 52)
        // Straight from one to the other, on past both, and the same all the way across.
        d.add([.grade(at: Point(30, 40), below: 98)])
        let g = Solids.grade(d, level: 100, slab: 12)
        for (p, z) in [(Point(0, 0), 52.0), (Point(30, 40), 2), (Point(15, 20), 27), (Point(-30, -40), 102), (Point(-40, 30), 52)] { #expect(abs(g.height(p) - z) < 1e-9) }
        // Too close together to say which way it slopes.
        d.shapes[1].a = Point(5, 0); d.shapes[1].b = Point(5, 0)
        #expect(Solids.grade(d, level: 100, slab: 12).slope == Point(0, 0))
    }

    @Test func aFloorBelowIsUnderground() throws {
        let h = try house(), window = try #require(h[0].shapes.first { $0.isOpening })
        #expect(Solids.isSunk(h, main: 1) && !Solids.isSunk(h, main: 0) && !Solids.isSunk([h[1]], main: 0))
        let over = Solids.ground(over: window, h, main: 1, floor: 0) ?? 0
        #expect(over >= window.height)
        #expect(Solids.ground(over: window, h, main: 1, floor: 1) == nil)
        for corner in 0..<4 {
            // Whole ground shows nothing of the basement, and broken away it shows all of its near walls.
            let whole = Solids.picture(of: h, corner: corner, main: 1, ground: .whole), cut = Solids.picture(of: h, corner: corner, main: 1)
            let ground = whole.first(where: \.isGround), level = try #require(ground?.points.first?.z)
            #expect(whole.allSatisfy { $0.isEarth || $0.points.allSatisfy { $0.z > level - 0.1 } })
            #expect(cut.contains { !$0.isEarth && !$0.isGround && $0.points.contains { $0.z < level - 90 } })
        }
    }

    /// Nothing about the picture changes for a house without a basement or marks.
    @Test func noBasementNoEarth() throws {
        let h = try house()
        for ground in GroundView.allCases {
            let f = Solids.picture(of: h, corner: 0, main: 0, ground: ground)
            #expect(!f.contains(where: \.isEarth) && f.contains(where: \.isGround))
        }
    }

    @Test func aHillsideLeavesOneSideOpen() throws {
        let h = try house([.grade(at: north, below: 6), .grade(at: south, below: 120)]), window = try #require(h[0].shapes.first { $0.isOpening })
        #expect(Solids.isSunk(h, main: 1) && Solids.ground(over: window, h, main: 1, floor: 0) == nil)
        #expect(abs(Solids.groundBelow(h, main: 1, at: (north + south) * 0.5) - 63) < 1e-9)
        // Half-way: the note says how far.
        let half = try house([.grade(at: north, below: 48)]), found = Solids.ground(over: window, half, main: 1, floor: 0), over = try #require(found)
        #expect(over > 0 && over < window.height, "\(over)")
    }

    /// The far walls and the floor of a walk-out still show through its windows when the ground is whole.
    @Test func roomsShowThroughAWalkOutsWindows() throws {
        let h = try house([.grade(at: north, below: 6), .grade(at: south, below: 120)])
        for corner in 0..<4 {
            func inside(_ g: GroundView) -> Double {
                Solids.picture(of: h, corner: corner, main: 1, ground: g).filter { f in !f.isGround && !f.isEarth && !f.isInk && f.points.allSatisfy { abs($0.z) < 1e-6 } }
                    .reduce(0) { $0 + abs(Room.area($1.points.map { Point($0.x, $0.y) })) }
            }
            #expect(inside(.whole) > 40000 && abs(inside(.whole) - inside(.cutaway)) < 1, "\(corner)")
        }
    }

    @Test func groundKeepsTheSunOut() throws {
        let light = Daylight(.midday, .winter)
        func share(_ marks: [SketchCore.Shape]) throws -> [Double] { Solids.sunOnFloors(try house(marks), light: light, main: 1).map { $0[0].share } }
        let buried = try share([]), hill = try share([.grade(at: north, below: 6), .grade(at: south, below: 120)])
        let open = Solids.sunOnFloors(try house(), light: light, main: 0).map { $0[0].share }
        #expect(buried[0] == 0 && buried[1] > 0.02 && abs(buried[1] - open[1]) < 1e-9, "\(buried) \(open)")
        #expect(abs(hill[0] - open[0]) < 0.005 && hill[0] > 0.02, "\(hill) \(open)")
    }

    @Test func filesRememberTheGround() throws {
        var file = SketchFile(setup: Setup(.house), floors: [Floor(name: "Cellar", below: true), Floor(name: "Floor 1")])
        file.floors[1].drawing.add([.grade(at: Point(5, 6), below: -18)])
        let back = try SketchFile(data: file.data())
        #expect(back.floors == file.floors && back.floors.main == 1 && back.floors[1].drawing.grades[0].lift == -18)
        // Files from before say it only by name.
        let old = SketchFile(setup: Setup(.house), floors: [Floor(name: "Basement"), Floor(name: "Floor 1")])
        let text = String(decoding: try old.data(), as: UTF8.self)
        let bare = text.replacingOccurrences(of: #"\s*"below"\s*:\s*(true|false)\s*,"#, with: "", options: .regularExpression)
        let opened = try SketchFile(data: Data(bare.utf8))
        #expect(bare != text && opened.floors.main == 1)
    }

    @Test func depthsCanBeNothingOrLess() {
        let u = UnitSystem.imperial
        #expect(u.parseSigned("4'") == 48 && u.parseSigned("-1' 6\"") == -18 && u.parseSigned("0") == 0 && u.parseSigned("0'") == 0 && u.parseSigned("abc") == nil)
        for v in [48.0, -18, 0] { #expect(u.parseSigned(u.formatSigned(v)) == v) }
    }
}
