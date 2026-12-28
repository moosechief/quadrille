import Foundation

// The Claude app starts this and talks to it with the Model Context Protocol: one line of JSON per message.
// It answers questions about itself, and passes each tool call on to Quadrille, opening it if needed.

func object(_ properties: [String: Any], _ required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
}
func text(_ about: String, _ choices: [String]? = nil) -> [String: Any] {
    var t: [String: Any] = ["type": "string", "description": about]
    if let choices { t["enum"] = choices }
    return t
}
func list(_ items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }

let sides = ["north", "east", "south", "west"]
let drawing = text("Name of the open drawing to change, as get_drawing gives it.")
let floor = text("Name of the floor. The one showing if left out.")
let asked: [String: Any] = ["type": "boolean", "description": "Settled walls and openings are ones the person has decided on. Send true only if they asked for this change to them."]

let tools: [[String: Any]] = [
    ["name": "start_drawing", "title": "Start a house drawing",
     "description": "Opens a new, empty house drawing in Quadrille. To work on a drawing that is already open, use get_drawing instead.",
     "inputSchema": object(["units": text("Units shown in the drawing. Feet and inches if left out.", ["feet", "metric"]),
                            "wall_thickness": text("Such as \"4.5 in\", which is the default.")]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "get_drawing", "title": "Read the drawing",
     "description": "Reads one floor as text, with a summary of the other floors: every room with its clear inside size and position, walls, doors and windows with the rooms they join, and anything else drawn. The person edits the same drawing by hand, so read it again before relying on an earlier answer.",
     "inputSchema": object(["drawing": text("Name of an open drawing. The one in front if left out."), "floor": floor]),
     "annotations": ["readOnlyHint": true]],
    ["name": "get_picture", "title": "Look at the drawing",
     "description": "A picture of one floor from above, on graph paper, with the floor below showing through faintly; or, with view, of the house standing up in 3/4 view, with walls, floors, stairs, roofs, sunlight and shadows, or of one wall straight on. Look at it after making changes: a plan can be right in its numbers and still wrong as a layout.",
     "inputSchema": object(["drawing": text("Name of an open drawing. The one in front if left out."),
                            "floor": text("Name of the floor. If left out: from above, the one showing; standing up, the whole house, where upper floors hide the rooms below them."),
                            "view": text("above is the plan, and the default. The others show it standing up, seen from that corner; walls hide some things, so another corner may show more. Unless time or season is given, the sun moves with the viewer, so shadows say nothing about real daylight. wall shows one wall straight on, to judge how its doors and windows line up; give room and side too. slope shows the roof slope over a room, to judge its skylights; give room too.", ["above", "southeast", "southwest", "northwest", "northeast", "wall", "slope"]),
                            "faces": text("With the slope view: the way the slope faces. The one over most of the room if left out.", sides), "room": text("With the wall and slope views: a room on that floor. A wall on the outside of the house is seen from outside."), "side": text("With the wall view: which wall of that room.", sides),
                            "time": text("With a corner view: lights the house with the real sun, and tells how much of each room's floor it reaches. Morning and afternoon are halfway between noon and sunrise or sunset. Midday if only season is given.", ["morning", "midday", "afternoon"]),
                            "season": text("Goes with time. Spring or fall if left out.", ["summer", "spring or fall", "winter"]),
                            "roof": text("With a corner view: off hides the roof, and is the default; cutaway breaks the near part away along a ragged line, to show the rooms under it; on shows it whole.", ["off", "cutaway", "on"]),
                            "ground": text("With a corner view of a house with a basement: cutaway breaks the ground away in front of it, and is the default; whole shows how the house sits in the ground, with everything in the yard.", ["cutaway", "whole"]),
                            "labels": ["type": "boolean", "description": "With a corner view: names rooms and areas on their floors. On if left out."]]),
     "annotations": ["readOnlyHint": true]],
    ["name": "add_floor", "title": "Add a floor",
     "description": "Adds an empty floor above or below all the others and shows it. Every floor uses the same x and y, so a room at the same position on two floors is directly above itself.",
     "inputSchema": object(["drawing": drawing, "name": text("Such as \"Upstairs\". \"Floor 2\", \"Basement\" and so on if left out."),
                            "position": text("Above if left out.", ["above", "below"])], ["drawing"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "add_rooms", "title": "Add rooms",
     "description": "Adds rectangular rooms with walls and a name. Sizes are clear inside sizes, between the faces of the walls. Rooms placed with next_to share the wall between them. Rooms are added in order, so later ones can go next to earlier ones. All are added or none. They appear in pencil, meaning not decided yet.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "rooms": list(object([
        "name": text("A name no other room has, such as \"Kitchen\" or \"Bedroom 2\"."),
        "width": text("East-west inside size with its unit, such as \"12 ft\" or \"12 ft 6 in\"."),
        "depth": text("North-south inside size with its unit."),
        "next_to": text("A room to put this one against. The first room on an empty floor needs no position: it goes at the northwest corner of the nearest floor that has rooms."),
        "side": text("Which side of the next_to room this one goes on.", sides),
        "align": text("Along that side: start lines up the west or north corners, end the east or south ones. Start if left out.", ["start", "center", "end"]),
        "shift": text("Slides it from there, east or south; negative for west or north. Such as \"2 ft\"."),
        "x": text("Instead of next_to: position of the northwest inside corner, with its unit."),
        "y": text("Goes with x. Larger is further south."),
     ], ["name", "width", "depth"]))], ["drawing", "rooms"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "add_area", "title": "Mark an area",
     "description": "Marks out part of the plan without walls and names it. A floor area is level with the floor it is drawn on: a dining corner in an open room, or a porch or deck outside the walls. A landscape area lies on the ground: a garden or driveway. Areas are flat, hold nothing up, and are not rooms. Give x, y, width and depth, or points for any other outline.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "name": text("Such as \"Porch\"."), "kind": text("", ["floor", "landscape"]),
                            "x": text("West edge, with its unit, on the drawing's own x and y; can be negative."), "y": text("North edge."),
                            "width": text("East-west size, with its unit."), "depth": text("North-south size."),
                            "round": ["type": "boolean", "description": "An ellipse of that width and depth instead of a rectangle."],
                            "points": list(object(["x": text("With its unit."), "y": text("With its unit.")], ["x", "y"]))], ["drawing", "name", "kind"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "add_openings", "title": "Add doors and windows",
     "description": "Puts doors and windows into the walls of rooms. For a window that isn't a rectangle, give its corners in order around it, instead of from_corner, width, height and sill; or let fill shape it. All are added or none. To move or resize one, use change_opening.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "openings": list(object([
        "type": text("garage_door is one that rolls up overhead: 9 ft wide and 7 ft high if left out, and usually 16 ft for two cars.", ["door", "garage_door", "window"]),
        "room": text("Room whose wall it goes in."),
        "side": text("Which wall of that room.", sides),
        "to": text("The room on the other side, if there is one. Keeps the opening within the wall the two share."),
        "from_corner": text("Distance from the room's inside west corner (on north and south walls) or north corner (on east and west walls) to the near edge. Centered if left out."),
        "width": text("With its unit. Doors are 32 in and windows 36 in if left out."),
        "height": text("With its unit. Doors are 6 ft 8 in and windows 4 ft if left out."),
        "sill": text("Windows: height of the bottom above the floor, with its unit. 32 in if left out. In the end wall of an A-frame or above a loft it can be well over head height."),
        "corners": list(object(["along": text("Distance from the same inside corner as from_corner."), "up": text("Height above the floor.")], ["along", "up"])),
        "fill": text("Windows: to_roof carries it straight up to the roof, or to what is above it, with an even 6 in border, following the slope. wall also takes it out to both sides, as far as the slopes or the next door or window: with a low sill, the glass front of an A-frame.", ["to_roof", "wall"]),
        "opens": text("Doors: into the named room, or out of it. In if left out.", ["in", "out"]),
        "hinge": text("Doors: the hinge end; start is the west or north end. Start if left out.", ["start", "end"]),
     ], ["type", "room", "side"]))], ["drawing", "openings"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "add_skylight", "title": "Add a skylight",
     "description": "Puts a window in the roof slope over a room. The roof comes first. It lets real sun in, and the room under it counts as open to the roof. On a floor inside an A-frame, that is the roof overhead. To move or resize one, use change_opening.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "room": text("Room it is over. It goes over the middle of the part of the room that is under the slope."),
                            "faces": text("Which slope, by the way it faces. The one over most of the room if left out.", sides),
                            "width": text("With its unit. 2 ft if left out."), "length": text("Along the slope, with its unit. 4 ft if left out."),
                            "up_slope": text("How far its lower edge is from the foot of the slope, measured along the slope."),
                            "shift": text("How far to slide it from the middle of the room, east or south, with its unit; negative for west or north.")], ["drawing", "room"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "change_opening", "title": "Change a door, window or skylight",
     "description": "Moves or resizes one door or window in its wall, or one skylight in its slope. For a skylight, sill is how far its lower edge is up the slope and height is its length, both along the slope. Anything left out stays as it is. It has to fit on the wall, under the slope if there is one, and clear of the others.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "id": text("Its id from get_drawing."),
                            "shift": text("How far to slide it along the wall, east or south, with its unit; negative for west or north."),
                            "sill": text("Windows: height of the bottom above the floor, with its unit."), "width": text("With its unit. It stays centered."), "height": text("With its unit. The bottom stays put."),
                            "fill": text("Windows in walls: to_roof carries it straight up to the roof with an even border, and wall takes it out to both sides as well. Do it again after the roof changes.", ["to_roof", "wall"]),
                            "person_asked": asked], ["drawing", "id"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": true]],
    ["name": "add_stairs", "title": "Add stairs",
     "description": "Puts one straight run of stairs in a room, going up to the floor above. Draw them only on the lower of the two floors. Quadrille works out the steps. The usual run is 3 ft wide and 10 ft 10 in long for a 9 ft climb, and people need about 3 ft of clear floor at each end.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "room": text("Room the stairs are in."), "up": text("The way someone walks when climbing.", sides),
                            "width": text("With its unit. 3 ft if left out."), "run": text("Length along the floor, with its unit. As long as the steps need if left out."),
                            "climb": text("From this floor to the one above, with its unit. 9 ft if left out."),
                            "from_west": text("Distance from the room's inside west wall. Centered if left out."),
                            "from_north": text("Distance from the room's inside north wall. Centered if left out.")], ["drawing", "room", "up"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "add_roof", "title": "Add a roof",
     "description": "Puts a roof on the floor it covers. Left to itself it covers everything the floor's walls close in, except parts with rooms above; a house with wings gets one crossing piece for each. Gable, hip, shed and flat roofs rest on top of that floor's walls, so put them on the top floor, or on a lower one over a wing with nothing above it. An A-frame stands on its floor and is the side walls as well: put it on the lowest floor it covers, and floors added above fit themselves inside it; set_loft makes one a loft. Its two end walls are ordinary walls, trimmed to the slope. To change a roof, remove it and add it again.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "shape": text("", ["a-frame", "gable", "hip", "shed", "flat"]),
                            "rooms": list(text("Cover only the box around these rooms, by name.")),
                            "slope": text("Rise over run, such as \"6/12\", or degrees, such as \"60 degrees\". If left out: 60 degrees for an A-frame, 3/12 for a shed roof, 6/12 for the rest."),
                            "overhang": text("How far it reaches past the walls, with its unit. 12 in if left out."),
                            "ridge": text("The way the ridge runs. The long way of the house if left out.", ["east-west", "north-south"]),
                            "climbs": text("Shed roofs: the side that is highest.", sides)], ["drawing", "shape"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "set_loft", "title": "Set the depth of a loft",
     "description": "For a floor inside an A-frame. add_floor makes such a floor whole, fitted between the slopes and the end walls, so it needs no rooms or walls of its own. This pulls it back from one end into a loft, leaving the rest open to below, or makes it whole again.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "depth": text("How far the loft reaches from its end wall, with its unit. From end to end if left out."),
                            "against": text("The end wall it starts from. Needed with depth.", sides),
                            "railing": ["type": "boolean", "description": "Adds a railing 3 ft high along the open edge. An earlier railing is taken away either way."], "person_asked": asked], ["drawing"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "set_ground", "title": "Set the ground",
     "description": "Says how high the ground is around the house, measured down from the main floor. One mark makes level ground: 4 ft below gives a half-basement. Two marks make one even slope through both, such as a hillside: 6 in below at the back and 9 ft below at the front gives a walk-out basement. Replaces any earlier marks, or keeps them if left out; an empty list puts the ground back just under the main floor. A basement is a floor added below with add_floor; without marks it is entirely underground. level_areas makes landscape areas from add_area flat, each at its own height, while the ground around them keeps its slope: a driveway level with a garage floor, or a patio cut into a hill.",
     "inputSchema": object(["drawing": drawing, "marks": list(object(["x": text("With its unit."), "y": text("With its unit."), "below": text("How far the ground there is below the main floor, with its unit. 0 is level with it, and negative is higher.")], ["x", "y", "below"])),
                            "level_areas": list(object(["area": text("Name of a landscape area on the main floor."), "below": text("How far it is below the main floor, with its unit; negative is higher. Left out, it goes back to following the slope.")], ["area"])),
                            "person_asked": asked], ["drawing"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": false]],
    ["name": "move_wall", "title": "Move a wall",
     "description": "Slides one wall of a room to make the room bigger or smaller. The room on the other side gives up or gains that space, and a roof that ends at the wall goes with it.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "room": text("Room to change."), "side": text("Which wall of that room.", sides),
                            "by": text("How far outward, with its unit; negative moves it inward and makes the room smaller."), "person_asked": asked], ["drawing", "room", "side", "by"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": true]],
    ["name": "remove", "title": "Remove things",
     "description": "Removes rooms by name, or single walls, doors, windows and other things by the id get_drawing gives. Walls a neighbouring room needs stay. Removing the wall between two rooms makes them one open space.",
     "inputSchema": object(["drawing": drawing, "floor": floor, "rooms": list(text("Room name.")), "ids": list(text("An id from get_drawing.")), "person_asked": asked], ["drawing"]),
     "annotations": ["readOnlyHint": false, "destructiveHint": true]],
]

let instructions = """
Quadrille is a drawing app on this Mac for floor plans to scale. The person sees every change as you make it and can edit the same drawing by hand. \
Read the drawing before changing it. After a set of changes, use get_picture to check the layout: that rooms connect, hallways work and doors have space. \
A house with more than one floor needs stairs: draw them with add_stairs on the lower floor, keep a stairwell room or opening over them at the same x and y on the floor above, and check that they step off somewhere sensible; get_picture with a view from a corner shows this standing up. Give it a time and season to compare how layouts catch the sun. The person sets true north and latitude with the N button in the 3/4 view; if sunlight matters and those are still at the defaults (top of the page, 40° N), ask whether they fit. Check too that upper walls sit sensibly over lower ones. A roof comes last, with add_roof; cutaway in get_picture shows how the rooms sit under it. Under an A-frame, get_drawing says where the ceiling gets too low to stand. \
Your additions are in pencil, meaning not decided; settled parts are the person's decisions. Undo in Quadrille takes back one of your calls at a time.
"""

// MARK: Reaching Quadrille

let path = ProcessInfo.processInfo.environment["QUADRILLE_SOCKET"]
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Quadrille/claude.sock").path

func connectOnce() -> Int32? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let s = socket(AF_UNIX, SOCK_STREAM, 0)
    let ok = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    if ok == 0 { return s }
    close(s)
    return nil
}

func reach() -> Int32? {
    if let s = connectOnce() { return s }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-b", "local.quadrille"]
    (open.standardOutput, open.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
    guard (try? open.run()) != nil else { return nil }
    open.waitUntilExit()
    guard open.terminationStatus == 0 else { return nil }
    for _ in 0..<50 {
        usleep(200_000)
        if let s = connectOnce() { return s }
    }
    return nil
}

func call(_ tool: String, _ arguments: Any) -> [String: Any] {
    func problem(_ why: String) -> [String: Any] { ["content": [["type": "text", "text": why]], "isError": true] }
    guard let s = reach() else {
        return problem("Couldn't reach Quadrille. If it is open, it may be an older copy: ask the person to quit it and open the newest one. If it isn't installed, it needs to be.")
    }
    defer { close(s) }
    guard let request = try? JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments]) else { return problem("That request couldn't be sent.") }
    let file = FileHandle(fileDescriptor: s, closeOnDealloc: false)
    guard (try? file.write(contentsOf: request + [10])) != nil, let reply = try? file.readToEnd(),
          let result = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] else {
        return problem("Quadrille closed before answering. Read the drawing to see whether the change was made.")
    }
    return result
}

// MARK: Answering Claude

signal(SIGPIPE, SIG_IGN)

func send(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { a, _ in a }) else { return }
    try? FileHandle.standardOutput.write(contentsOf: data + [10])
}

while let line = readLine() {
    guard let m = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
        if !line.isEmpty { send(["id": NSNull(), "error": ["code": -32700, "message": "Not JSON"]]) }
        continue
    }
    guard let id = m["id"], let method = m["method"] as? String else { continue }  // a notification needs no answer
    let p = m["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let known = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"], wanted = p["protocolVersion"] as? String ?? ""
        send(["id": id, "result": ["protocolVersion": known.contains(wanted) ? wanted : known.last!, "capabilities": ["tools": [String: Any]()],
                                   "serverInfo": ["name": "quadrille", "title": "Quadrille", "version": "0.16.0"], "instructions": instructions]])
    case "ping": send(["id": id, "result": [String: Any]()])
    case "tools/list": send(["id": id, "result": ["tools": tools]])
    case "tools/call":
        let name = p["name"] as? String ?? ""
        if tools.contains(where: { $0["name"] as? String == name }) {
            send(["id": id, "result": call(name, p["arguments"] ?? [String: Any]())])
        } else {
            send(["id": id, "error": ["code": -32602, "message": "No tool called \(name)"]])
        }
    default: send(["id": id, "error": ["code": -32601, "message": "Unknown method \(method)"]])
    }
}
