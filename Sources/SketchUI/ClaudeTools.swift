import AppKit
import SketchCore

/// What Claude can do to an open drawing. The names and descriptions Claude sees are in QuadrilleClaude/main.swift.
@MainActor
enum ClaudeTools {
    struct Answer {
        var text = ""
        var picture: Data?
        var failed = false
        static func problem(_ why: String) -> Answer { Answer(text: why, failed: true) }

        /// A tool result as the Model Context Protocol writes it.
        var json: [String: Any] {
            var content: [[String: Any]] = [["type": "text", "text": text]]
            if let picture { content.append(["type": "image", "data": picture.base64EncodedString(), "mimeType": "image/png"]) }
            return ["content": content, "isError": failed]
        }
    }

    private typealias Refusal = Drawing.Refusal

    /// Nil means "not now": a mouse button is down, and changing the drawing would undo or be undone by the drag.
    static func answer(_ tool: String, _ arguments: [String: Any]) -> Answer? {
        if NSEvent.pressedMouseButtons != 0 { return nil }
        let documents = NSApp.orderedDocuments.compactMap { $0 as? SketchDocument }
        do {
            if tool == "start_drawing" { return try start(arguments, documents) }
            guard let front = documents.first else { throw Refusal("No drawing is open. Use start_drawing, or ask the person to open one.") }
            let name = arguments["drawing"] as? String
            guard let d = name == nil ? front : documents.first(where: { $0.displayName == name }) else {
                throw Refusal("No open drawing is called \"\(name!)\". Open now: \(documents.map { "\"\($0.displayName ?? "")\"" }.joined(separator: ", ")).")
            }
            return try run(tool, arguments, on: d.editor, called: d.displayName)
        } catch { return .problem(error.localizedDescription) }
    }

    private static func start(_ a: [String: Any], _ documents: [SketchDocument]) throws -> Answer {
        var setup = Setup(.house)
        if a["units"] as? String == "metric" { setup.units = .metric }
        if let t = try length(a, "wall_thickness") { setup.wallThickness = t }
        var d = documents.first { $0.editor.choosing != nil }
        if d == nil {
            d = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true) as? SketchDocument
        }
        guard let d else { throw Refusal("Quadrille couldn't open a new drawing.") }
        d.editor.start(setup)
        return Answer(text: "Started a new drawing called \"\(d.displayName ?? "")\". It is open in front of the person.")
    }

    /// Runs one tool on one drawing. Each change is a single step for Undo, and a refused change leaves no trace.
    static func run(_ tool: String, _ a: [String: Any], on editor: Editor, called name: String) throws -> Answer {
        guard editor.choosing == nil else { throw Refusal("\"\(name)\" is still on its start screen. Use start_drawing to begin it.") }
        let i = tool == "set_ground" ? editor.floors.main : try floor(a["floor"], of: editor)
        switch tool {
        case "get_drawing":
            return Answer(text: describe(editor, floor: i, called: name))
        case "get_picture":
            let view = a["view"] as? String ?? "above", light = try daylight(a, editor)
            guard let roof = RoofView(rawValue: a["roof"] as? String ?? "off") else { throw Refusal("roof has to be one of: \(RoofView.allCases.map(\.rawValue).joined(separator: ", ")).") }
            if roof != .off, view == "above" { throw Refusal("The roof shows only when the house is standing up. Give a view from a corner too. From above, roofs are always outlined.") }
            if roof != .off, !editor.hasRoof { throw Refusal("There is no roof yet. Use add_roof.") }
            guard let ground = GroundView(rawValue: a["ground"] as? String ?? "cutaway") else { throw Refusal("ground has to be cutaway or whole.") }
            if light != nil, view == "above" { throw Refusal("Sunlight shows only when the house is standing up. Give a view from a corner too.") }
            if view == "slope" {
                let house = editor.floors.map(\.drawing), r = try room(a["room"], in: Solids.rooms(house, floor: i)), p = try overhead(r, a, house, floor: i)
                guard let face = Solids.slope(house, floor: i, at: p), let e = Elevation(house, main: editor.floors.main, floor: i, face: face), let png = Export.wall(e, of: house, setup: editor.setup) else { throw Refusal("There is nothing to face there.") }
                return Answer(text: "\"\(name)\", straight on: \(e.title), seen from outside, at its real length. The foot of the slope is at the bottom. Faint lines are floors and inside walls under it.", picture: png)
            }
            if view == "wall" {
                let house = editor.floors.map(\.drawing), r = try room(a["room"], in: Solids.rooms(house, floor: i)), side = try side(a), d = house[i]
                guard let f = d.face(side, of: r), let w = d.walls(side, at: f.at, from: f.from, to: f.to).first else { throw Refusal("\(r.name) has no straight \(side.rawValue) wall.") }
                let mid = (max(f.from, min(w.a.dot(side.along), w.b.dot(side.along))) + min(f.to, max(w.a.dot(side.along), w.b.dot(side.along)))) / 2
                let spot = side.along * mid + Point(abs(side.out.x), abs(side.out.y)) * f.at - side.out * 6
                guard let e = Elevation(house, main: editor.floors.main, floor: i, face: Elevation.face(w, house, floor: i, near: spot)), let png = Export.wall(e, of: house, setup: editor.setup) else {
                    throw Refusal("There is no wall there to face. Along an A-frame the slope takes its place: use the slope view.")
                }
                return Answer(text: "\"\(name)\", \(editor.floors[i].name), straight on: \(e.title). \(e.isOutside ? "Seen from outside" : "Seen from inside the room"). Faint lines are floors, inside walls, stairs and other floors.", picture: png)
            }
            if view != "above" {
                // In the order the 3/4 view turns through them.
                let corners = ["southeast", "southwest", "northwest", "northeast"]
                guard let corner = corners.firstIndex(of: view) else { throw Refusal("view has to be above, wall, slope, \(corners.joined(separator: ", ")).") }
                // One floor if it was named, else the whole house.
                let one = a["floor"] != nil || editor.floors.count == 1
                let only = one ? i : nil
                let scene = Solids.scene(of: editor.floors.map(\.drawing), only: only, corner: corner, light: light, roof: roof, names: a["labels"] as? Bool ?? true, main: editor.floors.main, ground: ground)
                guard let png = Export.standing(scene, setup: editor.setup, sharpness: 1) else { throw Refusal("There is nothing standing to show yet.") }
                return Answer(text: "\"\(name)\", \(one ? editor.floors[i].name : "all floors"), standing up \(!editor.hasRoof ? "without a roof" : roof == .off ? "with its roof hidden" : roof == .on ? "with its roof on" : "with its roof cut away"), seen from the \(view) and above." + (light.map { sun($0, on: editor.floors, only: only) } ?? ""), picture: png)
            }
            let below = i > 0 ? editor.floors[i - 1] : nil
            guard let png = Export.plan(editor.floors[i].drawing, over: below?.drawing, headroom: Solids.headroom(editor.floors.map(\.drawing), floor: i, clear: Renderer.standing(editor.units)), setup: editor.setup, paper: true, sharpness: 1) else { throw Refusal("That floor is empty.") }
            let faint = below.map { $0.drawing.shapes.isEmpty ? "" : " \($0.name), the floor below, shows through faintly." } ?? ""
            return Answer(text: "\"\(name)\", \(editor.floors[i].name), seen from above. North is up." + faint, picture: png)
        case "add_floor":
            guard editor.setup.hasWalls else { throw Refusal("\"\(name)\" isn't a house drawing. Use start_drawing for a house.") }
            let title = (a["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if editor.floors.contains(where: { $0.name.caseInsensitiveCompare(title) == .orderedSame }) { throw Refusal("There is already a floor called \"\(title)\".") }
            let place = a["position"] as? String ?? "above"
            guard place == "above" || place == "below" else { throw Refusal("position has to be above or below.") }
            editor.addFloor(above: place == "above", name: title.isEmpty ? nil : title)
            return Answer(text: "Done.\n\n" + describe(editor, floor: editor.floor, called: name))
        case "add_rooms", "add_area", "add_openings", "add_skylight", "change_opening", "add_stairs", "add_roof", "set_loft", "set_ground", "move_wall", "remove":
            guard editor.setup.hasWalls else { throw Refusal("\"\(name)\" isn't a house drawing, so it has no walls. Use start_drawing for a house.") }
        default:
            throw Refusal("Quadrille has no tool called \(tool).")
        }
        editor.finishText()  // words the person is still typing go in first
        var d = editor.floors[i].drawing
        let old = Set(d.shapes.map(\.id))
        // The rooms of this floor as changed so far, counting an A-frame as side walls.
        let rooms: Rooms = { d in
            var house = editor.floors.map(\.drawing)
            house[i] = d
            return Solids.rooms(house, floor: i)
        }
        switch tool {
        case "add_rooms": try each(a, "rooms") { try addRoom($0, to: &d, rooms, editor.setup, from: corner(for: i, of: editor)) }
        case "add_area": try addArea(a, to: &d, rooms)
        case "add_openings": try each(a, "openings") { try addOpening($0, to: &d, rooms, editor, floor: i) }
        case "add_skylight": try addSkylight(a, to: &d, rooms, editor, floor: i)
        case "change_opening": try changeOpening(a, in: &d, editor, floor: i)
        case "add_stairs": try addStairs(a, to: &d, rooms)
        case "add_roof": try addRoof(a, to: &d, rooms, above: editor.floors[(i + 1)...].map(\.drawing))
        case "set_loft": try setLoft(a, in: &d, house: editor.floors.map(\.drawing), floor: i, editor.setup)
        case "set_ground": try setGround(a, in: &d)
        case "move_wall": try moveWall(a, in: &d, rooms)
        default: try remove(a, from: &d, rooms)
        }
        if tool == "add_roof", let there = d.shapes.first(where: { $0.kind == .roof && !old.contains($0.id) }), Solids.aFrame(editor.floors.map(\.drawing), over: there.center, floor: i) != nil {
            throw Refusal("Nothing was changed. This floor is inside an A-frame, which is its roof already.")
        }
        editor.go(to: i)  // so the person sees it happen
        editor.edit { $0 = d }
        editor.selection = editor.selection.filter { d[$0] != nil }
        editor.typing = nil
        if tool == "add_rooms" || tool == "add_area", let (lo, hi) = d.bounds(of: Set(d.shapes.map(\.id)).subtracting(old)) {
            let (p, q) = (editor.toScreen(lo), editor.toScreen(hi))
            if p.x < 0 || p.y < 0 || q.x > editor.canvasSize.width || q.y > editor.canvasSize.height { editor.zoomToFit() }
        }
        return Answer(text: "Done.\n\n" + describe(editor, floor: i, called: name))
    }

    /// The floor asked for by name, or the one showing.
    private static func floor(_ name: Any?, of editor: Editor) throws -> Int {
        guard let name = name as? String else { return editor.floor }
        guard let i = editor.floors.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Refusal("There is no floor called \"\(name)\". The floors are \(editor.floors.map { "\"\($0.name)\"" }.joined(separator: ", ")).")
        }
        return i
    }

    /// Where an empty floor's first room goes: the northwest corner of the nearest floor that has rooms, so the outside walls line up.
    private static func corner(for i: Int, of editor: Editor) -> Point {
        let near = editor.floors.indices.filter { $0 != i }.sorted { abs($0 - i) < abs($1 - i) }
        for rooms in near.lazy.map({ editor.floors[$0].drawing.rooms }) where !rooms.isEmpty {
            return Point(rooms.map(\.min.x).min()!, rooms.map(\.min.y).min()!)
        }
        return Point(0, 0)
    }

    private static func each(_ a: [String: Any], _ key: String, _ body: ([String: Any]) throws -> Void) throws {
        guard let list = a[key] as? [[String: Any]], !list.isEmpty else { throw Refusal("Give a list of \(key).") }
        for (i, item) in list.enumerated() {
            do { try body(item) } catch {
                let name = (item["name"] ?? item["room"]) as? String
                throw Refusal("Nothing was changed. Number \(i + 1) in the list\(name.map { " (\($0))" } ?? ""): \(error.localizedDescription).")
            }
        }
    }

    // MARK: Reading what Claude sends

    /// Lengths come as words with their unit, because a bare 12 could be feet or inches.
    static func length(_ a: [String: Any], _ key: String, signed: Bool = false) throws -> Double? {
        guard let raw = a[key], !(raw is NSNull) else { return nil }
        var s = (raw as? String ?? "\(raw)").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        if Double(s) == 0 { if signed { return 0 } else { throw Refusal("\(key) has to be more than zero") } }
        let minus = signed && s.hasPrefix("-")
        if minus { s.removeFirst() }
        guard Double(s) == nil else { throw Refusal("\(key) needs a unit, such as \"12 ft\" or \"30 in\"") }
        if signed, !s.contains(where: { "123456789".contains($0) }), s.contains("0") { return 0 }
        guard let v = UnitSystem.imperial.parse(s), v < 12 * 5280 else { throw Refusal("\(key) \"\(s)\" isn't a length Quadrille can read; try \"12 ft 6 in\" or \"3.8 m\"") }
        return minus ? -v : v
    }

    private static func needed(_ a: [String: Any], _ key: String) throws -> Double {
        guard let v = try length(a, key) else { throw Refusal("\(key) is missing") }
        return v
    }

    private typealias Rooms = (Drawing) -> [Room]

    private static func room(_ name: Any?, in all: [Room]) throws -> Room {
        guard let name = name as? String else { throw Refusal("the name of a room is missing") }
        let found = all.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        guard let r = found.first else {
            throw Refusal("there is no closed room called \"\(name)\"; the rooms are \(all.map { $0.name.isEmpty ? "(no name)" : $0.name }.joined(separator: ", "))")
        }
        guard found.count == 1 else { throw Refusal("more than one room is called \"\(name)\"") }
        return r
    }

    private static func side(_ a: [String: Any]) throws -> Side {
        guard let s = (a["side"] as? String).flatMap({ Side(rawValue: $0.lowercased()) }) else { throw Refusal("side has to be north, east, south or west") }
        return s
    }

    // MARK: Changes

    private static func addRoom(_ a: [String: Any], to d: inout Drawing, _ rooms: Rooms, _ setup: Setup, from first: Point) throws {
        guard let name = (a["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw Refusal("the room needs a name") }
        if rooms(d).contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { throw Refusal("there is already a room called that") }
        let (w, h) = (try needed(a, "width"), try needed(a, "depth"))
        guard min(w, h) >= 12 else { throw Refusal("rooms have to be at least 1 ft each way") }
        let corner: Point
        if a["next_to"] is String {
            let align = ["start": 0.0, "center": 0.5, "end": 1.0][a["align"] as? String ?? "start"]
            guard let align else { throw Refusal("align has to be start, center or end") }
            corner = try d.corner(beside: room(a["next_to"], in: rooms(d)), side(a), align: align, shift: length(a, "shift", signed: true) ?? 0, width: w, depth: h)
        } else if let x = try length(a, "x", signed: true), let y = try length(a, "y", signed: true) {
            corner = Point(x, y)
        } else if d.shapes.isEmpty {
            corner = first
        } else {
            throw Refusal("say where it goes, with next_to and side, or with x and y")
        }
        try d.addRoom(at: corner, width: w, depth: h, thickness: setup.wallThickness)
        d.add([label(name, in: corner, corner + Point(w, h))])
    }

    private static func addArea(_ a: [String: Any], to d: inout Drawing, _ rooms: Rooms) throws {
        guard let name = (a["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw Refusal("Nothing was changed. The area needs a name.") }
        guard let style = ["floor": LineStyle.dashed, "landscape": .dotted][a["kind"] as? String ?? ""] else { throw Refusal("Nothing was changed. kind has to be floor or landscape.") }
        let all = rooms(d)
        if (all.map(\.name) + d.areas(beside: all).map(\.name)).contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { throw Refusal("Nothing was changed. There is already a room or area called that.") }
        var s: Shape
        if let points = a["points"] as? [[String: Any]] {
            guard points.count > 2 else { throw Refusal("Nothing was changed. An outline needs at least three points.") }
            s = Shape(polygon: try points.map { Point(try place($0, "x"), try place($0, "y")) })
        } else {
            let (w, h) = (try needed(a, "width"), try needed(a, "depth")), p = Point(try place(a, "x"), try place(a, "y"))
            s = Shape(a["round"] as? Bool == true ? .ellipse : .rectangle, p, p + Point(w, h))
        }
        s.style = style
        guard s.isDrawable, min(s.width, s.depth) >= 12 else { throw Refusal("Nothing was changed. Areas have to be at least 1 ft each way.") }
        // Under everything drawn before it.
        d.shapes.insert(s, at: 0)
        let half = Point(s.width, s.depth) * (s.kind == .polygon ? 0.3 : 0.5)
        d.add([label(name, in: s.heart - half, s.heart + half)])
    }

    private static func place(_ a: [String: Any], _ key: String) throws -> Double {
        guard let v = try length(a, key, signed: true) else { throw Refusal("Nothing was changed. \(key) is missing.") }
        return v
    }

    /// A room's name, in the middle, as large as fits up to a readable size.
    private static func label(_ name: String, in lo: Point, _ hi: Point) -> Shape {
        let m = Editor.measure(name, textSize: 100)
        let size = min(10, (hi.x - lo.x) * 0.85 / m.x * 100, (hi.y - lo.y) * 0.5 / m.y * 100)
        let s = m * (size / 100)
        return Shape(text: name, at: (lo + hi - s) * 0.5, textSize: size, size: s)
    }

    private static func addOpening(_ a: [String: Any], to d: inout Drawing, _ rooms: Rooms, _ editor: Editor, floor i: Int) throws {
        let isGarage = a["type"] as? String == "garage_door", usual = isGarage ? Shape.usualGarage : Point(32, 80)
        guard let kind = isGarage ? .door : (a["type"] as? String).flatMap(Shape.Kind.init), kind == .door || kind == .window else { throw Refusal("type has to be door, garage_door or window") }
        let all = rooms(d), r = try room(a["room"], in: all), other = try (a["to"] as? String).map { try room($0, in: all) }
        let sill = try length(a, "sill", signed: true), height = try length(a, "height") ?? (isGarage ? usual.y : nil)
        if kind == .door, sill != nil { throw Refusal("a door has no sill") }
        if let sill, sill < 0 { throw Refusal("sill has to be 0 or more") }
        let corners = try (a["corners"] as? [[String: Any]]).map { try $0.map { Point(try length($0, "along", signed: true) ?? 0, try length($0, "up", signed: true) ?? 0) } }, fill = try filling(a)
        if kind == .door, corners != nil || fill != nil { throw Refusal("only a window can be another shape") }
        if let corners, !Shape.isPane(corners) || corners.contains(where: { $0.y < 0 }) { throw Refusal("those corners don't make a window: it needs at least three, in order around it, 6 in or more each way, with no sides that cross") }
        let around = corners.map { Box(around: $0) }
        let new = try d.addOpening(kind, in: r, side(a), to: other, near: around?.x0 ?? length(a, "from_corner", signed: true), width: around?.width ?? length(a, "width") ?? (kind == .door ? usual.x : 36), height: around?.height ?? height, sill: around?.y0 ?? sill,
                         hingeAtEnd: a["hinge"] as? String == "end", opensOut: a["opens"] as? String == "out")
        if isGarage { d.update([new.id]) { $0.swing |= 4 } }
        if let corners, let around, let w = new.host.flatMap({ d[$0] }) {
            // Along the wall's own way, which can be the other one.
            let isForward = try (w.b - w.a).dot(side(a).along) > 0
            d.update([new.id]) { s in s.setPane(corners.map { Point(s.along + ($0.x - around.middle) * (isForward ? 1 : -1), $0.y) }) }
        }
        if let fill { try self.fill(new.id, fill, in: &d, editor, floor: i) }
        if sill != nil || height != nil || corners != nil, let s = d[new.id], let e = wall(of: s, d, editor, floor: i), let b = e.box(of: s), !e.holds(b, s) {
            throw Refusal("that doesn't fit on the wall, which is \(UnitSystem.imperial.format(e.top(at: b.middle))) high there")
        }
    }

    private static func filling(_ a: [String: Any]) throws -> Bool? {
        guard let said = a["fill"] else { return nil }
        guard let how = said as? String, ["to_roof", "wall"].contains(how) else { throw Refusal("fill has to be to_roof or wall") }
        return how == "wall"
    }

    private static func fill(_ id: UUID, _ wide: Bool, in d: inout Drawing, _ editor: Editor, floor i: Int) throws {
        guard let s = d[id], let e = wall(of: s, d, editor, floor: i), let p = e.fill(s, wide: wide), e.reshape(id, to: p, in: &d) else { throw Refusal("there is no room to fill there") }
    }

    /// A spot in a room under one slope: the middle of the part of the room that slope is over. `faces` picks the slope.
    private static func overhead(_ r: Room, _ a: [String: Any], _ house: [Drawing], floor i: Int) throws -> Point {
        let faces = a["faces"] as? String
        if let faces, Side(rawValue: faces.lowercased()) == nil { throw Refusal("Nothing was changed. faces has to be north, east, south or west.") }
        var under: [String: [Point]] = [:], n = 24
        for x in 0..<n { for y in 0..<n {
            let p = Point(r.min.x + r.width * (Double(x) + 0.5) / Double(n), r.min.y + r.depth * (Double(y) + 0.5) / Double(n))
            guard r.contains(p), let s = Solids.slope(house, floor: i, at: p) else { continue }
            under["\(s.wall)\(Elevation(house, main: 0, floor: i, face: s)?.title.lowercased() ?? "")", default: []].append(p)
        } }
        n = under.count
        if under.isEmpty { throw Refusal("Nothing was changed. There is no roof over \(r.name) that can be reached from this floor. Except for an A-frame, give the floor the roof is on.") }
        if let faces { under = under.filter { $0.key.hasSuffix(faces.lowercased() + " slope") || $0.key.hasSuffix("flat roof") } }
        guard let most = under.values.max(by: { $0.count < $1.count }) else { throw Refusal("Nothing was changed. No slope over \(r.name) faces \(faces ?? "")\(n > 1 ? "" : "; there is only one").") }
        return most.reduce(Point(0, 0), +) * (1 / Double(most.count))
    }

    private static func addSkylight(_ a: [String: Any], to d: inout Drawing, _ rooms: Rooms, _ editor: Editor, floor i: Int) throws {
        var house = editor.floors.map(\.drawing)
        let r = try room(a["room"], in: rooms(d)), p = try overhead(r, a, house, floor: i)
        let size = Point(try length(a, "width") ?? Shape.usualSkylight.x, try length(a, "length") ?? Shape.usualSkylight.y)
        guard var s = Solids.skylight(house, floor: i, at: p, size: size, grid: 1) else { throw Refusal("Nothing was changed. That slope is too small for a skylight, or another roof crosses it there.") }
        guard s.span > size.x - 0.01, s.height > size.y - 0.01 else { throw Refusal("Nothing was changed. That is bigger than the slope over \(r.name).") }
        s.settled = false
        d.add([s])
        house[i] = d
        guard let e = wall(of: s, d, editor, floor: i), let was = e.box(of: s) else { return }
        let at = try Box(was.x0, length(a, "up_slope", signed: true) ?? was.y0, was.x1, (length(a, "up_slope", signed: true) ?? was.y0) + was.height).moved((length(a, "shift", signed: true) ?? 0) * east(e, s), 0)
        try check(at, s, on: e)
        e.put(s.id, at: at, in: &d)
    }

    /// East or south is to the viewer's right from one side of a wall, and to the left from the other.
    private static func east(_ e: Elevation, _ o: Shape) -> Double {
        let x = e.x(Point(1, 0)) - e.x(Point(0, 0)), y = e.x(Point(0, 1)) - e.x(Point(0, 0))
        return (abs(x) >= abs(y) - 1e-9 ? x : y) > 0 ? 1 : -1
    }

    private static func check(_ to: Box, _ o: Shape, on e: Elevation) throws {
        guard e.holds(to, o) else {
            throw Refusal("Nothing was changed. That doesn't fit on the \(e.isSlope ? "slope" : "wall"), which is \(e.isSlope ? UnitSystem.imperial.format(e.width) + " wide and " : "")\(UnitSystem.imperial.format(e.top(at: to.middle))) \(e.isSlope ? "long" : "high") there.")
        }
        if e.openings.contains(where: { $0.id != o.id && $0.box.x0 < to.x1 - 0.01 && $0.box.x1 > to.x0 + 0.01 && $0.box.y0 < to.y1 - 0.01 && $0.box.y1 > to.y0 + 0.01 }) {
            throw Refusal("Nothing was changed. It would overlap another \(e.isSlope ? "skylight" : "door or window").")
        }
    }

    /// The wall or slope an opening is in, seen straight on, with the floor as changed so far.
    private static func wall(of o: Shape, _ d: Drawing, _ editor: Editor, floor i: Int) -> Elevation? {
        var house = editor.floors.map(\.drawing)
        house[i] = d
        if o.kind == .skylight { return o.host.flatMap { Elevation(house, main: editor.floors.main, floor: i, face: WallFace($0, side: 1, slope: o.up)) } }
        return o.host.flatMap { d[$0] }.flatMap { Elevation(house, main: editor.floors.main, floor: i, face: Elevation.face($0, house, floor: i, near: o.center)) }
    }

    private static func changeOpening(_ a: [String: Any], in d: inout Drawing, _ editor: Editor, floor i: Int) throws {
        let match = d.shapes.filter { ($0.isOpening || $0.kind == .skylight) && short($0) == (a["id"] as? String)?.lowercased() }
        guard match.count == 1, let o = match.first else { throw Refusal("Nothing was changed. There is no single door, window or skylight with that id on this floor.") }
        if o.locked { throw Refusal("Nothing was changed. The person locked that \(o.kind.rawValue).") }
        try keepSettled([o], a)
        guard let e = wall(of: o, d, editor, floor: i), let was = e.box(of: o) else { throw Refusal("Nothing was changed. That wall is along the slope of an A-frame.") }
        let shift = try length(a, "shift", signed: true), sill = try length(a, "sill", signed: true), width = try length(a, "width"), height = try length(a, "height"), fill = try filling(a)
        if fill != nil, o.kind != .window { throw Refusal("Nothing was changed. Only a window in a wall can be filled out.") }
        guard fill != nil || shift != nil || sill != nil || width != nil || height != nil else { throw Refusal("Nothing was changed. Give a shift, sill, width, height or fill.") }
        if o.kind == .door, sill != nil { throw Refusal("Nothing was changed. A door has no sill.") }
        let middle = was.middle + (shift ?? 0) * east(e, o), w = width ?? was.width, y = sill ?? was.y0
        let to = Box(middle - w / 2, y, middle + w / 2, y + (height ?? was.height))
        // A filled window is made to fit again, so only the rest has to be right as it is.
        if fill == nil || to != was { try check(to, o, on: e) }
        e.put(o.id, at: to, in: &d)
        if let fill { do { try self.fill(o.id, fill, in: &d, editor, floor: i) } catch { throw Refusal("Nothing was changed. \(error.localizedDescription.prefix(1).uppercased() + error.localizedDescription.dropFirst()).") } }
    }

    private static func addStairs(_ a: [String: Any], to d: inout Drawing, _ rooms: Rooms) throws {
        let r = try room(a["room"], in: rooms(d))
        guard let up = (a["up"] as? String).flatMap({ Side(rawValue: $0.lowercased()) }) else { throw Refusal("up has to be north, east, south or west") }
        var s = Shape.stairs(at: r.min, width: try length(a, "width") ?? 36, run: try length(a, "run"), rise: try length(a, "climb") ?? Shape.usualRise, up: up)
        let spare = Point(r.width - s.width, r.depth - s.depth)
        guard spare.x > -0.01, spare.y > -0.01 else {
            let u = UnitSystem.imperial
            throw Refusal("Nothing was changed. Those stairs take \(u.format(s.width)) x \(u.format(s.depth)) (east-west x north-south), and \(r.name) is \(u.format(r.width)) x \(u.format(r.depth)).")
        }
        s.translate(Point(try length(a, "from_west", signed: true) ?? spare.x / 2, try length(a, "from_north", signed: true) ?? spare.y / 2))
        let inset = [Point(1, 1), Point(-1, 1), Point(-1, -1), Point(1, -1)]
        guard zip(s.corners, inset).allSatisfy({ Shape(polygon: r.inside).contains($0 + $1 * 0.02, slop: 0) }) else { throw Refusal("Nothing was changed. The stairs would run into the walls of \(r.name).") }
        if d.shapes.contains(where: { $0.kind == .stairs && $0.a.x < s.b.x && $0.b.x > s.a.x && $0.a.y < s.b.y && $0.b.y > s.a.y }) {
            throw Refusal("Nothing was changed. There are already stairs there.")
        }
        d.add([s])
    }

    private static func addRoof(_ a: [String: Any], to d: inout Drawing, _ rooms: Rooms, above: [Drawing]) throws {
        let names = ["a-frame": RoofStyle.aFrame, "gable": .gable, "hip": .hip, "shed": .shed, "flat": .flat]
        guard let style = names[(a["shape"] as? String ?? "").lowercased()] else { throw Refusal("shape has to be a-frame, gable, hip, shed or flat.") }
        var new: [Shape]
        if let over = a["rooms"] as? [String], !over.isEmpty {
            // One roof over the outside of these rooms.
            let all = rooms(d)
            var c: [Point] = []
            for r in try over.map({ try room($0, in: all) }) { c += [r.outside.min, r.outside.max] }
            new = [.roof(style, Point(c.map(\.x).min()!, c.map(\.y).min()!), Point(c.map(\.x).max()!, c.map(\.y).max()!))]
        } else {
            new = d.roofs(under: style == .aFrame ? nil : above.first)
            if new.isEmpty { throw Refusal(d.shapes.contains { $0.kind == .wall } ? "Nothing was changed. This floor has no part without rooms above it. Put the roof on the top floor." : "Nothing was changed. This floor has no walls to put a roof on.") }
        }
        if style == .aFrame, new.count > 1 { throw Refusal("Nothing was changed. One A-frame can't cover a house with wings. Give the rooms it goes over.") }
        let there = d.shapes.filter { $0.kind == .roof }
        if new.contains(where: { r in there.contains { $0.contains(r.center, slop: 0) || r.contains($0.center, slop: 0) } }) {
            throw Refusal("Nothing was changed. There is already a roof there; remove it first.")
        }
        if style != .aFrame, above.contains(where: { f in f.rooms.contains { room in new.contains { $0.contains(room.center, slop: 0) } } }) {
            throw Refusal("Nothing was changed. There are rooms above there, and only an A-frame goes over them. Put the roof on the top floor, or give the rooms of a lower wing.")
        }
        for i in new.indices { new[i].setRoof(style) }
        if let ridge = a["ridge"] as? String {
            guard ridge == "east-west" || ridge == "north-south" else { throw Refusal("ridge has to be east-west or north-south.") }
            guard style != .shed, style != .flat else { throw Refusal("A \(style.rawValue) roof has no ridge." + (style == .shed ? " Use climbs." : "")) }
            guard new.count == 1 else { throw Refusal("Nothing was changed. This house has wings, so its roof is \(new.count) pieces whose ridges follow from the plan. Leave ridge out, or add them one at a time with rooms.") }
            new[0].up = ridge == "east-west" ? .north : .east
        }
        if let said = a["climbs"] {
            guard let up = (said as? String).flatMap({ Side(rawValue: $0.lowercased()) }) else { throw Refusal("climbs has to be north, east, south or west.") }
            guard style == .shed else { throw Refusal("Only a shed roof climbs one way.") }
            for i in new.indices { new[i].up = up }
        }
        if let said = a["slope"], style != .flat {
            guard let v = (said as? String).flatMap({ text in text.contains { "/:°d".contains($0) } ? UnitSystem.imperial.parseSlope(text, degrees: true) : nil }), style.pitches.contains(v) else {
                throw Refusal("slope \"\(said)\" isn't one Quadrille can use; try \"6/12\" or \"60 degrees\"" + (style == .aFrame ? ", at least 30 degrees for an A-frame." : "."))
            }
            for i in new.indices { new[i].pitch = v }
        }
        if let v = try length(a, "overhang", signed: true) {
            guard (0...120).contains(v) else { throw Refusal("overhang has to be from 0 to 10 ft.") }
            for i in new.indices { new[i].overhang = v }
        }
        d.add(new)
    }

    private static func setLoft(_ a: [String: Any], in d: inout Drawing, house: [Drawing], floor i: Int, _ setup: Setup) throws {
        let whole = Solids.lofts(house, floor: i)
        guard whole.count == 1, var s = whole.first else { throw Refusal("Nothing was changed. This floor isn't inside an A-frame standing on a floor below it.") }
        let there = d.shapes.first { $0.kind == .loft && $0.host == s.host }
        try keepSettled([there].compactMap { $0 }, a)
        if there?.locked == true { throw Refusal("Nothing was changed. The person locked that floor.") }
        if let there { (s.id, s.settled, s.labeled, s.group) = (there.id, there.settled, there.labeled, there.group) }
        // An old railing would be left hanging at the old edge.
        let rails = there.map { t in d.railings(of: t, end: 0).union(d.railings(of: t, end: 1)) } ?? []
        try keepSettled(d.shapes.filter { rails.contains($0.id) }, a)
        if d.shapes.contains(where: { rails.contains($0.id) && $0.locked }) { throw Refusal("Nothing was changed. The person locked the railing.") }
        d.delete(rails)
        d.shapes.removeAll { $0.id == s.id }
        d.shapes.insert(s, at: 0)
        guard let depth = try length(a, "depth") else {
            if a["against"] != nil || a["railing"] as? Bool == true { throw Refusal("Nothing was changed. Give a depth too, or the floor goes from end to end.") }
            return
        }
        guard depth >= 24, depth <= s.loftLength + 0.01 else { throw Refusal("Nothing was changed. depth has to be from 2 ft to \(UnitSystem.imperial.format(s.loftLength)), the whole length.") }
        guard let against = (a["against"] as? String).flatMap({ Side(rawValue: $0.lowercased()) }) else { throw Refusal("Nothing was changed. against has to say which end wall the loft starts from: north, east, south or west.") }
        let ends = s.handles, out = (ends[1] - ends[0]) * (1 / s.loftLength), way = out.dot(against.out)
        guard abs(way) > 0.7 else { throw Refusal("Nothing was changed. The ridge runs the other way, so the loft starts from \(abs(out.x) > 0.7 ? "east or west" : "north or south").") }
        let fixed = way > 0 ? 1 : 0
        d.moveCorner(1 - fixed, of: s.id, to: ends[fixed] + out * (way > 0 ? -depth : depth))
        guard a["railing"] as? Bool == true, depth < s.loftLength - 1, let now = d[s.id] else { return }
        let e = now.loftEnds[1 - fixed], back = out * ((way > 0 ? 1 : -1) * setup.wallThickness / 2)
        var rail = Shape(.wall, e.0 + back, e.1 + back)
        (rail.thickness, rail.height) = (setup.wallThickness, 36)
        d.add([rail])
    }

    private static func setGround(_ a: [String: Any], in d: inout Drawing) throws {
        if let flat = a["level_areas"] as? [[String: Any]] {
            for f in flat {
                let name = (f["area"] as? String ?? "").lowercased(), found = d.areas(beside: d.rooms).filter { $0.name.lowercased() == name }
                guard found.count == 1, let area = found.first?.shape else { throw Refusal("Nothing was changed. There is no single area called \"\(name)\" on the main floor.") }
                guard area.style == .dotted else { throw Refusal("Nothing was changed. \(found[0].name) is a floor area. Only landscape can be levelled.") }
                let old = d.pads.filter { $0.area.id == area.id }.map(\.mark)
                if old.contains(where: \.locked) { throw Refusal("Nothing was changed. The person locked a ground mark.") }
                try keepSettled(old, a)
                d.delete(Set(old.map(\.id)))
                guard let below = try length(f, "below", signed: true) else { continue }
                guard d.landscape(at: area.heart)?.id == area.id else { throw Refusal("Nothing was changed. Another landscape area lies over the middle of \(found[0].name).") }
                d.add([.grade(at: area.heart, below: below)])
            }
            if a["marks"] == nil { return }
        }
        guard let list = a["marks"] as? [[String: Any]], list.count <= 2 else { throw Refusal("Nothing was changed. Give marks as a list of one or two, or an empty list for level ground at the main floor.") }
        let old = d.grades
        if old.contains(where: \.locked) { throw Refusal("Nothing was changed. The person locked a ground mark.") }
        try keepSettled(old, a)
        let new = try list.map { m -> Shape in
            guard let v = try length(m, "below", signed: true) else { throw Refusal("Nothing was changed. below is missing.") }
            return .grade(at: Point(try place(m, "x"), try place(m, "y")), below: v)
        }
        if new.count == 2, (new[0].a - new[1].a).length < 12 { throw Refusal("Nothing was changed. The two marks have to be at least 1 ft apart.") }
        let inside = new.compactMap { d.landscape(at: $0.a) }
        if let area = inside.first { throw Refusal("Nothing was changed. One of those marks is inside a landscape area\(d.areas(beside: d.rooms).first { $0.shape.id == area.id }.map { ", " + $0.name } ?? ""), where it would level only that. Use level_areas for it, or put the mark elsewhere.") }
        d.delete(Set(old.map(\.id)))
        d.add(new)
    }

    private static func moveWall(_ a: [String: Any], in d: inout Drawing, _ rooms: Rooms) throws {
        let r = try room(a["room"], in: rooms(d)), s = try side(a)
        guard let by = try length(a, "by", signed: true), by != 0 else { throw Refusal("by is missing") }
        let before = d
        try d.moveWall(s, of: r, by: by)
        try keepSettled(before.shapes.filter { $0.kind == .wall && $0.settled && d[$0.id] != $0 }, a)
    }

    private static func remove(_ a: [String: Any], from d: inout Drawing, _ rooms: Rooms) throws {
        let ids = a["ids"] as? [String] ?? [], names = a["rooms"] as? [String] ?? []
        guard !ids.isEmpty || !names.isEmpty else { throw Refusal("Give ids or rooms to remove.") }
        var gone: [Shape] = []
        for id in ids {
            let match = d.shapes.filter { short($0) == id.lowercased() }
            guard match.count == 1 else { throw Refusal("Nothing was removed. There is no single thing with the id \(id).") }
            gone += match
        }
        let all = rooms(d)
        // An area's name goes with it, or it would name the room around it.
        let named = Set(d.areas(beside: all).filter { area in gone.contains { $0.id == area.shape.id } }.flatMap(\.words))
        gone += d.shapes.filter { named.contains($0.id) }
        for name in names {
            let r = try room(name, in: all)
            gone += d.shapes.filter { ($0.kind == .text || $0.kind == .stairs) && r.contains($0.center) }
            // Walls another room also needs stay.
            let own = Side.allCases.flatMap { s in d.face(s, of: r).map { d.walls(s, at: $0.at, from: $0.from, to: $0.to) } ?? [] }
            gone += own.filter { w in
                let u = (w.b - w.a) * (1 / w.length), n = Point(-u.y, u.x) * (w.thickness / 2 + 1)
                return !stride(from: 1.0, to: w.length, by: 2).contains { t in
                    [w.a + u * t + n, w.a + u * t - n].contains { p in
                        !r.contains(p) && all.contains { $0.contains(p) && !names.map { $0.lowercased() }.contains($0.name.lowercased()) }
                    }
                }
            }
        }
        if gone.contains(where: \.locked) { throw Refusal("Nothing was removed. The person locked part of that.") }
        let removed = Set(gone.map(\.id))
        try keepSettled(gone + d.shapes.filter { $0.settled && $0.host.map(removed.contains) ?? false }, a)
        d.delete(removed)
    }

    /// Settled means the person has decided. Claude only changes that when they ask it to.
    private static func keepSettled(_ touched: [Shape], _ a: [String: Any]) throws {
        guard a["person_asked"] as? Bool != true, touched.contains(where: \.settled) else { return }
        throw Refusal("Nothing was changed: that would change walls or openings the person has settled. Check with them first, then send person_asked: true.")
    }

    // MARK: Describing

    static func short(_ s: Shape) -> String { String(s.id.uuidString.prefix(8)).lowercased() }

    private static func daylight(_ a: [String: Any], _ editor: Editor) throws -> Daylight? {
        func pick<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let said = a[key] else { return nil }
            guard let v = (said as? String).flatMap(T.init(rawValue:)) else { throw Refusal("\(key) has to be one of: \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return v
        }
        let time = try pick("time", Daylight.Time.self), season = try pick("season", Daylight.Season.self)
        guard time != nil || season != nil else { return nil }
        guard editor.setup.hasWalls else { throw Refusal("Sunlight is only for house drawings.") }
        return Daylight(time ?? .midday, season ?? .between, latitude: editor.setup.latitude, north: editor.setup.north)
    }

    /// Where the sun is, and what it reaches, in words: walls can hide a room in the picture.
    private static func sun(_ l: Daylight, on floors: [Floor], only: Int?) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        var out = ["\n\nReal sun, \(l.season.rawValue), \(l.time.rawValue), at latitude \(Int(abs(l.latitude).rounded()))° \(l.latitude < 0 ? "S" : "N"): \(Int(l.height.rounded()))° up, from true \(names[Int((l.bearing / 45).rounded()) % 8]). \(trueNorth(l.north))"]
        out.append("Share of each room's floor in direct sun, with doors open and a ceiling over every room but those under a skylight; trees and neighbors are not counted\(floors.contains { $0.drawing.shapes.contains { $0.kind == .roof } } ? ", but the roof and its eaves are" : ""):")
        for (f, rooms) in zip(only.map { [floors[$0]] } ?? floors, Solids.sunOnFloors(floors.map(\.drawing), only: only, light: l, main: floors.main)) {
            for r in rooms { out.append("- \(f.name), \(r.room.name.isEmpty ? "unnamed room" : r.room.name): \(r.share == 0 ? "none" : r.share < 0.01 ? "under 1%" : "\(Int((r.share * 100).rounded()))%")") }
        }
        return out.joined(separator: "\n")
    }

    /// Rooms' sides and the views are named by the page, so say when that isn't the real compass.
    private static func trueNorth(_ north: Double) -> String {
        north == 0 ? "True north is the top of the page." : "These tools call the top of the page north, but true north is turned \(Int(abs(north).rounded()))° \(north > 0 ? "clockwise" : "counterclockwise") from it."
    }

    static func describe(_ editor: Editor, floor i: Int, called name: String) -> String {
        let d = editor.floors[i].drawing, u = editor.units, house = editor.floors.map(\.drawing), rooms = Solids.rooms(house, floor: i), settled = { (s: Shape) in (s.settled ? ", settled" : ", pencil") + (s.locked ? ", locked" : "") }
        func size(_ v: Double) -> String { u.format(v) }
        func place(_ v: Double) -> String { abs(v) < 0.03 ? "0" : (v < 0 ? "-" : "") + u.format(abs(v)) }
        func at(_ p: Point) -> String { "(\(place(p.x)), \(place(p.y)))" }
        func called(_ r: Room) -> String { r.name.isEmpty ? "unnamed room" : r.name }
        func beyond(_ p: Point) -> String { rooms.first { $0.contains(p) }.map(called) ?? "outside" }

        var out = ["Drawing \"\(name)\", floor \"\(editor.floors[i].name)\" (\(i + 1) of \(editor.floors.count), counting up)\(i == editor.floor ? "" : ", not the one showing"). x runs east, y runs south." + (editor.setup.north == 0 ? "" : " " + trueNorth(editor.setup.north))]
        var reached: Set<String> = []
        let walls = d.shapes.filter { $0.kind == .wall && $0.length > 0 }, openings = d.shapes.filter(\.isOpening)
        var openingLines: [String] = []
        for o in openings {
            guard o.length > 0 else { continue }
            let v = (o.b - o.a) * (1 / o.length), n = Point(-v.y, v.x) * (o.thickness / 2 + 1)
            let (left, right) = (beyond(o.center + n), beyond(o.center - n))
            var line = "- \(o.isGarage ? "garage door" : o.kind.rawValue) \(short(o)): \(size(o.span)) wide, between \(left) and \(right), centered at \(at(o.center))"
            if o.kind == .door {
                reached.formUnion([left, right])
                line += o.isGarage ? ", rolls up into \(o.swing & 2 == 0 ? left : right)" : ", opens into \(o.swing & 2 == 0 ? left : right), hinge at \(at(o.swing & 1 == 0 ? o.a : o.b))"
            }
            if let over = Solids.ground(over: o, house, main: editor.floors.main, floor: i) {
                line += over >= o.height ? " (UNDER THE GROUND)" : " (THE GROUND outside is \(size(over)) above its bottom)"
            }
            line += ", \(size(o.height)) high" + (o.kind == .window ? ", sill \(o.lift < 0.01 ? "at the floor" : size(o.lift) + " up")" : "")
            if o.isOdd {
                // From the west or north end, whichever way the wall runs.
                let run = o.b - o.a, isBack = abs(run.x) >= abs(run.y) ? run.x < 0 : run.y < 0
                let corners = o.points.map { "(\(place((isBack ? 1 - $0.x : $0.x) * o.span)), \(place(o.lift + $0.y * o.height)))" }
                line += ", not a rectangle: corners at \(corners.joined(separator: ", ")), measured from its \(abs(run.x) >= abs(run.y) ? "west" : "north") end and up from the floor"
            }
            openingLines.append(line + settled(o))
        }
        let main = editor.floors.main, marks = house[main].grades
        var levelled: [String] = []
        for p in house[main].pads {
            let name = house[main].areas(beside: house[main].rooms).first { $0.shape.id == p.area.id }?.name ?? ""
            levelled.append("\n\(name.isEmpty ? "An unnamed landscape area" : name) is level, \(abs(p.mark.lift) < 0.01 ? "even with \(editor.floors[main].name)" : size(abs(p.mark.lift)) + (p.mark.lift > 0 ? " below " : " above ") + editor.floors[main].name), with a straight step where the ground around it is higher or lower." + settled(p.mark))
        }
        if main > 0 || !marks.isEmpty {
            let said = marks.map { "\(abs($0.lift) < 0.01 ? "level with it" : size(abs($0.lift)) + ($0.lift > 0 ? " below it" : " above it")) at \(at($0.a))" + settled($0) }
            out.append("\nGround, measured from \(editor.floors[main].name): " + (said.isEmpty ? "level, just under that floor" : said.joined(separator: "; ") + (marks.count > 1 ? "; an even slope through both" : "; level all around"))
                + (i < main ? ". This floor is a basement." : "."))
        }
        out += levelled
        out.append("\nRooms, by clear inside size (east-west x north-south):" + (rooms.isEmpty ? " none" : ""))
        for r in rooms {
            out.append("- \(called(r)): \(size(r.width)) x \(size(r.depth)), \(u.formatArea(r.area)), northwest inside corner \(at(r.min))"
                + (r.isBox ? "" : ", not a plain rectangle, so the sizes are its widest") + (reached.contains(called(r)) ? "" : ", NO DOOR"))
        }
        out.append("\nWalls, by center line:" + (walls.isEmpty ? " none" : ""))
        out += walls.map { "- wall \(short($0)): \(at($0.a)) to \(at($0.b)), \(size($0.thickness)) thick" + settled($0) }
        out.append("\nDoors and windows:" + (openings.isEmpty ? " none" : ""))
        out += openingLines
        let lights = d.shapes.filter { $0.kind == .skylight }
        if !lights.isEmpty { out.append("\nSkylights, sized along the slope:") }
        for s in lights {
            let slope = s.host.flatMap { Elevation(house, main: editor.floors.main, floor: i, face: WallFace($0, side: 1, slope: s.up)) }?.title.lowercased() ?? "roof"
            out.append("- skylight \(short(s)): \(size(s.span)) wide and \(size(s.height)) long, in the \(slope), \(s.lift < 0.01 ? "at its foot" : size(s.lift) + " up from its foot"), centered at \(at(s.center)), over \(beyond(s.center))" + settled(s))
        }
        for h in Solids.headroom(house, floor: i, clear: Renderer.standing(u)) {
            out.append("\n\(h.isFoot ? "An A-frame's slope meets this floor" : "An A-frame's ceiling is \(size(Renderer.standing(u))) high") along the line from \(at(h.a)) to \(at(h.b))\(h.isFoot ? "" : ", and lower outside it").")
        }
        let areas = d.areas(beside: rooms)
        if !areas.isEmpty { out.append("\nAreas, marked by a dashed outline for floor or a dotted one for landscape:") }
        for (s, name, _) in areas {
            let turned = abs(s.rotation) > 0.001 ? ", turned \(Int((s.rotation * 180 / .pi).rounded())) degrees" : ""
            out.append("- \(name.isEmpty ? "unnamed area" : name) \(short(s)): \(s.style == .dashed ? "floor" : "landscape"), \(size(s.width)) x \(size(s.depth)), \(u.formatArea(s.size)), centered at \(at(s.center)), in \(beyond(s.heart))" + turned + settled(s))
        }
        let rest = d.shapes.filter { $0.kind != .wall && $0.kind != .grade && $0.kind != .skylight && !$0.isOpening && !$0.isArea }
        if !rest.isEmpty { out.append("\nEverything else:") }
        for s in rest {
            let what = s.kind == .text ? "words \(short(s)) \"\(s.text)\"" : "\(s.style == .solid ? "" : s.style.rawValue + " ")\(s.kind.rawValue) \(short(s))"
            switch s.kind {
            case .line:
                let heads = ["", ", arrowhead at the second end", ", arrowhead at the first end", ", arrowheads at both ends"][s.heads & 3]
                out.append("- \(what): \(at(s.a)) to \(at(s.b))" + heads + settled(s))
            case .stairs:
                let (foot, top) = (s.path(0), s.path(1)), way = top - foot
                let toward = abs(way.x) > abs(way.y) ? (way.x > 0 ? "east" : "west") : (way.y > 0 ? "south" : "north")
                var line = "- \(what): climbs \(size(s.height)) toward the \(toward), from \(at(foot)) to \(at(top)), \(size(s.up == .east || s.up == .west ? s.depth : s.width)) wide, in \(beyond(s.center)); \(s.risers) steps, \(size(s.stepHeight)) high and \(size(s.tread)) deep"
                if s.tread < Shape.shortestTread - 0.01 { line += " (TOO STEEP: needs \(size(Double(s.risers - 1) * Shape.shortestTread)) of length)" }
                if i + 1 < editor.floors.count, way.length > 0 {
                    let landing = top + way * (12 / way.length)
                    let room = Solids.rooms(house, floor: i + 1).first { $0.contains(landing) }.map(called)
                    line += "; steps off into \(room ?? "NO ROOM") on \(editor.floors[i + 1].name)"
                }
                out.append(line + settled(s))
            case .loft:
                let open = zip(s.handles, Solids.openEnds(house, floor: i, of: s)).filter(\.1).map { at($0.0) }
                out.append("- floor inside the A-frame \(short(s)): \(size(s.width)) x \(size(s.depth)) centered at \(at(s.center))" + (open.isEmpty ? ", from end to end" : ", open to below past the edge at \(open.joined(separator: " and "))") + settled(s))
            case .roof:
                let slope = s.roof == .flat ? "" : ", slope \(u.formatSlope(s.pitch, degrees: s.roof == .aFrame || u == .metric))"
                let square = abs(remainder(s.rotation, .pi / 2)) < 0.001
                let toward = s.up.out.rotated(by: s.rotation), level = abs(toward.y) > abs(toward.x)
                let way = s.roof == .flat || !square ? "" : s.roof == .shed ? ", climbs toward the \(level ? (toward.y < 0 ? "north" : "south") : (toward.x > 0 ? "east" : "west"))" : ", ridge runs \(level ? "east-west" : "north-south")"
                let peak = s.roof == .flat ? "" : ", rises \(size(s.roofRise)) inside, from \(s.roof == .aFrame ? "this floor" : "the top of the walls")"
                let turned = abs(s.rotation) > 0.001 ? ", turned \(Int((s.rotation * 180 / .pi).rounded())) degrees" : ""
                out.append("- roof \(short(s)): \(s.roof.name), over \(size(s.width)) x \(size(s.depth)) centered at \(at(s.center))" + turned + slope + way + peak + ", overhang \(s.overhang == 0 ? "0" : size(s.overhang))" + settled(s))
            case .text:
                let area = areas.first { $0.words.contains(s.id) }.map { $0.name.isEmpty ? "an area" : "the area \($0.name)" }
                out.append("- \(what): centered at \(at(s.center)), in \(area ?? beyond(s.center))")
            default:
                let turned = abs(s.rotation) > 0.001 ? ", turned \(Int((s.rotation * 180 / .pi).rounded())) degrees" : ""
                out.append("- \(what): \(size(s.width)) x \(size(s.depth)), centered at \(at(s.center)), in \(beyond(s.center))" + turned + settled(s))
            }
        }
        if editor.floors.count > 1 { out.append("\nOther floors, top first, on the same x and y. Read one with its name for more:") }
        for (j, f) in editor.floors.enumerated().reversed() where j != i {
            let rooms = Solids.rooms(house, floor: j).map { "\(called($0)) \(size($0.width)) x \(size($0.depth)) at \(at($0.min))" }
            let areas = f.drawing.areas(beside: Solids.rooms(house, floor: j)).map { $0.name.isEmpty ? "unnamed" : $0.name }
            out.append("- \(f.name), \(j > i ? "above" : "below"): " + (rooms.isEmpty ? "no rooms" : rooms.joined(separator: "; ")) + (f.drawing.shapes.contains { $0.kind == .roof } ? "; has a roof" : "") + (areas.isEmpty ? "" : "; areas: " + areas.joined(separator: ", ")))
        }
        return out.joined(separator: "\n")
    }
}
