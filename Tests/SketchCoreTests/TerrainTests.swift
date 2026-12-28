import Foundation
import Testing
@testable import SketchCore

/// Level places in sloping ground.
struct TerrainTests {
    typealias Shape = SketchCore.Shape
    private func dotted(_ a: Point, _ b: Point, _ kind: Shape.Kind = .rectangle) -> Shape { var s = Shape(kind, a, b); s.style = .dotted; return s }
    /// Falls one inch for every ten, going south, past a house 20 feet square.
    private func hill(_ more: [Shape]) -> Drawing {
        var d = Drawing()
        try! d.addRoom(at: Point(0, 0), width: 240, depth: 240, thickness: 4.5)
        d.add([.grade(at: Point(-100, 0), below: 12), .grade(at: Point(-100, 240), below: 36)] + more)
        return d
    }

    @Test func onlyTheShapeIsLevel() {
        let d = hill([dotted(Point(300, 0), Point(500, 200)), .grade(at: Point(400, 100), below: 20)]), t = Solids.terrain(d, level: 0, slab: 12)
        #expect(d.grades.count == 2 && d.pads.count == 1)
        for (p, z) in [(Point(310, 10), -20.0), (Point(490, 190), -20), (Point(290, 100), -22), (Point(400, 300), -42)] { #expect(abs(t.height(p) - z) < 1e-9, "\(p)") }
        // Without the shape's style there is one mark too many, and the first two still count.
        var plain = d
        plain.update(Set(d.pads.map(\.area.id))) { $0.style = .dashed }
        #expect(plain.pads.isEmpty && plain.grades == d.grades && plain.idleMarks.count == 1)
        // A small one inside a big one lies on top.
        let both = hill([dotted(Point(300, 0), Point(500, 200)), .grade(at: Point(480, 180), below: 20), dotted(Point(320, 20), Point(400, 100), .ellipse), .grade(at: Point(360, 60), below: 30)])
        let u = Solids.terrain(both, level: 0, slab: 12)
        #expect(u.height(Point(360, 60)) == -30 && u.height(Point(480, 180)) == -20 && u.height(Point(322, 22)) == -20)
        let covered = u.pads.flatMap(\.pieces).reduce(0) { $0 + abs(Room.area($1)) }
        #expect(abs(covered - 40000) < 1)
    }

    /// The steps close every gap: where the shape is above the hill they face out, and where it is below, in.
    @Test func stepsCloseTheGaps() {
        let t = Solids.terrain(hill([dotted(Point(300, 0), Point(500, 200)), .grade(at: Point(400, 100), below: 22)]), level: 0, slab: 12)
        let steps = t.steps(beside: [])
        func area(_ s: Sheet) -> Double { var m = Point3(0, 0, 0); for i in s.points.indices { m = m + (s.points[i] - s.points[0]).cross(s.points[(i + 1) % s.points.count] - s.points[0]) }; return m.dot(m).squareRoot() / 2 }
        // Ten inches cut at the uphill side and built up at the other, and two triangles along each of the others.
        let sizes: [Double] = steps.map { area($0.sheet) }, total = sizes.reduce(0, +)
        #expect(abs(total - 6000) < 1, "\(sizes)")
        let north = steps.first { $0.sheet.points.allSatisfy { abs($0.y) < 0.01 } }, south = steps.first { $0.sheet.points.allSatisfy { abs($0.y - 200) < 0.01 } }
        #expect(north!.out.y > 0.9 && south!.out.y > 0.9)
        // Two side by side share one, and there is none against the house.
        let pair = Solids.terrain(hill([dotted(Point(300, 0), Point(400, 200)), .grade(at: Point(350, 100), below: 10), dotted(Point(400, 0), Point(500, 200)), .grade(at: Point(450, 100), below: 40)]), level: 0, slab: 12)
        func along(_ x: Double, _ all: [(sheet: Sheet, out: Point)]) -> Int { all.filter { s in s.sheet.points.allSatisfy { abs($0.x - x) < 0.01 } }.count }
        let shared = along(400, pair.steps(beside: []))
        #expect(shared == 1)
        let house = [Point(100, 0), Point(300, 0), Point(300, 200), Point(100, 200)], left = along(300, t.steps(beside: [house]))
        #expect(left == 0 && along(300, steps) > 0)
    }

    @Test func theGroundStillCoversEverything() {
        // As seen from above, level places take up just what the hill gives up.
        func seen(_ d: Drawing) -> Double { Solids.picture(of: [d], corner: 0).filter(\.isGround).reduce(0) { $0 + abs(Room.area($1.points.map { Point($0.x, $0.y) })) } }
        var bare = hill([dotted(Point(100, 244.5), Point(300, 400)), .grade(at: Point(200, 300), below: 12)])
        let level = seen(bare)
        bare.shapes.removeLast()
        #expect(abs(level - seen(bare)) < 1, "\(level) \(seen(bare))")
    }

    @Test func aDugDriveUncoversTheDoor() throws {
        func house(_ dug: Bool) throws -> ([Drawing], Shape) {
            var low = Drawing(), top = Drawing()
            try low.addRoom(at: Point(0, 0), width: 240, depth: 240, thickness: 4.5)
            top = low
            let south = low.shapes.first { $0.kind == .wall && min($0.a.y, $0.b.y) > 230 }!
            low.add([Shape(.door, on: south, along: 120)])
            if dug { top.add([dotted(Point(60, 244.5), Point(180, 480)), .grade(at: Point(120, 400), below: 108)]) }
            return ([low, top], low.shapes.last!)
        }
        let (buried, a) = try house(false), (open, b) = try house(true)
        let over = Solids.ground(over: a, buried, main: 1, floor: 0) ?? 0, none = Solids.ground(over: b, open, main: 1, floor: 0)
        #expect(over > 80 && none == nil)
        // With the ground whole, the wall in front of the drive is in view and the rest stays hidden.
        func low(_ h: [Drawing]) -> [Face] {
            Solids.picture(of: h, corner: 0, main: 1, ground: .whole).filter { f in
                if f.isEarth || f.isGround || f.normal.z > 0.1 { return false }
                return f.points.contains { $0.z < 40 }
            }
        }
        #expect(low(buried).isEmpty && !low(open).isEmpty)
        let light = Daylight(.midday, .winter)
        let dark = Solids.sunOnFloors(buried, light: light, main: 1)[0][0].share, lit = Solids.sunOnFloors(open, light: light, main: 1)[0][0].share
        #expect(dark == 0 && lit > 0, "\(dark) \(lit)")
        var f = Floor(name: "Floor 1"); f.drawing = open[1]
        let file = SketchFile(setup: Setup(.house), floors: [f])
        #expect(try file.version == 7 && SketchFile(data: file.data()) == file)
    }
}
