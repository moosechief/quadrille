import Foundation
import Testing
@testable import SketchCore

@Suite struct RoomTests {
    private func label(_ name: String, _ d: inout Drawing, _ p: Point) { d.add([Shape(text: name, at: p, textSize: 8, size: Point(20, 8))]) }

    /// Kitchen, with a dining room to the east and a hall under both.
    private func plan() throws -> Drawing {
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 144, depth: 168, thickness: 4.5)
        label("Kitchen", &d, Point(60, 80))
        let kitchen = d.rooms[0]
        try d.addRoom(at: d.corner(beside: kitchen, .east, align: 0, shift: 0, width: 120, depth: 168), width: 120, depth: 168, thickness: 4.5)
        label("Dining", &d, Point(200, 80))
        try d.addRoom(at: d.corner(beside: kitchen, .south, align: 0, shift: 0, width: 268.5, depth: 42), width: 268.5, depth: 42, thickness: 4.5)
        label("Hall", &d, Point(100, 190))
        return d
    }

    private func room(_ name: String, _ d: Drawing) throws -> Room { try #require(d.rooms.first { $0.name == name }) }

    @Test func roomsKeepTheirInsideSizesAndShareWalls() throws {
        let d = try plan()
        #expect(d.rooms.map(\.name) == ["Kitchen", "Dining", "Hall"])
        for (name, w, h) in [("Kitchen", 144.0, 168.0), ("Dining", 120, 168), ("Hall", 268.5, 42)] {
            let r = try room(name, d)
            #expect(abs(r.width - w) < 0.001 && abs(r.depth - h) < 0.001 && r.isBox)
        }
        // Four, then three (one shared), then three (the top is two walls already there).
        #expect(d.shapes.filter { $0.kind == .wall }.count == 10)
        #expect(d.shapes.allSatisfy { !$0.settled })
    }

    @Test func overlapsAreRefused() throws {
        var d = try plan()
        let before = d
        #expect(throws: Drawing.Refusal.self) { try d.addRoom(at: Point(100, 20), width: 100, depth: 100, thickness: 4.5) }
        #expect(throws: Drawing.Refusal.self) { try d.addRoom(at: Point(20, 20), width: 50, depth: 50, thickness: 4.5) }
        #expect(throws: Drawing.Refusal.self) { try d.addRoom(at: Point(-50, -50), width: 900, depth: 900, thickness: 4.5) }
        #expect(d == before)
    }

    @Test func aThickWallCanBeShared() throws {
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 100, depth: 100, thickness: 8)
        label("A", &d, Point(40, 40))
        try d.addRoom(at: d.corner(beside: d.rooms[0], .west, align: 1, shift: -10, width: 50, depth: 60), width: 50, depth: 60, thickness: 4.5)
        let other = try #require(d.rooms.first { $0.name.isEmpty })
        #expect(abs(other.width - 50) < 0.001 && abs(other.depth - 60) < 0.001 && abs(other.max.y - 90) < 0.001)
    }

    @Test func doorsGoWhereTheyAreAsked() throws {
        var d = try plan()
        let (kitchen, hall) = (try room("Kitchen", d), try room("Hall", d))
        let door = try d.addOpening(.door, in: hall, .north, to: kitchen, width: 32)
        #expect(abs(door.center.x - 72) < 0.001 && door.span == 32)
        // It opens into the hall, hinged at the west end, whichever way its wall was drawn.
        let n = Point(door.a.y - door.b.y, door.b.x - door.a.x) * (door.swing & 2 == 0 ? 1 : -1)
        #expect(n.y > 0)
        #expect((door.swing & 1 == 0 ? door.a : door.b).x < door.center.x)
        let window = try d.addOpening(.window, in: kitchen, .west, near: 12, width: 36)
        #expect(abs(min(window.a.y, window.b.y) - 12) < 0.001)
        #expect(throws: Drawing.Refusal.self) { try d.addOpening(.door, in: kitchen, .west, near: 20, width: 32) }  // on the window
        #expect(throws: Drawing.Refusal.self) { try d.addOpening(.door, in: kitchen, .west, near: 150, width: 32) }  // off the end
        #expect(throws: Drawing.Refusal.self) { try d.addOpening(.door, in: hall, .north, near: 130, width: 32) }  // where the kitchen ends
        #expect(throws: Drawing.Refusal.self) { try d.addOpening(.door, in: hall, .south, to: kitchen, width: 32) }
    }

    @Test func movingAWallTradesSpaceBetweenRooms() throws {
        var d = try plan()
        try d.moveWall(.east, of: room("Kitchen", d), by: 24)
        #expect(try abs(room("Kitchen", d).width - 168) < 0.001)
        #expect(try abs(room("Dining", d).width - 96) < 0.001)
        #expect(try abs(room("Hall", d).width - 268.5) < 0.001)
        let before = d
        #expect(throws: Drawing.Refusal.self) { try d.moveWall(.east, of: room("Kitchen", d), by: 200) }
        #expect(d == before)
    }

    @Test func aWallLeavesLinedUpNeighboursStraight() throws {
        for by in [24.0, -24] {
            for hall in [144.0, 268.5] {
                var d = Drawing()
                try d.addRoom(at: Point(0, 0), width: 144, depth: 168, thickness: 4.5)
                label("Kitchen", &d, Point(60, 80))
                try d.addRoom(at: d.corner(beside: d.rooms[0], .south, align: 0, shift: 0, width: hall, depth: 42), width: hall, depth: 42, thickness: 4.5)
                label("Hall", &d, Point(60, 190))
                try d.moveWall(.east, of: room("Kitchen", d), by: by)
                #expect(d.shapes.filter { $0.kind == .wall }.allSatisfy { $0.a.x == $0.b.x || $0.a.y == $0.b.y })
                #expect(try abs(room("Kitchen", d).width - 144 - by) < 0.001)
                #expect(try abs(room("Hall", d).width - hall) < 0.001)
            }
        }
        // A door in the wall that would be shortened is in the way.
        var d = try plan()
        try d.addOpening(.window, in: room("Dining", d), .north, near: 4, width: 36)
        let before = d
        #expect(throws: Drawing.Refusal.self) { try d.moveWall(.east, of: room("Kitchen", d), by: 24) }
        #expect(d == before)
    }

    @Test func looseWallsAndOddShapesAreHandled() throws {
        var d = try plan()
        // A stub sticking into the kitchen closes nothing in; taking out the shared wall joins two rooms.
        d.add([Shape(.wall, Point(-2.25, 60), Point(40, 60))])
        #expect(try d.rooms.count == 3 && abs(room("Kitchen", d).width - 144) < 0.001)
        let shared = try #require(d.walls(.east, at: 144, from: 0, to: 168).first)
        d.delete([shared.id])
        #expect(d.rooms.map(\.name) == ["Kitchen / Dining", "Hall"])
        var bent = Drawing()
        let p = [Point(0, 0), Point(100, 0), Point(100, 50), Point(50, 50), Point(50, 100), Point(0, 100)]
        bent.add(zip(p, p.dropFirst() + p.prefix(1)).map { Shape(.wall, $0, $1) })
        let r = try #require(bent.rooms.first)
        #expect(bent.rooms.count == 1 && !r.isBox && abs(r.width - 95.5) < 0.001)
        #expect(abs(r.area - (95.5 * 95.5 - 50 * 50)) < 0.001)
    }

    @Test func stairsClimbTheRightWay() {
        for (up, d) in [(Side.north, Point(0, -1)), (.east, Point(1, 0)), (.south, Point(0, 1)), (.west, Point(-1, 0))] {
            var s = Shape.stairs(at: Point(0, 0), up: up)
            #expect((s.path(1) - s.path(0)).isNear(d * 130) && s.run == 130 && s.risers == 14)
            // Turning the box turns the climb with it, and every step is seen from some corner.
            s.rotate(by: .pi / 2, around: s.center)
            #expect((s.path(1) - s.path(0)).isNear(Point(-d.y, d.x) * 130))
            var one = Drawing()
            one.add([s])
            for corner in 0..<4 {
                let faces = Solids.picture(of: [one], corner: corner)
                #expect(faces.flatMap(\.points).map(\.z).max()! < 108)
                #expect(faces.count >= 13 * 2)
            }
        }
    }
}
