import AppKit
import SketchCore

typealias Shape = SketchCore.Shape
typealias Point = SketchCore.Point

public enum Tool: String, CaseIterable {
    case select, hand, wall, door, window, stairs, roof, grade, line, rectangle, ellipse, polygon, text, tape
    case resistor, capacitor, diode, battery, toggle, ground

    /// The toolbar for each kind of drawing. Blank paper gets only lines and basic shapes.
    static func all(for project: Setup.Project) -> [Tool] {
        switch project {
        case .blank: [.select, .hand, .line, .rectangle, .ellipse, .polygon, .text, .tape]
        case .house: [.select, .hand, .wall, .door, .window, .stairs, .roof, .grade, .line, .rectangle, .ellipse, .polygon, .text, .tape]
        case .circuit: [.select, .hand, .line, .resistor, .capacitor, .diode, .battery, .toggle, .ground, .rectangle, .ellipse, .text, .tape]
        case .parts: [.select, .hand, .tape, .line, .rectangle, .ellipse, .polygon, .text]
        }
    }

    func name(in project: Setup.Project) -> String {
        switch (self, project) {
        case (.line, .circuit): "wire"
        case (.rectangle, .circuit): "block"
        case (.toggle, _): "switch"
        case (.tape, _): "tape measure"
        case (.grade, _): "ground mark"
        default: rawValue
        }
    }

    /// Circuits use the letters found on circuit diagrams: R for resistor, C for capacitor.
    func key(in project: Setup.Project) -> String {
        switch self {
        case .select: "V"
        case .hand: "H"
        case .wall: "W"
        case .door: "D"
        case .window: "N"
        case .stairs: "U"
        case .roof: "F"
        case .grade: "G"
        case .line: project == .circuit ? "W" : "L"
        case .rectangle: project == .circuit ? "B" : "R"
        case .ellipse: "O"
        case .polygon: "P"
        case .text: "T"
        case .tape: "M"
        case .resistor: "R"
        case .capacitor: "C"
        case .diode: "D"
        case .battery: "E"
        case .toggle: "K"
        case .ground: "G"
        }
    }
    /// Walls and circuit parts have drawn icons instead.
    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .hand: "hand.raised"
        case .line: "line.diagonal"
        case .door: "door.left.hand.open"
        case .window: "window.vertical.closed"
        case .stairs: "stairs"
        case .roof: "house.lodge"
        case .grade: "arrowtriangle.down"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .polygon: "hexagon"
        case .text: "textformat"
        case .tape: "ruler"
        case .wall, .resistor, .capacitor, .diode, .battery, .toggle, .ground: ""
        }
    }
    var shape: Shape.Kind? { Shape.Kind(rawValue: rawValue) }
    var part: Part? { Part(rawValue: rawValue) }
}

/// A size being typed straight onto the selected shape.
struct Typing: Equatable {
    var dimension: Measure
    var text: String
}

@MainActor
public final class Editor: ObservableObject {
    private struct Snapshot {
        var floors: [Floor]
        var floor: Int
    }

    @Published private(set) var floors = [Floor(name: "Floor 1")]
    @Published private(set) var floor = 0
    @Published var selection: Set<UUID> = []
    @Published var tool: Tool = .line {
        didSet {
            if tool != .polygon { polygon = [] }
            if tool != .tape { tape = nil }
        }
    }
    /// What new lines and shapes are drawn with.
    @Published var lineStyle = LineStyle.solid
    @Published var lineHeads = 0
    /// Settings of the current drawing.
    @Published var setup = Setup(.blank) {
        didSet { if setup != oldValue && !loading { changed(.changeDone) } }
    }
    /// Settings being picked on the start screen; nil when it is closed.
    @Published var choosing: Setup?
    @Published var typing: Typing?
    /// Shape under the pointer while it is being drawn.
    @Published var draft: Shape?
    /// A circuit part being placed.
    @Published var placing: [Shape] = []
    /// Corners placed so far with the polygon tool, and where the pointer is now.
    @Published var polygon: [Point] = []
    @Published var pointer = Point(0, 0)
    @Published var marquee: CGRect?
    /// The tape measure's two ends. It isn't part of the drawing.
    @Published var tape: (from: Point, to: Point)?
    /// Set while the 3/4 view is showing.
    @Published var peek: Peek?
    /// Set while one wall is seen straight on. The view of the plan waits here until then.
    @Published private(set) var facing: WallFace?
    private var planView = (origin: Point(0, 0), zoom: 1.0, floor: 0)
    /// Lines the pointer has caught on in the wall view.
    @Published var caught: [Caught] = []
    struct Caught: Equatable { var isUpright: Bool, at: Double }
    var elevation: Elevation? { facing.flatMap { Elevation(floors.map(\.drawing), main: floors.main, floor: floor, face: $0) } }
    struct Peek: Equatable { var corner = 0; var allFloors = false }
    /// The real sun in the 3/4 view; without a time, the light follows the viewer.
    @Published var sunTime: Daylight.Time?
    @Published var sunSeason = Daylight.Season.between
    @Published var roofView = RoofView.off
    /// Whether the ground is broken away in front of a basement in the 3/4 view.
    @Published var groundView = GroundView.cutaway
    var isSunk: Bool { setup.hasWalls && Solids.isSunk(floors.map(\.drawing), main: floors.main) }
    /// Whether the 3/4 view shows the names of rooms and areas.
    @Published var showNames = true
    var hasNames: Bool { setup.hasWalls && floors.contains { $0.drawing.shapes.contains { $0.kind == .text } } }
    /// In a house, a closed shape with a broken outline is an area.
    func isArea(_ s: Shape) -> Bool { setup.hasWalls && s.isArea }
    var hasRoof: Bool { floors.contains { $0.drawing.shapes.contains { $0.kind == .roof } } }
    /// Whether the panel for north and latitude is open.
    @Published var aimingSun = false
    var daylight: Daylight? {
        guard setup.hasWalls, let sunTime else { return nil }
        return Daylight(sunTime, sunSeason, latitude: setup.latitude, north: setup.north)
    }
    /// Paper position at the window's top-left corner, and zoom in points per inch.
    @Published var origin = Point(-120, -72)
    @Published var zoom = 32.0 / 12
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var loading = false
    private var fitWhenShown = false
    var canvasSize = CGSize.zero

    var focusCanvas: () -> Void = {}
    /// Puts any words still being typed into the drawing.
    var finishText: () -> Void = {}
    /// Tells the document it has unsaved changes.
    var changed: (NSDocument.ChangeType) -> Void = { _ in }

    init(showsStart: Bool = true) {
        if showsStart { choosing = Setup(.house) }
    }

    var drawing: Drawing {
        get { floors[floor].drawing }
        set { floors[floor].drawing = newValue }
    }
    var units: UnitSystem { setup.units }
    var tools: [Tool] { facing == nil ? Tool.all(for: setup.project) : facing?.slope == nil ? [.select, .hand, .door, .window, .polygon] : [.select, .hand, .window] }
    var grid: Grid { Grid(pointsPerInch: zoom, units: units) }
    var snapper: Snapper {
        plainSnapper.catching(floor > 0 && setup.hasWalls ? Solids.loftGuides(floors.map(\.drawing), floor: floor, thickness: setup.wallThickness) : ([], []))
    }
    /// For the edge of a loft, which shouldn't catch on the places for a railing along itself.
    var plainSnapper: Snapper {
        Snapper(grid: grid.snap, reach: 10 / zoom, isometric: setup.paper == .isometric,
                guides: floorBelow?.shapes.filter { $0.kind != .text }.flatMap(\.corners) ?? [])
    }
    /// The tape also catches on the real faces of walls, not only their center lines.
    var tapeSnapper: Snapper {
        var s = snapper
        let faces = drawing.wallFaces
        s.guides += faces.corners
        s.edges = faces.edges
        return s
    }
    /// Roofs reach the outside of the walls, so they catch on wall faces and not on center lines.
    var roofSnapper: Snapper {
        var s = Snapper(grid: grid.snap, reach: 10 / zoom)
        let faces = drawing.wallFaces, below = floorBelow?.wallFaces
        s.guides = faces.corners + (below?.corners ?? [])
        s.edges = faces.edges + (below?.edges ?? [])
        return s
    }
    /// Where an A-frame's slope meets this floor, and where it is too low to stand.
    var headroom: [Headroom] { Solids.headroom(floors.map(\.drawing), floor: floor, clear: Renderer.standing(units)) }
    /// Whether the middle of a roof on this floor has rooms on top of it.
    func isBuiltOver(_ r: Shape) -> Bool { floors[(floor + 1)...].contains { $0.drawing.rooms.contains { $0.contains(r.center) } } }
    var renderer: Renderer { Renderer(zoom: zoom, origin: origin, size: canvasSize, setup: setup) }
    /// False while the start screen or the 3/4 view covers the paper.
    var isDrawing: Bool { choosing == nil && peek == nil }
    var peekFaces: [Face] { peekScene.faces }
    var peekScene: Solids.Scene {
        guard let p = peek else { return .init() }
        return Solids.scene(of: floors.map(\.drawing), only: p.allFloors ? nil : floor, corner: p.corner, light: daylight, roof: roofView, areas: setup.hasWalls, names: hasNames && showNames, main: floors.main, ground: groundView)
    }
    /// The one floor in the 3/4 view, or nil for all of them. The plan goes to the same floor.
    var peekFloor: Int? {
        get { peek?.allFloors == true ? nil : floor }
        set {
            if let newValue { go(to: newValue) }
            peek?.allFloors = newValue == nil
        }
    }
    /// A slope runs past every floor inside it, so its skylights can belong to any of them.
    func find(_ id: UUID) -> Shape? { drawing[id] ?? floors.lazy.compactMap { $0.drawing[id] }.first }
    /// Skylights over this floor that belong to a floor above.
    var skylightsAbove: Drawing {
        let roofs = Set(floors[...floor].flatMap(\.drawing.shapes).filter { $0.kind == .roof && $0.roof == .aFrame }.map(\.id))
        var d = Drawing()
        d.shapes = floors[(floor + 1)...].flatMap(\.drawing.shapes).filter { $0.kind == .skylight && $0.host.map(roofs.contains) ?? false }
        return d
    }
    var floorBelow: Drawing? { floor > 0 ? floors[floor - 1].drawing : nil }
    var selected: Shape? { selection.count == 1 ? drawing[selection.first!] : nil }
    var selectedShapes: [Shape] { drawing.shapes.filter { selection.contains($0.id) } }
    /// The part of the selection that isn't locked.
    var movable: Set<UUID> { Set(selectedShapes.filter { !$0.locked }.map(\.id)) }
    var canUndo: Bool { !undoStack.isEmpty && isDrawing }
    var canRedo: Bool { !redoStack.isEmpty && isDrawing }

    // MARK: Starting and opening

    /// Return on the start screen.
    func start(_ chosen: Setup) {
        loading = true
        setup = chosen
        loading = false
        choosing = nil
        facing = nil
        tool = chosen.hasWalls ? .wall : .line
        zoom = 16 / chosen.square
        origin = Point(-20 * chosen.square, -12 * chosen.square)
        focusCanvas()
    }

    var file: SketchFile { SketchFile(setup: setup, floors: floors) }

    func load(_ file: SketchFile) {
        loading = true
        setup = file.setup
        loading = false
        (floors, floor, choosing) = (file.floors, 0, nil)
        // Words saved when the lettering was different: fit their boxes to it, around the same middle.
        for i in floors.indices {
            floors[i].drawing.update(Set(floors[i].drawing.shapes.filter { $0.kind == .text }.map(\.id))) {
                let size = Self.measure($0.text, textSize: $0.textSize), c = $0.center
                ($0.a, $0.b) = (c - size * 0.5, c + size * 0.5)
            }
        }
        (undoStack, redoStack, selection, typing, draft, placing, facing) = ([], [], [], nil, nil, [], nil)
        tool = .select
        if canvasSize == .zero { fitWhenShown = true } else { zoomToFit() }
    }

    func canvasResized(_ size: CGSize) {
        canvasSize = size
        guard fitWhenShown, size.width > 0 else { return }
        fitWhenShown = false
        DispatchQueue.main.async { self.zoomToFit() }
    }

    // MARK: View

    func toPaper(_ p: CGPoint) -> Point { Point(origin.x + p.x / zoom, origin.y + p.y / zoom) }
    func toScreen(_ p: Point) -> CGPoint { CGPoint(x: (p.x - origin.x) * zoom, y: (p.y - origin.y) * zoom) }

    func zoom(by factor: Double, at p: CGPoint) {
        let fixed = toPaper(p)
        zoom = min(1600, max(0.02, zoom * factor))
        origin = Point(fixed.x - p.x / zoom, fixed.y - p.y / zoom)
    }

    func zoomCentered(by factor: Double) {
        zoom(by: factor, at: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
    }

    func zoomToFit() {
        if let e = elevation {
            guard canvasSize.width > 0 else { return }
            let ground = e.ground.map { min($0.0.y, $0.1.y) } ?? 0, low = max(min(0, ground), -e.height), top = e.height
            let across = max(canvasSize.width - 320, 100), down = max(canvasSize.height - 240, 100)
            zoom = min(1600, max(0.02, min(across / max(e.width, 1), down / max(top - low, 1))))
            origin = Point(e.width / 2 - canvasSize.width / 2 / zoom, -(top + low) / 2 - canvasSize.height / 2 / zoom)
            return
        }
        guard let (lo, hi) = drawing.bounds(of: Set(drawing.shapes.map(\.id))), canvasSize.width > 0 else { return }
        let across = max(canvasSize.width - 160, 100), down = max(canvasSize.height - 200, 100)
        zoom = min(1600, max(0.02, min(across / max(hi.x - lo.x, 0.1), down / max(hi.y - lo.y, 0.1))))
        origin = Point((lo.x + hi.x) / 2 - canvasSize.width / 2 / zoom, (lo.y + hi.y) / 2 - canvasSize.height / 2 / zoom)
    }

    // MARK: One wall, straight on

    /// Turns to face a wall, or the wall a door or window is in.
    func face(_ s: Shape, near p: Point? = nil) {
        guard setup.hasWalls else { return }
        let house = floors.map(\.drawing)
        if s.kind == .roof || s.kind == .skylight {
            let at = p.flatMap { Solids.slope(house, floor: floor, at: $0) }
            let here = s.kind == .roof ? (at?.wall == s.id ? at! : WallFace(s.id, side: 1, slope: s.up)) : WallFace(s.host ?? s.id, side: 1, slope: s.up)
            return look(at: here, selecting: s.kind == .skylight ? [s.id] : [])
        }
        guard let wall = s.kind == .wall ? s : s.host.flatMap({ drawing[$0] }), wall.length > 0 else { return }
        let new = Elevation.face(wall, house, floor: floor, near: p ?? s.center)
        if Elevation(house, main: floors.main, floor: floor, face: new) != nil { return look(at: new, selecting: s.isOpening ? [s.id] : []) }
        // Along an A-frame there is no wall, only the slope.
        if !faceSlope(at: p ?? s.center), !faceSlope(at: wall.center) { NSSound.beep() }
    }

    /// Turns to face the slope over a spot on the plan, if there is one.
    @discardableResult func faceSlope(at p: Point) -> Bool {
        guard setup.hasWalls, let new = Solids.slope(floors.map(\.drawing), floor: floor, at: p) else { return false }
        look(at: new, selecting: [])
        return true
    }

    private func look(at new: WallFace, selecting ids: Set<UUID>) {
        guard Elevation(floors.map(\.drawing), main: floors.main, floor: floor, face: new) != nil else { return NSSound.beep() }
        finishText()
        if facing == nil { planView = (origin, zoom, floor) }
        (facing, tool, typing, selection) = (new, .select, nil, ids)
        zoomToFit()
    }

    /// Goes to the floor a skylight belongs to, without looking away from its slope.
    func reach(for id: UUID) {
        guard facing?.slope != nil, drawing[id] == nil, let i = floors.firstIndex(where: { $0.drawing[id] != nil }) else { return }
        (floor, selection) = (i, [])
    }

    func stopFacing() {
        guard facing != nil else { return }
        (facing, draft, typing, caught, tool) = (nil, nil, nil, [], .select)
        (origin, zoom) = (planView.origin, planView.zoom)
        floor = min(planView.floor, floors.count - 1)
        selection = selection.filter { drawing[$0] != nil }
    }

    /// Whether another wall or side takes the place of this one.
    private func turn(to new: WallFace?) {
        guard let new, facing != nil else { return }
        (facing, selection, typing, polygon, caught) = (new, [], nil, [], [])
        zoomToFit()
    }
    func turn(_ way: Int) {
        guard let facing else { return }
        let all = Elevation.neighbors(floors.map(\.drawing), main: floors.main, floor: floor, of: facing)
        if all.count > 1 { turn(to: all[(way + all.count) % all.count]) }
    }
    func turnAround() { turn(to: facing.map { WallFace($0.wall, side: -$0.side, near: $0.near, slope: $0.slope) }) }

    // MARK: Changes

    private func record(_ before: Snapshot) {
        undoStack.append(before)
        redoStack = []
        changed(.changeDone)
    }

    /// Records the floor as it was `before` for undo, if it really changed.
    func commit(from before: Drawing) {
        guard before != drawing else { return }
        var old = floors
        old[floor].drawing = before
        fitLofts(from: old)
        guard old != floors else { return }
        record(Snapshot(floors: old, floor: floor))
        if facing != nil, elevation == nil { stopFacing() }
    }

    private func fitLofts(from old: [Floor], rescaled: Bool = false) {
        let now = floors.map(\.drawing), was = old.map(\.drawing), new = Solids.fitSkylights(Solids.fitLofts(now, from: was, rescaled: rescaled), from: was, rescaled: rescaled)
        for i in floors.indices where new[i] != now[i] { floors[i].drawing = new[i] }
    }

    /// This floor as it would be with its lofts and skylights fitted, while something is being dragged.
    func fitted(_ d: Drawing, from before: Drawing) -> Drawing {
        var house = floors.map(\.drawing), was = house
        (house[floor], was[floor]) = (d, before)
        return Solids.fitSkylights(Solids.fitLofts(house, from: house), from: was, grid: grid.snap)[floor]
    }

    /// A skylight carried to another spot on the plan, on any slope there.
    func moved(_ s: Shape, by d: Point) -> Shape? { Solids.skylight(floors.map(\.drawing), floor: floor, at: s.center + d, like: s, grid: grid.snap) }

    /// Whether a wall lies along the open edge of a loft, where it would be a railing.
    func isRailing(_ w: Shape) -> Bool {
        guard w.kind == .wall else { return false }
        return drawing.shapes.contains { s in
            s.kind == .loft && zip(s.loftEnds, Solids.openEnds(floors.map(\.drawing), floor: floor, of: s)).contains { end, open in
                open && [w.a, w.b].allSatisfy { p in
                    let d = end.1 - end.0
                    return abs(d.cross(p - end.0)) / d.length < w.thickness / 2 + 3
                }
            }
        }
    }

    func edit(_ change: (inout Drawing) -> Void) {
        let before = drawing
        change(&drawing)
        commit(from: before)
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(Snapshot(floors: floors, floor: floor))
        restore(s)
        changed(.changeUndone)
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(Snapshot(floors: floors, floor: floor))
        restore(s)
        changed(.changeRedone)
    }

    private func restore(_ s: Snapshot) {
        (floors, floor) = (s.floors, s.floor)
        (typing, polygon, tape) = (nil, [], nil)
        selection = selection.filter { drawing[$0] != nil }
        if facing != nil, elevation == nil { stopFacing() }
    }

    // MARK: Floors

    func go(to i: Int) {
        guard floors.indices.contains(i), i != floor else { return }
        finishText()
        stopFacing()
        (floor, selection, typing, polygon, tape) = (i, [], nil, [], nil)
    }

    func addFloor(above: Bool, name given: String? = nil) {
        finishText()
        stopFacing()
        let before = Snapshot(floors: floors, floor: floor), at = above ? floors.count : 0
        let used = Set(floors.map(\.name))
        let name = given ?? (above ? (1...).lazy.map { "Floor \($0)" }.first { !used.contains($0) }!
            : used.contains("Basement") ? "Lower \(floors.count)" : "Basement")
        floors.insert(Floor(name: name, below: !above), at: at)
        // Inside an A-frame there is a floor already, ready to be pulled back into a loft.
        let new = above ? Solids.lofts(floors.map(\.drawing), floor: at) : []
        floors[at].drawing.add(new)
        record(before)
        (floor, selection, typing) = (at, Set(new.map(\.id)), nil)
        if !new.isEmpty { tool = .select }
    }

    func rename(floor i: Int, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != floors[i].name else { return }
        let before = Snapshot(floors: floors, floor: floor)
        floors[i].name = name
        record(before)
    }

    func deleteFloor(_ i: Int) {
        guard floors.count > 1 else { return }
        stopFacing()
        let before = Snapshot(floors: floors, floor: floor), current = floors[floor].id
        floor = 0
        floors.remove(at: i)
        floor = floors.firstIndex { $0.id == current } ?? min(i, floors.count - 1)
        (selection, typing) = ([], nil)
        record(before)
    }

    // MARK: Selection

    func pick(_ id: UUID, extending: Bool) {
        let ids = drawing.withGroups([id])
        if extending {
            selection = selection.isSuperset(of: ids) ? selection.subtracting(ids) : selection.union(ids)
        } else if !selection.contains(id) {
            selection = ids
        }
    }

    func selectAll() {
        tool = .select
        selection = Set(elevation?.openings.map(\.id) ?? drawing.shapes.map(\.id))
    }

    func deleteSelection() {
        guard !movable.isEmpty else { return }
        let ids = movable
        edit { $0.delete(ids) }
        selection = selection.filter { drawing[$0] != nil }
        typing = nil
    }

    func insert(_ shapes: [Shape], offset: Point) {
        var new = Drawing.copies(of: shapes.filter { $0.kind != .loft && $0.kind != .grade })
        guard !new.isEmpty else { return NSSound.beep() }
        for i in new.indices where !new[i].isOpening { new[i].translate(offset) }
        edit { $0.add(new) }
        tool = .select
        selection = Set(new.map(\.id)).filter { drawing[$0] != nil }
    }

    func duplicate() {
        guard !selection.isEmpty else { return }
        if let e = elevation, let s = selected, let b = e.box(of: s) {
            // Beside the first one, on whichever side has room.
            let step = b.width + grid.step
            guard let to = [step, -step, b.width, -b.width].map({ b.moved($0, 0) }).first(where: { e.holds($0, s) }), var new = Drawing.copies(of: [s]).first else { return NSSound.beep() }
            new.host = s.host
            edit { d in d.add([new]); e.put(new.id, at: to, in: &d) }
            selection = [new.id]
            return
        }
        let step = grid.step * 2
        // A copied wall brings its doors and windows.
        insert(drawing.shapes.filter { selection.contains($0.id) || $0.host.map(selection.contains) ?? false }, offset: Point(step, step))
    }

    func group() {
        guard selection.count > 1 else { return }
        let id = UUID()
        edit { $0.update(selection) { $0.group = id } }
    }

    func ungroup() { edit { $0.update(selection) { $0.group = nil } } }

    func toggleLock() {
        let lock = !movable.isEmpty
        edit { $0.update(selection) { $0.locked = lock } }
        typing = nil
    }

    func toggleSettled() {
        let settle = selectedShapes.contains { !$0.settled }
        edit { $0.update(selection) { $0.settled = settle } }
    }

    /// The style shown in the panel: the selection's, if it all has one, or what new lines will get.
    var shownStyle: LineStyle? {
        let styles = Set(selectedShapes.filter(\.hasStyle).map(\.style))
        return selection.isEmpty ? lineStyle : styles.count == 1 ? styles.first : nil
    }

    /// Restyles the selection, or with nothing selected, whatever is drawn next.
    func setStyle(_ style: LineStyle) {
        if selection.isEmpty { lineStyle = style } else { edit { $0.update(Set(selectedShapes.filter(\.hasStyle).map(\.id))) { $0.style = style } } }
    }

    /// Which ends have arrowheads: on the selected lines, or on what will be drawn next.
    var shownHeads: Int {
        let lines = selectedShapes.filter { $0.kind == .line }
        return selection.isEmpty ? lineHeads : lines.reduce(3) { $0 & $1.heads }
    }

    func toggleHead(_ bit: Int) {
        if selection.isEmpty { return lineHeads ^= bit }
        let on = shownHeads & bit == 0
        edit { $0.update(Set(selectedShapes.filter { $0.kind == .line }.map(\.id))) { $0.heads = on ? $0.heads | bit : $0.heads & ~bit } }
    }

    func toggleLabels() {
        let show = selectedShapes.contains { !$0.labeled && $0.kind != .text }
        edit { $0.update(selection) { $0.labeled = show && $0.kind != .text } }
    }

    func togglePeek() {
        finishText()
        stopFacing()
        peek = peek == nil ? Peek(allFloors: floors.count > 1) : nil
        (typing, polygon, tape, aimingSun) = (nil, [], nil, false)
        focusCanvas()
    }

    func rotateSelection(by angle: Double) {
        guard let (lo, hi) = drawing.bounds(of: movable) else { return }
        edit { $0.rotate(movable, by: angle, around: (lo + hi) * 0.5) }
    }

    /// A click with the Roof tool covers the house there. If it has a roof already, that is selected instead.
    func addRoof(at p: Point) {
        if let there = drawing.shapes.last(where: { $0.kind == .roof && $0.contains(p, slop: 0) }) {
            (selection, tool) = ([there.id], .select)
            return
        }
        if let there = Solids.aFrame(floors.map(\.drawing), over: p, floor: floor) {
            go(to: there.floor)
            (selection, tool) = ([there.roof.id], .select)
            return
        }
        let new = drawing.roofs(at: p, under: floors.indices.contains(floor + 1) ? floors[floor + 1].drawing : nil)
        guard !new.isEmpty else { return NSSound.beep() }
        edit { $0.add(new) }
        (selection, tool) = (Set(new.map(\.id)), .select)
    }

    func nudge(_ dx: Double, _ dy: Double) {
        let g = grid.snap
        if let e = elevation {
            return edit { d in
                for o in e.openings where movable.contains(o.id) { e.put(o.id, at: e.fit(o.box.moved(dx * g, d[o.id]?.kind == .door ? 0 : -dy * g), from: o.box, d[o.id]), in: &d) }
            }
        }
        if let s = selected, s.kind == .skylight, !s.locked {
            // Steps along the slope, not along the plan.
            let climb = s.up.out.rotated(by: s.rotation), d = Point(dx, dy) * g
            return edit { $0.update([s.id]) { $0.along += d.dot(Point(-climb.y, climb.x)); $0.lift = max(0, $0.lift + d.dot(climb)) } }
        }
        edit { $0.move(movable, by: Point(dx * g, dy * g)) }
    }

    // MARK: Sizes

    func set(_ dimension: Measure, to value: Double) {
        guard let s = selected else { return }
        if s.kind == .loft { return setLoft(s, long: value) }
        edit { $0.set(dimension, of: s.id, to: value) }
    }

    /// Pulls back the open end of a loft, or the first end if neither is open yet.
    private func setLoft(_ s: Shape, long: Double) {
        let open = Solids.openEnds(floors.map(\.drawing), floor: floor, of: s), moves = open[0] || !open[1] ? 0 : 1
        let ends = s.handles, u = (ends[moves] - ends[1 - moves]) * (1 / s.loftLength)
        edit {
            $0.moveCorner(moves, of: s.id, to: ends[1 - moves] + u * long)
            $0.update([s.id]) { $0.settled = true }
        }
    }

    /// Sets a wall's length by the clear space between the walls at its ends.
    func setInside(to value: Double) {
        guard let s = selected, let inside = drawing.insideLength(of: s) else { return }
        set(.length, to: value + s.length - inside)
    }

    /// The selected line (or box's width) is really `value`: rescale this floor to match,
    /// and the view with it, so the sketch doesn't jump on screen. Other floors rescale too.
    func rescaleDrawing(soSelectedIs value: Double) {
        guard let s = selected else { return }
        let current = s.isLinear ? s.length : s.width
        guard current > 0 else { return }
        let factor = value / current, anchor = toScreen(s.a), before = Snapshot(floors: floors, floor: floor)
        for i in floors.indices { floors[i].drawing.rescale(by: factor, around: s.a) }
        fitLofts(from: before.floors, rescaled: true)
        drawing.update([s.id]) { $0.settled = true }
        record(before)
        zoom = min(1600, max(0.02, zoom / factor))
        origin = Point(s.a.x - anchor.x / zoom, s.a.y - anchor.y / zoom)
    }

    /// Marks the ground at a spot, which changes nothing until its depth is set. There are at most two marks, so a third click moves the nearer one.
    func addGrade(at p: Point) {
        finishText()
        go(to: floors.main)
        if let area = drawing.landscape(at: p) {
            // Inside a dotted shape, it levels just that shape, starting from how high the ground is here.
            tool = .select
            if let there = drawing.pads.first(where: { $0.area.id == area.id }) { selection = [there.mark.id]; return }
            let mark = Shape.grade(at: p, below: Solids.groundBelow(floors.map(\.drawing), main: floor, at: p))
            edit { $0.add([mark]) }
            selection = [mark.id]
            return
        }
        let marks = drawing.grades, near = marks.min { ($0.a - p).length < ($1.a - p).length }
        tool = .select
        if let near, marks.count > 1 || (near.a - p).length < 12 {
            if marks.count > 1 { edit { $0.move([near.id], by: p - near.a) } }
            selection = [near.id]
            return
        }
        let mark = Shape.grade(at: p, below: Solids.groundBelow(floors.map(\.drawing), main: floor, at: p))
        edit { $0.add([mark]) }
        selection = [mark.id]
    }

    /// Typing a size onto the selected shape. Returns true if the key was used.
    func type(_ characters: String) -> Bool {
        guard let s = selected, !s.locked, s.kind != .text, s.kind != .polygon else { return false }
        if typing == nil {
            guard let c = characters.first, c.isASCII, c.isNumber || c == "." || (c == "-" && s.kind == .grade) else { return false }
            typing = Typing(dimension: s.kind == .grade ? .drop : s.isLinear ? .length : s.kind == .loft && !s.ridgeIsLevel ? .depth : .width, text: "")
        }
        typing!.text += characters
        return true
    }

    func finishTyping(moveToNext: Bool = false) {
        guard let t = typing else { return }
        guard let value = t.dimension == .drop ? units.parseSigned(t.text) : units.parse(t.text) else {
            if t.text.isEmpty { typing = nil } else { NSSound.beep() }
            return
        }
        set(t.dimension, to: value)
        if facing != nil {
            typing = !moveToNext ? nil : t.dimension == .width ? Typing(dimension: .height, text: "") : t.dimension == .height && selected?.kind != .door ? Typing(dimension: .sill, text: "") : nil
            return
        }
        typing = moveToNext && t.dimension == .width && selected?.isBox == true && selected?.kind != .loft ? Typing(dimension: selected?.kind == .skylight ? .height : .depth, text: "") : nil
    }

    // MARK: Polygons and text

    /// Glass up to the roof, or over the whole wall, from the selected window.
    func fill(wide: Bool) {
        guard let e = elevation, let s = selected, !s.locked, let p = e.fill(s, wide: wide) else { return NSSound.beep() }
        typing = nil
        edit { e.reshape(s.id, to: p, in: &$0) }
    }

    func finishPolygon() {
        if let e = elevation {
            // A shape that can't be glass stays, to take back a corner with Delete.
            guard var s = e.window(polygon.map { Point($0.x, -$0.y) }, settled: e.isSettled) else { return NSSound.beep() }
            s.id = UUID()
            edit { $0.add([s]) }
            tool = .select
            selection = [s.id]
            return
        }
        var s = Shape(polygon: polygon)
        s.style = lineStyle
        polygon = []
        guard s.isDrawable else { return }
        edit { $0.add([s]) }
        tool = .select
        selection = [s.id]
    }

    /// The handwriting for everything written on the drawing.
    nonisolated static func font(_ size: Double) -> NSFont {
        hand.map { CTFontCreateWithFontDescriptor($0, size, nil) as NSFont } ?? .systemFont(ofSize: size)
    }

    nonisolated private static let hand: CTFontDescriptor? = {
        var file = Bundle.main.url(forResource: "ArchitectsDaughter-Regular", withExtension: "ttf")
        #if DEBUG
        // Tests run outside the app, so they take it from the project.
        file = file ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../fonts/ArchitectsDaughter-Regular.ttf").standardizedFileURL
        #endif
        return file.flatMap { (CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor])?.first }
    }()

    nonisolated static func measure(_ words: String, textSize: Double) -> Point {
        let m = NSAttributedString(string: words, attributes: [.font: font(100)]).size()
        return Point(m.width * textSize / 100, m.height * textSize / 100)
    }

    /// Adds words at `p`, or changes the words of `existing`. Empty words delete it.
    func setText(_ words: String, at p: Point, textSize: Double, existing: UUID?) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let size = Self.measure(words, textSize: textSize)
        if let id = existing {
            if words.isEmpty { return edit { $0.delete([id]) } }
            edit {
                $0.update([id]) {
                    var new = Shape(text: words, at: $0.a, textSize: textSize, size: size)
                    let fixed = $0.corners[0]
                    new.rotation = $0.rotation
                    new.translate(fixed - new.corners[0])
                    ($0.a, $0.b, $0.text) = (new.a, new.b, words)
                }
            }
        } else if !words.isEmpty {
            let s = Shape(text: words, at: p, textSize: textSize, size: size)
            edit { $0.add([s]) }
            selection = [s.id]
        }
        tool = .select
    }
}

private extension Snapper {
    func catching(_ more: (corners: [Point], edges: [(Point, Point)])) -> Snapper {
        var s = self
        s.guides += more.corners
        s.edges += more.edges
        return s
    }
}
