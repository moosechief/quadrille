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
        #expect((results[1]?["tools"] as? [Any])?.count == 9)
        #expect(results[2]?["isError"] as? Bool == false && editor.drawing.rooms.first?.name == "Den")
        #expect((results[3]?["content"] as? [[String: Any]])?.last?["mimeType"] as? String == "image/png")
        #expect(replies[4]["error"] != nil && replies[5]["error"] != nil)
        withExtendedLifetime(listener) {}
    }
}
