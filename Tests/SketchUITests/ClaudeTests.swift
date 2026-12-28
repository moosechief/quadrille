import AppKit
import SwiftUI
import Testing
@testable import SketchCore
@testable import SketchUI

/// What Claude can do to a drawing, and the way its requests arrive.
@MainActor @Suite(.serialized)
struct ClaudeTests {
    private let editor = Editor(showsStart: false)
    init() {
        editor.canvasSize = CGSize(width: 1100, height: 720)
        editor.start(Setup(.house))
    }

    @discardableResult
    private func run(_ tool: String, _ a: [String: Any] = [:]) throws -> String { try ClaudeTools.run(tool, a, on: editor, called: "Test").text }

    private func plan() throws {
        try run("add_rooms", ["rooms": [
            ["name": "Kitchen", "width": "12 ft", "depth": "14 ft"],
            ["name": "Dining", "width": "10 ft 6 in", "depth": "14 ft", "next_to": "Kitchen", "side": "east"],
            ["name": "Hall", "width": "12 ft", "depth": "3 ft 6 in", "next_to": "kitchen", "side": "south"],
        ]])
        try run("add_openings", ["openings": [
            ["type": "door", "room": "Kitchen", "side": "south", "to": "Hall"],
            ["type": "window", "room": "Kitchen", "side": "north", "width": "4 ft"],
        ]])
    }

    private func refusal(_ tool: String, _ a: [String: Any]) -> String {
        let before = editor.drawing
        do { try run(tool, a); return "" } catch {
            #expect(editor.drawing == before)
            return error.localizedDescription
        }
    }

    @Test func roomsArriveInPencilAndReadBack() throws {
        try plan()
        let said = try run("get_drawing")
        #expect(said.contains("- Kitchen: 12' x 14', 168 sq ft, northwest inside corner (0, 0)\n"))
        #expect(said.contains("- Dining: 10' 6\" x 14'") && said.contains("NO DOOR"))
        #expect(said.contains("between Hall and Kitchen") || said.contains("between Kitchen and Hall"))
        #expect(said.contains("opens into Kitchen") && said.contains("4' wide, between"))
        #expect(editor.drawing.shapes.allSatisfy { !$0.settled })
        // One call, one step back.
        editor.undo()
        #expect(!editor.drawing.shapes.contains(where: \.isOpening) && editor.drawing.rooms.count == 3)
        editor.undo()
        #expect(editor.drawing.shapes.isEmpty)
    }

    @Test func changesByHandAreReadBack() throws {
        try plan()
        let wall = try #require(editor.drawing.shapes.first { $0.kind == .wall && abs($0.a.x - 146.25) < 0.01 && abs($0.b.x - 146.25) < 0.01 })
        editor.edit { $0.move([wall.id], by: Point(12, 0)) }
        #expect(try run("get_drawing").contains("- Kitchen: 13' x 14'"))
        #expect(try run("get_drawing").contains("- Dining: 9' 6\" x 14'"))
    }

    @Test func badRequestsChangeNothing() throws {
        try plan()
        #expect(refusal("add_rooms", ["rooms": [["name": "Bath", "width": "8", "depth": "5 ft", "next_to": "Hall", "side": "south"]]]).contains("unit"))
        #expect(refusal("add_rooms", ["rooms": [["name": "Bath", "width": "8 ft", "depth": "5 ft", "next_to": "Hall", "side": "south"],
                                                ["name": "Den", "width": "8 ft", "depth": "5 ft", "x": "2 ft", "y": "2 ft"]]]).contains("Number 2 in the list (Den)"))
        #expect(refusal("add_rooms", ["rooms": [["name": "Hall", "width": "8 ft", "depth": "5 ft"]]]).contains("already"))
        #expect(refusal("add_openings", ["openings": [["type": "door", "room": "Attic", "side": "south"]]]).contains("Kitchen"))
        #expect(refusal("remove", ["ids": ["nothing"]]).contains("no single thing"))
        #expect(refusal("remove", [:]).contains("Give ids"))
        #expect(refusal("draw_a_horse", [:]).contains("no tool"))
        #expect(try ClaudeTools.length(["a": "-2 ft 6 in"], "a", signed: true) == -30)
        #expect(try ClaudeTools.length(["a": "0 ft"], "a", signed: true) == 0)
        #expect(try ClaudeTools.length(["a": 0], "a", signed: true) == 0)
        #expect(abs(try ClaudeTools.length(["a": "3 m"], "a")! - 118.11) < 0.01)
    }

    @Test func settledPartsNeedThePersonsWord() throws {
        try plan()
        editor.selectAll()
        editor.toggleSettled()
        #expect(refusal("move_wall", ["room": "Kitchen", "side": "east", "by": "1 ft"]).contains("settled"))
        #expect(refusal("remove", ["rooms": ["Dining"]]).contains("settled"))
        try run("move_wall", ["room": "Kitchen", "side": "east", "by": "1 ft", "person_asked": true])
        #expect(try run("get_drawing").contains("- Kitchen: 13' x 14'"))
    }

    @Test func removingARoomLeavesItsNeighboursWhole() throws {
        try plan()
        try run("remove", ["rooms": ["Kitchen"]])
        #expect(editor.drawing.rooms.map(\.name).sorted() == ["Dining", "Hall"])
        #expect(!editor.drawing.shapes.contains { $0.kind == .window })
    }

    @Test func floorsLineUpAndAreFoundByName() throws {
        try run("add_rooms", ["rooms": [["name": "Living", "width": "20 ft", "depth": "14 ft", "x": "3 ft", "y": "-2 ft"],
                                        ["name": "Stairs", "width": "3 ft 6 in", "depth": "14 ft", "next_to": "Living", "side": "east"]]])
        #expect(try run("add_floor", ["name": "Upstairs"]).contains("- Floor 1, below: Living 20' x 14' at (3', -2'); Stairs 3' 6\" x 14'"))
        // The first room lands over the corner of the house below, and names can repeat between floors.
        try run("add_rooms", ["floor": "upstairs", "rooms": [["name": "Bedroom", "width": "20 ft", "depth": "14 ft"],
                                                             ["name": "Stairs", "width": "3 ft 6 in", "depth": "14 ft", "next_to": "Bedroom", "side": "east"]]])
        let stairs = editor.floors.map { $0.drawing.rooms.first { $0.name == "Stairs" }!.min }
        #expect(editor.floors.count == 2 && stairs[0].isNear(stairs[1]))
        // Working on another floor brings it into view; reading one doesn't.
        try run("add_openings", ["floor": "Floor 1", "openings": [["type": "door", "room": "Stairs", "side": "west", "to": "Living"]]])
        #expect(editor.floor == 0 && editor.floors[1].drawing.shapes.allSatisfy { !$0.isOpening })
        #expect(try run("get_drawing", ["floor": "Upstairs"]).contains("- Bedroom: 20' x 14'") && editor.floor == 0)
        #expect(refusal("get_drawing", ["floor": "Attic"]).contains("\"Floor 1\", \"Upstairs\""))
        #expect(refusal("add_floor", ["name": "upstairs"]).contains("already"))
        try run("add_floor", ["position": "below"])
        #expect(editor.floors.map(\.name) == ["Basement", "Floor 1", "Upstairs"])
        editor.undo()
        #expect(editor.floors.count == 2)
        let png = try #require(try ClaudeTools.run("get_picture", ["floor": "Upstairs"], on: editor, called: "Test").picture)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("upstairs.png")) }
    }

    @Test func stairsFitTheirRoomAndLandUpstairs() throws {
        try run("add_rooms", ["rooms": [["name": "Hall", "width": "4 ft", "depth": "17 ft"]]])
        try run("add_floor", ["name": "Upstairs"])
        try run("add_rooms", ["rooms": [["name": "Landing", "width": "4 ft", "depth": "17 ft"]]])
        let said = try run("add_stairs", ["floor": "Floor 1", "room": "Hall", "up": "north"])
        #expect(said.contains("climbs 9' toward the north, from (2', 13' 11\") to (2', 3' 1\"), 3' wide, in Hall; 14 steps, 7 11/16\" high and 10\" deep; steps off into Landing on Upstairs"))
        #expect(refusal("add_stairs", ["room": "Hall", "up": "north"]).contains("already stairs"))
        #expect(refusal("add_stairs", ["room": "Hall", "up": "east"]).contains("Hall is 4' x 17'"))
        let steep = try run("add_stairs", ["floor": "Upstairs", "room": "Landing", "up": "south", "run": "6 ft", "from_north": "0"])
        #expect(steep.contains("TOO STEEP: needs 10' 10\" of length"))
        editor.go(to: 0)
        try run("remove", ["rooms": ["Hall"]])
        #expect(editor.drawing.shapes.isEmpty)
    }

    @Test func otherKindsOfDrawingAreLeftAlone() throws {
        editor.start(Setup(.circuit))
        #expect(refusal("add_rooms", ["rooms": [["name": "A", "width": "8 ft", "depth": "5 ft"]]]).contains("isn't a house"))
        #expect(try run("get_drawing").contains("Rooms"))
    }

    @Test func claudeCanSeeTheHouseStandingUp() throws {
        try run("add_rooms", ["rooms": [["name": "Hall", "width": "12 ft", "depth": "17 ft"]]])
        // A window on the south wall and nothing on the north, so the views have to differ in the right way.
        try run("add_openings", ["openings": [["type": "window", "room": "Hall", "side": "south", "width": "6 ft"]]])
        try run("add_stairs", ["room": "Hall", "up": "north"])
        try run("add_floor", ["name": "Upstairs"])
        try run("add_rooms", ["rooms": [["name": "Landing", "width": "12 ft", "depth": "17 ft"]]])
        func look(_ a: [String: Any]) throws -> ClaudeTools.Answer { try ClaudeTools.run("get_picture", a, on: editor, called: "Test") }
        var seen: Set<Data> = []
        for view in ["southeast", "southwest", "northwest", "northeast"] {
            for floor in [nil, "Floor 1", "Upstairs"] {
                var a: [String: Any] = ["view": view]
                a["floor"] = floor
                let said = try look(a), png = try #require(said.picture), rep = try #require(NSBitmapImageRep(data: png))
                #expect(said.text.contains(view) && said.text.contains(floor ?? "all floors"))
                #expect(max(rep.pixelsWide, rep.pixelsHigh) < 1500)
                seen.insert(png)
                if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-\(view)-\(floor ?? "all").png")) }
            }
        }
        #expect(seen.count == 12)
        #expect(editor.peek == nil && editor.floor == 1, "looking doesn't change what the person sees")
        #expect(throws: (any Error).self) { try look(["view": "north"]) }
        // The south window lets winter noon sun into the Hall. The Landing has no window.
        let sunny = try look(["view": "southwest", "time": "midday", "season": "winter"])
        #expect(sunny.text.contains("27° up, from true south") && sunny.text.contains("Upstairs, Landing: none"), "\(sunny.text)")
        #expect(!sunny.text.contains("Hall: none") && sunny.text.contains("Floor 1, Hall: "))
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try sunny.picture?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-sun.png")); print(sunny.text) }
        #expect(throws: (any Error).self) { try look(["time": "morning"]) }
        #expect(throws: (any Error).self) { try look(["view": "southeast", "time": "dusk"]) }
        #expect(throws: (any Error).self) { try look(["view": "southeast", "time": 9]) }
        editor.setup.north = -30
        #expect(try look(["view": "southeast", "season": "summer"]).text.contains("30° counterclockwise"))
        #expect(try ClaudeTools.run("get_drawing", [:], on: editor, called: "Test").text.contains("30° counterclockwise"))
    }

    @Test func claudeCanMarkAreas() throws {
        try plan()
        let rooms = try run("get_drawing").components(separatedBy: "\nDoors")[0]
        let said = try run("add_area", ["name": "Breakfast", "kind": "floor", "x": "1 ft", "y": "1 ft", "width": "5 ft", "depth": "5 ft"])
        #expect(said.contains("- Breakfast ") && said.contains(": floor, 5' x 5', 25 sq ft") && said.contains("in the area Breakfast"), "\(said)")
        #expect(said.components(separatedBy: "\nDoors")[0] == "Done.\n\n" + rooms, "\(said)")
        try run("add_area", ["name": "Garden", "kind": "landscape", "round": true, "x": "-30 ft", "y": "0", "width": "20 ft", "depth": "10 ft"])
        let ell: [[String: Any]] = [("0", "50 ft"), ("30 ft", "50 ft"), ("30 ft", "60 ft"), ("10 ft", "60 ft"), ("10 ft", "80 ft"), ("0", "80 ft")].map { ["x": $0.0, "y": $0.1] }
        let drive = try run("add_area", ["name": "Driveway", "kind": "landscape", "points": ell])
        #expect(drive.contains("- Driveway ") && drive.contains("landscape, 30' x 30', 500 sq ft") && drive.contains("157 sq ft"), "\(drive)")
        for bad: [String: Any] in [["name": "garden", "kind": "floor", "x": "0", "y": "0", "width": "5 ft", "depth": "5 ft"], ["name": "A", "kind": "lawn"], ["name": "A", "kind": "floor", "x": "0", "y": "0", "width": "5 ft"],
                                   ["name": "Kitchen", "kind": "floor", "x": "0", "y": "0", "width": "5 ft", "depth": "5 ft"], ["name": "A", "kind": "floor", "points": [["x": "0", "y": "0"]]]] {
            #expect(!refusal("add_area", bad).isEmpty, "\(bad)")
        }
        func look(_ labels: Bool) throws -> Data? { try ClaudeTools.run("get_picture", ["view": "southeast", "labels": labels], on: editor, called: "Test").picture }
        #expect(try look(true) != look(false))
        // Its name goes with it, so it doesn't become the room's.
        let id = String(try #require(said.components(separatedBy: "- Breakfast ").last?.prefix(while: { $0 != ":" })))
        let after = try run("remove", ["ids": [id]])
        #expect(!after.contains("Breakfast") && after.contains("Garden"), "\(after)")
    }

    @Test func claudeCanPlaceWindowsUpAWall() throws {
        try plan()
        func ids(_ s: String) -> [String] { s.components(separatedBy: "\n").filter { $0.hasPrefix("- window ") && ($0.contains("sill 1' up") || $0.contains("sill 5' up")) }.map { String($0.dropFirst(9).prefix(8)) } }
        let low = ["type": "window", "room": "Kitchen", "side": "west", "from_corner": "2 ft", "sill": "1 ft", "height": "3 ft"]
        let said = try run("add_openings", ["openings": [low, ["type": "window", "room": "Kitchen", "side": "west", "from_corner": "2 ft", "sill": "5 ft", "height": "2 ft"]]])
        #expect(ids(said).count == 2 && said.contains("3' high, sill 1' up") && said.contains("2' high, sill 5' up"), "\(said)")
        #expect(refusal("add_openings", ["openings": [["type": "window", "room": "Kitchen", "side": "west", "sill": "7 ft"]]]).contains("8' high there"))
        #expect(refusal("add_openings", ["openings": [["type": "door", "room": "Kitchen", "side": "west", "sill": "1 ft"]]]).contains("no sill"))
        let id = ids(said)[0], was = try #require(editor.drawing.shapes.first { ClaudeTools.short($0) == id })
        try run("change_opening", ["id": id, "shift": "4 ft", "sill": "0", "width": "4 ft"])
        let now = try #require(editor.drawing[was.id])
        #expect(abs(now.center.y - was.center.y - 48) < 0.01 && now.lift == 0 && now.span == 48 && now.height == 36)
        #expect(refusal("change_opening", ["id": id, "shift": "40 ft"]).contains("doesn't fit"))
        #expect(refusal("change_opening", ["id": id, "shift": "-4 ft", "sill": "4 ft 6 in"]).contains("overlap"))
        #expect(!refusal("change_opening", ["id": id]).isEmpty && !refusal("change_opening", ["id": "nothing", "sill": "1 ft"]).isEmpty)
        editor.edit { $0.update([was.id]) { $0.settled = true } }
        #expect(refusal("change_opening", ["id": id, "sill": "1 ft"]).contains("settled"))
        try run("change_opening", ["id": id, "sill": "1 ft", "person_asked": true])
        let look = try ClaudeTools.run("get_picture", ["view": "wall", "room": "Kitchen", "side": "west"], on: editor, called: "Test")
        #expect(look.picture != nil && look.text.contains("West side") && editor.facing == nil, "\(look.text)")
        #expect(try run("get_picture", ["view": "wall", "room": "Kitchen", "side": "east"]).contains("Kitchen, east wall"))
        #expect(!refusal("get_picture", ["view": "wall"]).isEmpty)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try look.picture?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-wall.png")) }
    }

    @Test func claudeCanAddSkylights() throws {
        try plan()
        #expect(refusal("add_skylight", ["room": "Kitchen"]).contains("no roof over Kitchen"))
        try run("add_roof", ["shape": "gable"])
        let said = try run("add_skylight", ["room": "Kitchen", "faces": "north", "up_slope": "2 ft"])
        #expect(said.contains("2' wide and 4' long, in the north slope, 2' up from its foot") && said.contains("over Kitchen, pencil"), "\(said)")
        let s = try #require(editor.drawing.shapes.first { $0.kind == .skylight }), id = ClaudeTools.short(s)
        try run("change_opening", ["id": id, "shift": "2 ft", "sill": "1 ft", "width": "3 ft", "height": "5 ft"])
        let now = try #require(editor.drawing[s.id])
        #expect(abs(now.center.x - s.center.x - 24) < 0.01 && now.lift == 12 && now.span == 36 && now.height == 60)
        #expect(refusal("add_skylight", ["room": "Kitchen", "faces": "north", "shift": "2 ft"]).contains("overlap"))
        #expect(refusal("add_skylight", ["room": "Kitchen", "length": "40 ft"]).contains("bigger than the slope"))
        #expect(refusal("add_skylight", ["room": "Dining", "faces": "east"]).contains("faces east"))
        #expect(refusal("change_opening", ["id": id, "sill": "30 ft"]).contains("doesn't fit on the slope"))
        let look = try ClaudeTools.run("get_picture", ["view": "slope", "room": "Kitchen", "faces": "north"], on: editor, called: "Test")
        #expect(look.picture != nil && look.text.contains("North slope"))
        #expect(try run("get_picture", ["view": "southeast", "time": "midday", "season": "summer"]).contains("under a skylight"))
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try look.picture?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-slope.png")) }
        try run("remove", ["ids": [id]])
        #expect(!editor.drawing.shapes.contains { $0.kind == .skylight })
    }

    @Test func claudeCanShapeWindows() throws {
        try run("add_rooms", ["rooms": [["name": "Cabin", "width": "20 ft", "depth": "24 ft"]]])
        try run("add_roof", ["shape": "a-frame", "ridge": "north-south"])
        func corner(_ x: String, _ y: String) -> [String: Any] { ["along": x, "up": y] }
        func window(_ more: [String: Any]) -> [String: Any] { ["openings": [["type": "window", "room": "Cabin", "side": "south"].merging(more) { $1 }]] }
        // Corners read back as they were given, whichever way the wall runs.
        for side in ["south", "north"] {
            let said = try run("add_openings", window(["side": side, "corners": [corner("6 ft", "1 ft"), corner("10 ft", "1 ft"), corner("6 ft", "5 ft")]]))
            #expect(said.contains("not a rectangle: corners at") && said.contains("(0, 5')") && !said.contains("(4', 5')"), "\(side) \(said)")
            let s = try #require(editor.drawing.shapes.last { $0.kind == .window })
            #expect(s.isOdd && abs(s.center.x - 96) < 0.01 && s.lift == 12, "\(s)")
            try run("remove", ["ids": [ClaudeTools.short(s)]])
        }
        #expect(refusal("add_openings", window(["corners": [corner("6 ft", "1 ft"), corner("10 ft", "1 ft")]])).contains("at least three"))
        #expect(refusal("add_openings", window(["corners": [corner("1 ft", "1 ft"), corner("10 ft", "1 ft"), corner("1 ft", "12 ft")]])).count > 0)
        #expect(refusal("add_openings", window(["fill": "up"])).contains("to_roof or wall"))
        #expect(refusal("add_openings", window(["type": "door", "fill": "wall"])).contains("only a window"))
        // The all-glass front in one go.
        try run("add_openings", window(["sill": "6 in", "height": "4 ft", "fill": "wall"]))
        let front = try #require(editor.drawing.shapes.first { $0.kind == .window }), id = ClaudeTools.short(front)
        #expect(front.isOdd && front.points.count == 3 && front.span > 180, "\(front)")
        // A plain one, filled later.
        try run("remove", ["ids": [id]])
        try run("add_openings", window(["sill": "1 ft", "height": "4 ft", "width": "4 ft"]))
        let plain = try #require(editor.drawing.shapes.first { $0.kind == .window })
        try run("change_opening", ["id": ClaudeTools.short(plain), "fill": "to_roof"])
        #expect(editor.drawing[plain.id]?.points.count == 5 && editor.drawing[plain.id]?.span == 48)
        let look = try ClaudeTools.run("get_picture", ["view": "wall", "room": "Cabin", "side": "south"], on: editor, called: "Test")
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try look.picture?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-odd.png")) }
    }

    @Test func claudeCanAddGarageDoors() throws {
        try run("add_rooms", ["rooms": [["name": "Garage", "width": "24 ft", "depth": "22 ft"]]])
        for side in ["south", "north"] {
            let said = try run("add_openings", ["openings": [["type": "garage_door", "room": "Garage", "side": side, "width": "16 ft"]]])
            #expect(said.contains("- garage door ") && said.contains("16' wide") && said.contains("rolls up into Garage") && said.contains("7' high") && !said.contains("hinge"), "\(said)")
            try run("remove", ["ids": [ClaudeTools.short(try #require(editor.drawing.shapes.first { $0.isGarage }))]])
        }
        #expect(!refusal("add_openings", ["openings": [["type": "garage_door", "room": "Garage", "side": "south", "width": "30 ft"]]]).isEmpty)
    }

    @Test func claudeCanLevelAreas() throws {
        try plan()
        let main = editor.floors[editor.floor].name
        try run("add_area", ["name": "Driveway", "kind": "landscape", "x": "-30 ft", "y": "0", "width": "20 ft", "depth": "20 ft"])
        try run("add_area", ["name": "Porch", "kind": "floor", "x": "30 ft", "y": "0", "width": "10 ft", "depth": "10 ft"])
        let marks: [[String: Any]] = [["x": "10 ft", "y": "-5 ft", "below": "6 in"], ["x": "10 ft", "y": "40 ft", "below": "5 ft"]]
        let said = try run("set_ground", ["marks": marks, "level_areas": [["area": "driveway", "below": "1 ft"]]])
        #expect(said.contains("Driveway is level, 1' below \(main)") && said.contains("an even slope through both"), "\(said)")
        // Each can change without the other.
        #expect(try run("set_ground", ["level_areas": [["area": "Driveway", "below": "2 ft"]]]).contains("Driveway is level, 2' below"))
        #expect(editor.drawing.grades.count == 2 && editor.drawing.pads.count == 1)
        #expect(try run("set_ground", ["marks": []]).contains("Driveway is level") && editor.drawing.grades.isEmpty)
        #expect(refusal("set_ground", ["marks": [["x": "-20 ft", "y": "5 ft", "below": "1 ft"]]]).contains("inside a landscape area, Driveway"))
        #expect(refusal("set_ground", ["level_areas": [["area": "Porch", "below": "1 ft"]]]).contains("floor area"))
        #expect(refusal("set_ground", ["level_areas": [["area": "Pool", "below": "1 ft"]]]).contains("no single area"))
        #expect(refusal("set_ground", [:]).contains("Give marks"))
        #expect(try !run("set_ground", ["level_areas": [["area": "Driveway"]]]).contains("is level,") && editor.drawing.pads.isEmpty)
    }

    @Test func claudeCanSetTheGround() throws {
        try plan()
        let main = editor.floors[editor.floor].name
        func mark(_ x: String, _ y: String, _ below: String) -> [String: Any] { ["x": x, "y": y, "below": below] }
        #expect(try !run("get_drawing").contains("Ground, measured"))
        editor.addFloor(above: false)
        try run("add_rooms", ["floor": "Basement", "rooms": [["name": "Shop", "width": "20 ft", "depth": "14 ft"]]])
        let deep = try run("get_drawing", ["floor": "Basement"])
        #expect(deep.contains("Ground, measured from \(main): level, just under that floor. This floor is a basement."), "\(deep)")
        let said = try run("set_ground", ["marks": [mark("10 ft", "-2 ft", "6 in"), mark("10 ft", "20 ft", "9 ft")]])
        #expect(said.contains("6\" below it at") && said.contains("9' below it at") && said.contains("an even slope through both"), "\(said)")
        #expect(editor.floors.first(where: { $0.name == main })?.drawing.grades.count == 2)
        func look(_ g: String) throws -> Data? { try ClaudeTools.run("get_picture", ["view": "southeast", "ground": g], on: editor, called: "Test").picture }
        let (cut, whole) = (try look("cutaway"), try look("whole"))
        #expect(cut != whole)
        for bad: [[String: Any]] in [[mark("0", "0", "1 ft"), mark("0", "2 in", "2 ft")], [["x": "0", "y": "0"]], [mark("0", "0", "1 ft"), mark("9 ft", "0", "1 ft"), mark("0", "9 ft", "1 ft")]] {
            #expect(!refusal("set_ground", ["marks": bad]).isEmpty)
        }
        #expect(try run("set_ground", ["marks": [mark("0", "-2 ft", "-1 ft")]]).contains("1' above it at"))
        // The person's own mark is left alone unless they ask.
        editor.go(to: editor.floors.main)
        editor.edit { d in d.set(.drop, of: d.grades[0].id, to: 24) }
        #expect(refusal("set_ground", ["marks": []]).contains("settled"))
        #expect(try run("set_ground", ["marks": [], "person_asked": true]).contains("level, just under that floor"))
    }

    @Test func claudeCanRoofTheHouse() throws {
        func look(_ a: [String: Any]) throws -> ClaudeTools.Answer { try ClaudeTools.run("get_picture", a, on: editor, called: "Test") }
        #expect(refusal("add_roof", ["shape": "gable"]).contains("no walls"))
        try plan()
        #expect(throws: (any Error).self) { try look(["view": "southeast", "roof": "on"]) }
        // An L: two crossing pieces.
        let said = try run("add_roof", ["shape": "gable", "slope": "8/12", "overhang": "18 in"])
        #expect(said.components(separatedBy: ": Gable, over").count == 3 && said.contains("slope 8/12") && said.contains("overhang 1' 6\""), "\(said)")
        #expect(refusal("add_roof", ["shape": "hip"]).contains("already a roof"))
        #expect(Set(try ["off", "cutaway", "on"].map { try look(["view": "southeast", "roof": $0]).picture }).count == 3)
        #expect(throws: (any Error).self) { try look(["roof": "on"]) }
        #expect(throws: (any Error).self) { try look(["view": "southeast", "roof": "half"]) }
        editor.undo()
        #expect(refusal("add_roof", ["shape": "a-frame"]).contains("wings"))
        for bad: [String: Any] in [["shape": "dome"], ["shape": "gable", "slope": "6"], ["shape": "gable", "rooms": ["Attic"]], ["shape": "shed", "ridge": "east-west"], ["shape": "gable", "climbs": "north"],
                                   ["shape": "a-frame", "rooms": ["Kitchen"], "slope": "10 degrees"], ["shape": "gable", "overhang": "20 ft"]] {
            #expect(!refusal("add_roof", bad).isEmpty, "\(bad)")
        }
        let shed = try run("add_roof", ["shape": "shed", "rooms": ["Kitchen", "Dining"], "climbs": "south", "overhang": "0"])
        #expect(shed.contains("Shed, over 23' 7 1/2\" x 14' 9\"") && shed.contains("climbs toward the south") && shed.contains("overhang 0"), "\(shed)")
    }

    @Test func claudeCanBuildAnAFrameWithALoft() throws {
        try run("add_rooms", ["rooms": [["name": "Great room", "width": "24 ft", "depth": "18 ft"], ["name": "Bath", "width": "24 ft", "depth": "10 ft", "next_to": "Great room", "side": "north"]]])
        let said = try run("add_roof", ["shape": "a-frame", "ridge": "north-south"])
        #expect(said.contains("A-frame, over 24' 9\" x") && said.contains("ridge runs north-south") && said.contains("An A-frame's ceiling is 5' high along"), "\(said)")
        #expect(said.contains("- Great room: 24' x 18'"))
        try run("add_floor", ["name": "Loft"])
        let whole = try run("get_drawing")
        #expect(whole.contains("- unnamed room: ") && whole.contains("floor inside the A-frame") && whole.contains("from end to end"), "\(whole)")
        let loft = try run("set_loft", ["depth": "12 ft", "against": "north", "railing": true])
        #expect(loft.contains("x 12' centered") && loft.contains("open to below past the edge"), "\(loft)")
        #expect(editor.drawing.shapes.filter { $0.kind == .wall }.map(\.height) == [36])
        try run("set_loft", ["depth": "14 ft", "against": "south", "railing": true])
        #expect(editor.drawing.shapes.filter { $0.kind == .wall }.count == 1)
        for bad: [String: Any] in [["depth": "12 ft"], ["depth": "12 ft", "against": "east"], ["depth": "90 ft", "against": "north"], ["railing": true], ["floor": "Floor 1"]] {
            #expect(!refusal("set_loft", bad).isEmpty, "\(bad)")
        }
        #expect(refusal("add_roof", ["shape": "gable"]) != "")
        #expect(refusal("add_roof", ["floor": "Floor 1", "shape": "gable"]).contains("already a roof"))
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            for v in ["off", "cutaway", "on"] { try ClaudeTools.run("get_picture", ["view": "southeast", "roof": v], on: editor, called: "Test").picture?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-aframe-\(v).png")) }
        }
    }

    private typealias Shape = SketchCore.Shape
    private typealias Point = SketchCore.Point

    @Test func picturesAreASizeClaudeCanSee() throws {
        try plan()
        let png = try #require(try ClaudeTools.run("get_picture", [:], on: editor, called: "Test").picture)
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(max(rep.pixelsWide, rep.pixelsHigh) < 1500)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude.png")) }
        editor.setup.showSizes = true
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try Export.plan(editor.drawing, setup: editor.setup, paper: true, sharpness: 1)?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("sizes.png")) }
    }

    /// The whole way: the real helper, a real socket, and an answer from this editor.
    @Test func theHelperReachesTheApp() async throws {
        let socket = NSTemporaryDirectory() + "q\(getpid()).sock", editor = editor
        var busy = 2  // as if the mouse were down for the first two tries
        let listener = try #require(Listener(path: socket) { tool, a in
            busy -= 1
            if busy >= 0 { return nil }
            do { return try ClaudeTools.run(tool, a, on: editor, called: "Test") } catch { return .problem(error.localizedDescription) }
        })
        #expect(Listener(path: socket) { _, _ in nil } == nil)  // a second copy doesn't take over
        #expect(try FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int == 0o600)

        let helper = Process(), input = Pipe(), output = Pipe()
        helper.executableURL = Bundle(for: SketchDocument.self).bundleURL.deletingLastPathComponent().appendingPathComponent("QuadrilleClaude")
        if !FileManager.default.fileExists(atPath: helper.executableURL!.path) {
            helper.executableURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.build/debug/QuadrilleClaude").standardizedFileURL
        }
        helper.environment = ["QUADRILLE_SOCKET": socket]
        (helper.standardInput, helper.standardOutput) = (input, output)
        try helper.run()
        let messages: [[String: Any]] = [
            ["id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]],
            ["method": "notifications/initialized"],
            ["id": 2, "method": "tools/list"],
            ["id": 3, "method": "tools/call", "params": ["name": "add_rooms", "arguments": ["drawing": "Test", "rooms": [["name": "Den", "width": "9 ft", "depth": "8 ft"]]]]],
            ["id": 4, "method": "tools/call", "params": ["name": "get_picture"]],
            ["id": 5, "method": "tools/call", "params": ["name": "nope"]],
            ["id": 6, "method": "resources/list"],
        ]
        for m in messages { input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: m.merging(["jsonrpc": "2.0"]) { a, _ in a }) + [10]) }
        input.fileHandleForWriting.closeFile()
        let all = await Task.detached { output.fileHandleForReading.readDataToEndOfFile() }.value
        let replies = try all.split(separator: 10).map { try #require(try JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        #expect(replies.compactMap { $0["id"] as? Int } == [1, 2, 3, 4, 5, 6])
        let results = replies.map { $0["result"] as? [String: Any] }
        #expect(results[0]?["protocolVersion"] as? String == "2025-06-18")
        #expect((results[1]?["tools"] as? [Any])?.count == 15)
        #expect(results[2]?["isError"] as? Bool == false && editor.drawing.rooms.first?.name == "Den")
        #expect((results[3]?["content"] as? [[String: Any]])?.last?["mimeType"] as? String == "image/png")
        #expect(replies[4]["error"] != nil && replies[5]["error"] != nil)
        withExtendedLifetime(listener) {}
    }
}
