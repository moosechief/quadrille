import AppKit
import SwiftUI
import Testing
@testable import SketchCore
@testable import SketchUI

/// Drives the real window contents with mouse and key events.
@MainActor @Suite(.serialized)
final class EditorTests {
    private var editor: Editor!
    private var window: NSWindow!
    private var canvas: CanvasView!

    init() throws {
        _ = NSApplication.shared
        editor = Editor(showsStart: false)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(editor: editor))
        settle()
        canvas = try #require(find(in: window.contentView!))
        editor.start(Setup(.house))
    }

    private func settle() {
        window.contentView!.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    private func find(in v: NSView) -> CanvasView? {
        (v as? CanvasView) ?? v.subviews.lazy.compactMap { self.find(in: $0) }.first
    }

    private func drag(_ from: Point, _ to: Point, _ flags: NSEvent.ModifierFlags = []) {
        func event(_ t: NSEvent.EventType, _ p: Point) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: canvas.convert(editor.toScreen(p), to: nil), modifierFlags: flags, timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        canvas.mouseDown(with: event(.leftMouseDown, from))
        canvas.mouseDragged(with: event(.leftMouseDragged, to))
        canvas.mouseUp(with: event(.leftMouseUp, to))
    }

    private func press(_ keys: String, code: UInt16 = 0) {
        for c in code == 0 ? keys.map(String.init) : [keys] {
            canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                  context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
        }
    }

    private func snapshot(_ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        settle()
        let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    /// The wobble follows a shape's identity, so a shape must keep one from the first move to the drop.
    @Test func linesHoldStillWhileDrawn() throws {
        func mouse(_ t: NSEvent.EventType, _ p: Point) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: canvas.convert(editor.toScreen(p), to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        var seen: Set<UUID> = []
        for (i, key) in ["w", "l", "r", "o", "d", "n"].enumerated() {
            press(key)
            // Doors and windows go along the first wall; everything else gets its own space.
            let y = i > 3 ? 0.0 : Double(i) * 30, x = key == "n" ? 90.0 : 0
            canvas.mouseDown(with: mouse(.leftMouseDown, Point(x + 24, y)))
            var ids: Set<UUID> = []
            for step in 1...6 {
                canvas.mouseDragged(with: mouse(.leftMouseDragged, Point(x + 24 + Double(step) * (i > 3 ? 3 : 20), i > 3 ? 0 : y + (i > 1 ? 18 : 0))))
                ids.insert(try #require(editor.draft).id)
            }
            canvas.mouseUp(with: mouse(.leftMouseUp, Point(x + 42, y)))
            #expect(ids.count == 1, "\(key) changed while being drawn")
            #expect(editor.drawing.shapes.last?.id == ids.first)
            #expect(seen.isDisjoint(with: ids))   // and each new shape still gets its own
            seen.formUnion(ids)
        }
    }

    /// Stretching a pencil line a little may only move it a little, or it would wiggle while being drawn.
    @Test func pencilLinesHoldTheirShapeAsTheyGrow() {
        func line(_ length: Double) -> [CGPoint] {
            var r = Rough(UUID(uuidString: "6BA7B810-9DAD-11D1-80B4-00C04FD430C8")!, pass: 10)
            let path = r.pencil(from: .zero, to: CGPoint(x: length, y: 0), loose: 1.5)
            return (0..<path.elementCount).flatMap { i -> [CGPoint] in
                var p = [CGPoint](repeating: .zero, count: 3)
                return path.element(at: i, associatedPoints: &p) == .cubicCurveTo ? p : [p[0]]
            }
        }
        for length in stride(from: 20.0, to: 1500, by: 5) {
            let before = line(length), after = line(length + 5)
            #expect(before.count == 8)
            for (a, b) in zip(before, after) { #expect(abs(a.y - b.y) < 0.3 && abs(a.x - b.x) < 5.5) }
        }
    }

    /// A round shape stays near its true edge, and hardly changes when it grows a little.
    @Test func pencilCirclesHoldTheirShapeAsTheyGrow() {
        func circle(_ radius: Double) -> [CGPoint] {
            var r = Rough(UUID(uuidString: "6BA7B810-9DAD-11D1-80B4-00C04FD430C8")!)
            let path = r.round(.zero, radius, radius, loose: 1.5)
            return (0..<path.elementCount).map { var p = [CGPoint](repeating: .zero, count: 3); _ = path.element(at: $0, associatedPoints: &p); return p[0] }
        }
        for radius in stride(from: 10.0, to: 800, by: 5) {
            let before = circle(radius), after = circle(radius + 5)
            #expect(before.allSatisfy { abs(hypot($0.x, $0.y) - radius) < 5 })
            #expect(zip(before, after).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 6 })
        }
    }

    /// Zoomed far into a big rough shape, only the shading in view may be drawn.
    @Test func shadingStaysQuickWhenZoomedIn() throws {
        press("r"); drag(Point(0, 0), Point(300, 200))
        press("w"); drag(Point(0, 230), Point(300, 230))
        editor.edit { $0.shapes[0].b = Point(6000, 6000) }
        editor.zoom(by: 60, at: CGPoint(x: 550, y: 360))
        settle()
        // Only the paper: capturing the whole window takes over a second by itself.
        let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
        #expect(ContinuousClock().measure { canvas.cacheDisplay(in: canvas.bounds, to: rep) } < .milliseconds(300))
    }

    /// Corners, a T, a slanted wall and a free end, to look at.
    @Test func roughWallsJoin() throws {
        editor.selection = []
        press("w")
        drag(Point(0, 0), Point(180, 0)); drag(Point(180, 0), Point(180, 96)); drag(Point(180, 96), Point(96, 96))
        drag(Point(96, 96), Point(0, 0)); drag(Point(120, 0), Point(120, 60)); drag(Point(-60, 0), Point(-60, 96))
        press("v")
        editor.selection = []
        #expect(editor.drawing.shapes.count == 6)
        #expect(editor.drawing.shapes.allSatisfy { !$0.settled })
        editor.zoomToFit()
        try snapshot("16-joins")
    }

    @Test func sketchARoomThenFixItsSizes() throws {
        try snapshot("1-blank")
        drag(Point(0, 0), Point(119, 1))   // sloppy on purpose; the paper straightens it
        drag(Point(120, 0), Point(121, 95))
        drag(Point(120, 96), Point(1, 97))
        drag(Point(0, 96), Point(0, 1))
        #expect(editor.drawing.shapes.map(\.length) == [120, 96, 120, 96])

        press("v")
        drag(Point(60, 0), Point(60, 0))
        press("12' 6")
        try snapshot("2-typing")
        press("\r", code: 36)
        #expect(editor.drawing.shapes.map(\.length) == [150, 96, 150, 96])

        press("r")
        drag(Point(24, 24), Point(60, 60))
        press("40"); press("\t", code: 48); press("20"); press("\r", code: 36)
        let table = try #require(editor.selected)
        #expect([table.width, table.depth] == [40, 20])
        try snapshot("3-room")

        let before = editor.drawing
        editor.rescaleDrawing(soSelectedIs: 80)
        #expect(abs(editor.drawing.shapes[0].length - 300) < 1e-6)
        editor.undo()
        #expect(editor.drawing == before)

        editor.setup.paper = .dot
        editor.setup.units = .metric
        editor.selection = []
        try snapshot("4-dots-metric")
    }

    @Test func lettersPickToolsUnlessASizeIsBeingTyped() {
        drag(Point(0, 0), Point(120, 0))
        press("300 mm"); press("\r", code: 36)
        #expect(abs(editor.drawing.shapes[0].length - 300 / 25.4) < 1e-9)
        press("h")
        #expect(editor.tool == .hand)
        press("\u{7f}", code: 51)
        #expect(editor.drawing.shapes.isEmpty)
    }

    @Test func startScreenAppliesABundle() throws {
        editor.choosing = Setup(.house)
        try snapshot("5-start")
        press("w1")                       // ignored while the start screen is up
        #expect(editor.drawing.shapes.isEmpty)
        press("\r", code: 36)             // Return alone gets you to the paper
        #expect(editor.choosing == nil && editor.setup == Setup(.house) && editor.tool == .wall && editor.grid.step == 6)
        editor.choosing = Setup(.house)
        press("\u{1b}", code: 53)
        #expect(editor.setup == Setup(.blank))
    }

    @Test func circuitLinesStayJoined() throws {
        editor.start(Setup(.circuit))
        #expect(editor.tool == .line && editor.grid.step == 0.1)
        press("v"); press("w")
        #expect(editor.tool == .line)     // W is for wire: no walls in a circuit
        drag(Point(0, 0), Point(1.01, 0.01))
        drag(Point(1, 0), Point(1, 0.5))
        press("0.35"); press("\r", code: 36)
        #expect(abs(editor.drawing.shapes[0].length - 1) < 1e-9)
        #expect(abs(editor.drawing.shapes[1].length - 0.35) < 1e-9)
        editor.start(Setup(.parts))
        #expect(editor.grid.step == 0.25)
    }

    private func click(_ p: Point) { drag(p, p) }

    @Test func eachKindOfDrawingHasItsOwnTools() throws {
        for project in Setup.Project.allCases {
            editor.start(Setup(project))
            let keys = editor.tools.map { $0.key(in: project) }
            #expect(Set(keys).count == keys.count && Set(keys).isDisjoint(with: ["S", "I"]))
            #expect(editor.tools.contains(editor.tool))
            #expect(editor.tools.contains(.wall) == (project == .house))
            #expect(editor.tools.contains(.resistor) == (project == .circuit))
            for t in editor.tools {
                press(t.key(in: project))
                #expect(editor.tool == t)
            }
        }
    }

    @Test func circuitParts() throws {
        editor.start(Setup(.circuit))
        try snapshot("17-circuit-tools")
        press("r"); click(Point(0.5, 0))
        #expect(editor.tool == .select && editor.selection.count == 9 && Set(editor.selectedShapes.map(\.group)).count == 1)
        press("w"); drag(Point(0, 0), Point(0.5, 0)); drag(Point(0.9, 0), Point(1.4, 0))
        press("c"); drag(Point(1.4, 0), Point(1.4, 0.3))      // pointing down
        press("w"); drag(Point(1.4, 0.4), Point(1.4, 0.7)); drag(Point(1.4, 0.7), Point(0, 0.7))
        press("e"); drag(Point(0, 0.5), Point(0, 0.2))        // pointing up
        press("w"); drag(Point(0, 0.5), Point(0, 0.7)); drag(Point(0, 0.1), Point(0, 0))
        press("g"); click(Point(0.7, 0.7))
        press("d"); click(Point(0.3, 1.2)); press("k"); click(Point(0.9, 1.2))
        press("b"); drag(Point(1.8, 0.1), Point(2.3, 0.6))
        editor.selection = []
        try snapshot("18-circuit")

        // Moving a part brings the wires on its pins along; stretching a wire never bends a part.
        let wire = editor.drawing.shapes[9], lead = editor.drawing.shapes[0]
        #expect(wire.b.isNear(lead.a))
        press("v"); drag(Point(0.6, 0), Point(0.6, -0.2))
        #expect(editor.drawing[wire.id]!.b.isNear(Point(0.5, -0.2)) && editor.drawing[wire.id]!.a.isNear(Point(0, 0)))
        let part = editor.drawing.shapes[0..<9]
        editor.edit { $0.moveCorner(1, of: wire.id, to: Point(0.3, 0.3)); $0.set(.length, of: wire.id, to: 1) }
        #expect(editor.drawing.shapes[0..<9] == part)
        let all = editor.drawing.shapes.count
        press("r"); click(Point(2, 2)); editor.undo()         // one step takes the whole part away
        #expect(editor.drawing.shapes.count == all)
    }

    /// Both pins of every part land on the grid, whichever way it points.
    @Test func partPinsMeetTheGrid() {
        for part in Part.allCases {
            for turn in 0..<4 {
                let s = part.shapes(at: Point(3, 2), angle: Double(turn) * .pi / 2, square: 0.1)
                #expect(s[0].a.isNear(Point(3, 2)) && s.allSatisfy(\.isDrawable))
                let far = part == .ground ? s[0].b : s.last!.b, d = far - Point(3, 2)
                #expect(abs(d.length - (part == .ground ? 0.1 : 0.4)) < 1e-9 && min(abs(d.x), abs(d.y)) < 1e-9)
            }
        }
    }

    private func drawRoom() {
        let p = [Point(0, 0), Point(240, 0), Point(240, 144), Point(0, 144)]
        editor.tool = .wall
        for i in 0..<4 { drag(p[i], p[(i + 1) % 4]) }
    }

    @Test func houseWithTwoFloors() throws {
        drawRoom()
        press("d"); click(Point(60, 144))
        #expect(editor.selected?.kind == .door)
        press("30"); press("\r", code: 36)
        #expect(editor.selected?.span == 30)
        press("n"); click(Point(120, 0))
        press("o"); drag(Point(150, 48), Point(198, 96))
        press("p"); for c in [Point(30, 30), Point(78, 30), Point(78, 54), Point(54, 54), Point(54, 78), Point(30, 78), Point(30, 30)] { click(c) }
        #expect(editor.selected?.points.count == 6)
        press("t"); click(Point(96, 60))
        let field = try #require(canvas.textField)
        field.stringValue = "Kitchen"
        canvas.endText(keep: true)
        #expect(editor.selected?.text == "Kitchen")
        press("r"); drag(Point(96, 96), Point(132, 120))
        let h = try #require(canvas.rotateHandle())
        let c = editor.toScreen(h.center)
        drag(editor.toPaper(h.at), editor.toPaper(CGPoint(x: c.x + 60, y: c.y - 60)))
        #expect(abs(editor.selected!.rotation - .pi / 4) < 0.01)
        try snapshot("6-house-rough")

        editor.selectAll()
        #expect(editor.selection.count == 10)
        press("s")
        editor.selection = []
        try snapshot("7-house-settled")

        editor.selection = Set(editor.drawing.shapes.filter { $0.kind == .wall }.map(\.id))
        canvas.copy(nil)
        editor.addFloor(above: true)
        canvas.paste(nil)
        #expect(editor.drawing.shapes.count == 6)   // the walls bring the door and window
        #expect(editor.drawing.shapes[0].a == editor.floors[0].drawing.shapes[0].a)
        editor.undo()
        try snapshot("8-upstairs")
        editor.undo()
        #expect(editor.floors.count == 1 && editor.drawing.shapes.count == 10)
        editor.redo()
        #expect(editor.floors.count == 2)
    }

    @Test func marqueeGroupLockDuplicate() {
        press("r"); drag(Point(0, 0), Point(24, 24))
        press("r"); drag(Point(48, 0), Point(72, 24))
        drag(Point(-20, -20), Point(90, 40))
        #expect(editor.selection.count == 2)
        editor.group()
        editor.selection = []
        click(Point(12, 12))
        #expect(editor.selection.count == 2)
        editor.duplicate()
        #expect(editor.drawing.shapes.count == 4 && editor.selection.count == 2)
        #expect(editor.selectedShapes[0].group != editor.drawing.shapes[0].group)
        editor.toggleLock()
        press("\u{7f}", code: 51)
        press("", code: 124)
        #expect(editor.drawing.shapes.count == 4)
        editor.toggleLock()
        let x = editor.selectedShapes[0].a.x
        press("", code: 124)
        #expect(editor.selectedShapes[0].a.x == x + 6)
    }

    @Test func isometricBoxes() throws {
        editor.start(Setup(.parts))
        editor.setup.paper = .isometric
        press("r"); drag(Point(0, 0), Point(2.6, 0))
        #expect(editor.selected?.kind == .polygon)
        for (p, q) in editor.selected!.edges { #expect(abs((q - p).length - 1.5) < 1e-6) }
        press("r"); drag(Point(0, 0), Point(1.3, 2.25))
        press("l"); drag(Point(2.6, 0), Point(2.6, 1.5))
        try snapshot("9-isometric")
    }

    @Test func documentsSaveAndReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).quadrille")
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = SketchDocument()
        doc.editor.start(Setup(.house))
        #expect(!doc.isDocumentEdited)
        doc.editor.edit { $0.add([Shape(.wall, Point(0, 0), Point(150, 0))]) }
        doc.editor.addFloor(above: true)
        #expect(doc.isDocumentEdited)
        try doc.write(to: url, ofType: SketchDocument.fileType)

        let again = SketchDocument()
        try again.read(from: url, ofType: SketchDocument.fileType)
        // Files from when the app was called Scale Sketch open too, and keep their name when saved.
        let old = SketchDocument()
        try old.read(from: url, ofType: SketchDocument.oldFileType)
        old.fileType = SketchDocument.oldFileType
        #expect(old.editor.floors == again.editor.floors)
        #expect(old.writableTypes(for: .saveOperation) == [SketchDocument.oldFileType])
        #expect(old.writableTypes(for: .saveAsOperation) == [SketchDocument.fileType])
        #expect(again.editor.file == doc.editor.file)
        #expect(again.editor.choosing == nil && !again.isDocumentEdited)
        #expect(again.editor.drawing.shapes[0].length == 150)
        again.editor.undo()
        #expect(again.editor.drawing.shapes.count == 1)
    }

    @Test func tapeCatchesWallFaces() throws {
        drawRoom()
        press("m"); drag(Point(3, 60), Point(236, 60.5))
        let t = try #require(editor.tape)
        #expect(abs((t.to - t.from).length - 235.5) < 1e-6)   // 240 less one wall thickness
        try snapshot("10-tape")
        #expect(editor.drawing.shapes.count == 4)
        press("v")
        #expect(editor.tape == nil)
    }

    private func furnish() {
        drawRoom()
        press("d"); click(Point(60, 144))
        press("n"); click(Point(120, 0))
        press("w"); drag(Point(150, 0), Point(150, 144))
        press("r"); drag(Point(30, 30), Point(90, 66))
        editor.edit { $0.update([$0.shapes.last!.id]) { $0.height = 30 } }
        editor.setup.look = .clean
    }

    @Test func sizesStayOnShow() throws {
        furnish()
        editor.selection = [editor.drawing.shapes[0].id]
        press("i")
        #expect(editor.drawing.shapes[0].labeled)
        editor.selection = []
        editor.setup.showSizes = true
        try snapshot("11-all-sizes")
    }

    @Test func threeQuarterView() throws {
        furnish()
        editor.selection = [editor.drawing.shapes[0].id]
        canvas.copy(nil)
        editor.addFloor(above: true)
        canvas.paste(nil)
        editor.go(to: 0)
        editor.togglePeek()
        #expect(editor.peek?.allFloors == true)
        editor.peek?.allFloors = false
        try snapshot("12-three-quarter")
        press("", code: 124)
        #expect(editor.peek?.corner == 1)
        press("w")
        #expect(editor.tool != .wall)
        editor.peek = .init(corner: 2, allFloors: true)
        try snapshot("13-three-quarter-stacked")
        #expect(Export.picture(of: editor, paper: false) != nil)
        press("\u{1b}", code: 53)
        #expect(editor.peek == nil)
    }

    /// Width and height in points of the dark marks in part of a PDF page.
    private func ink(_ data: Data, page: Int = 1, in area: CGRect) throws -> CGSize {
        let pdf = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: page)), k = 8.0
        let w = Int(area.width * k), h = Int(area.height * k)
        var px = [UInt8](repeating: 255, count: w * h)
        let g = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        g.scaleBy(x: k, y: k)
        g.translateBy(x: -area.minX, y: -area.minY)
        g.drawPDFPage(pdf)
        var (x0, x1, y0, y1) = (w, 0, h, 0)
        for y in 0..<h { for x in 0..<w where px[y * w + x] < 128 { (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y)) } }
        return CGSize(width: Double(x1 - x0 + 1) / k, height: Double(y1 - y0 + 1) / k)
    }

    @Test func pdfLinesMeasureTrue() throws {
        editor.start(Setup(.house))
        editor.setup.look = .clean
        editor.edit { $0.add([Shape(.line, Point(0, 0), Point(120, 0)), Shape(.line, Point(0, 0), Point(0, 60))]) }
        // 10' at 1/4" = 1' is 2 1/2" of paper: 180 points. Round line ends add the 2-point line width.
        let options = Export.PDFOptions(scale: 1.0 / 48, page: CGSize(width: 612, height: 792), paper: false)
        let data = Export.pdf(floors: editor.floors, setup: editor.setup, name: "Test", options)
        let size = try ink(data, in: CGRect(x: 40, y: 80, width: 530, height: 670))
        #expect(abs(size.width - 182) < 0.4 && abs(size.height - 92) < 0.4, "\(size)")
    }

    @Test func bigHousesSpreadOverSheets() throws {
        furnish()
        editor.addFloor(above: true)
        editor.edit { $0.add([Shape(.wall, Point(0, 0), Point(960, 0))]) }
        let o = Export.PDFOptions(scale: 1.0 / 48, page: CGSize(width: 612, height: 792), paper: true)
        let data = Export.pdf(floors: editor.floors, setup: editor.setup, name: "House", o)
        let n = CGPDFDocument(CGDataProvider(data: data as CFData)!)!.numberOfPages
        // Floor 1 fits one sheet; an 80' wall is 20" long and needs three 10" wide ones.
        #expect(n == Export.sheets(floors: editor.floors, setup: editor.setup, o).count && n == 4)
        if let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("14-house.pdf"))
            try #require(Export.picture(of: editor, paper: true)).write(to: URL(fileURLWithPath: dir).appendingPathComponent("15-picture.png"))
        }
    }

    @Test func insideSizeCanBeTyped() {
        drawRoom()
        editor.selection = [editor.drawing.shapes[0].id]
        editor.setInside(to: 200)
        #expect(editor.drawing.insideLength(of: editor.selected!) == 200)
        #expect(editor.drawing.shapes[2].length == 204.5)   // the room stays square
    }

    @Test func everyMenuCommandIsWiredUp() {
        let menu = AppDelegate().makeMenu(), doc = SketchDocument()
        let targets: [AnyObject] = [doc, canvas, NSApp, window, NSDocumentController.shared]
        for item in menu.items.flatMap({ $0.submenu?.items ?? [] }) {
            guard let action = item.action, item.submenu == nil else { continue }
            #expect(targets.contains { $0.responds(to: action) }, "\(item.title)")
        }
    }

    @Test func chosenWallThicknessIsUsed() {
        var s = Setup(.house)
        s.wallThickness = 6.5
        editor.start(s)
        drag(Point(0, 0), Point(120, 0))
        #expect(editor.drawing.shapes[0].thickness == 6.5)
    }

    @Test func zoomKeepsThePointUnderTheCursor() {
        let p = CGPoint(x: 300, y: 200), before = editor.toPaper(p)
        editor.zoom(by: 3, at: p)
        #expect(editor.toPaper(p).isNear(before))
    }

    @Test func linesCanBeDashedOrDotted() throws {
        editor.start(Setup(.blank))
        editor.setStyle(.dashed)
        drag(Point(0, 0), Point(72, 0))
        let id = try #require(editor.drawing.shapes.first).id
        #expect(editor.drawing[id]?.style == .dashed && editor.selection == [id] && editor.shownStyle == .dashed)
        editor.setStyle(.dotted)  // changes the line, not what comes next
        #expect(editor.drawing[id]?.style == .dotted && editor.lineStyle == .dashed)
        editor.undo()
        #expect(editor.drawing[id]?.style == .dashed)
        #expect(try SketchFile(data: editor.file.data()).floors[0].drawing.shapes[0].style == .dashed)

        // Both looks really have gaps, and a solid line doesn't.
        var ink: [LineStyle: [Int]] = [:]
        for style in LineStyle.allCases {
            for settled in [false, true] {
                var s = Shape(.line, Point(0, 0), Point(72, 0)), d = Drawing()
                (s.style, s.settled) = (style, settled)
                d.add([s])
                let png = try #require(Export.plan(d, setup: editor.setup, paper: false, sharpness: 1)), rep = try #require(NSBitmapImageRep(data: png))
                ink[style, default: []].append((100..<1100).filter { x in (0..<rep.pixelsHigh).contains { (rep.colorAt(x: x, y: $0)?.brightnessComponent ?? 1) < 0.6 } }.count)
            }
        }
        #expect(ink[.solid]!.allSatisfy { $0 > 990 })
        #expect(ink[.dashed]!.allSatisfy { $0 > 400 && $0 < 800 })
        #expect(ink[.dotted]!.allSatisfy { $0 > 150 && $0 < 700 })

        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            for (i, style) in LineStyle.allCases.enumerated() {
                for (j, settled) in [false, true].enumerated() {
                    let x = Double(i) * 84, y = 24 + Double(j) * 60
                    var new = [Shape(.line, Point(x, y), Point(x + 72, y)), Shape(.rectangle, Point(x, y + 8), Point(x + 30, y + 32)), Shape(.ellipse, Point(x + 40, y + 8), Point(x + 72, y + 32))]
                    for k in new.indices { (new[k].style, new[k].settled) = (style, settled) }
                    editor.edit { $0.add(new) }
                }
            }
            editor.zoomToFit()
            settle()
            let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("styles.png"))
        }
    }

    @Test func linesCanHaveArrowheads() throws {
        editor.start(Setup(.blank))
        editor.toggleHead(1)
        drag(Point(0, 0), Point(72, 0))
        #expect(editor.selected?.heads == 1)
        editor.toggleHead(2)
        #expect(editor.selected?.heads == 3 && editor.lineHeads == 1)
        editor.toggleHead(1)
        #expect(editor.selected?.heads == 2)
        #expect(try SketchFile(data: editor.file.data()).floors[0].drawing.shapes[0].heads == 2)
    }

    @Test func stairsAreDrawnByDraggingOrClicking() throws {
        editor.tool = .stairs
        drag(Point(0, 120), Point(36, 0))
        var s = try #require(editor.selected)
        #expect(s.kind == .stairs && s.up == .north && s.risers == 14 && s.path(1).y == 0)
        editor.edit { $0.update([s.id]) { $0.swing ^= 2 } }
        #expect(editor.selected?.up == .south)
        editor.selection = []
        editor.tool = .stairs
        drag(Point(60, 0), Point(60, 0))
        s = try #require(editor.selected)
        #expect(s.width == 36 && s.depth == 130 && s.tread == 10 && editor.tool == .select)
        // Only a drawing with stairs needs a newer copy of the app.
        #expect(editor.file.version == 2)
        editor.selectAll()
        editor.deleteSelection()
        #expect(editor.file.version == 1)

        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            func shot(_ name: String) throws {
                settle()
                let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            }
            var new: [SketchCore.Shape] = []
            for (i, up) in Side.allCases.enumerated() {
                var a = Shape.stairs(at: Point(Double(i % 2) * 170, Double(i / 2) * 170), up: up)
                a.settled = i % 2 == 1
                new.append(a)
            }
            for i in 0..<4 {
                var l = Shape(.line, Point(330, Double(i) * 50 + 20), Point(430, Double(i) * 50))
                (l.heads, l.settled, l.style) = (i % 3 + 1, i > 1, i == 3 ? .dashed : .solid)
                new.append(l)
            }
            editor.edit { $0.add(new) }
            editor.zoomToFit()
            editor.selection = [new[0].id]
            try shot("stairs.png")
            var house = Drawing()
            try house.addRoom(at: Point(0, 0), width: 144, depth: 204, thickness: 4.5)
            house.add([.stairs(at: Point(12, 36), up: .north), .stairs(at: Point(100, 20), up: .south)])
            editor.edit { $0 = house }
            editor.togglePeek()
            try shot("stairs34.png")
            editor.peek = Editor.Peek(corner: 2)
            try shot("stairs34b.png")
        }
    }

    @Test func wordsAreHandwrittenAndOldOnesStillFit() throws {
        #expect(Editor.font(12).familyName == "Architects Daughter")
        // A file whose words were measured in another font.
        var old = Floor(name: "Floor 1")
        old.drawing.add([Shape(text: "Kitchen", at: Point(10, 10), textSize: 10, size: Point(90, 4))])
        let middle = old.drawing.shapes[0].center
        editor.load(SketchFile(setup: Setup(.house), floors: [old]))
        let s = editor.drawing.shapes[0], size = Editor.measure("Kitchen", textSize: 10)
        #expect(s.center.isNear(middle) && abs(s.width - size.x) < 0.001 && abs(s.depth - size.y) < 0.001)
    }

    /// This once called itself forever, and crashed when a drawing with no type yet was autosaved.
    @Test func aDrawingWithNoTypeYetCanBeSaved() {
        let d = SketchDocument()
        #expect(d.fileType == SketchDocument.fileType)
        #expect(d.writableTypes(for: .autosaveElsewhereOperation) == [SketchDocument.fileType])
        d.fileType = SketchDocument.oldFileType
        #expect(d.writableTypes(for: .saveOperation) == [SketchDocument.oldFileType])
        #expect(d.writableTypes(for: .saveAsOperation) == [SketchDocument.fileType])
    }

    @Test func theStandingHouseIsShadedAndQuick() throws {
        let editor = Editor(showsStart: false)
        editor.canvasSize = CGSize(width: 1100, height: 720)
        editor.start(Setup(.house))
        func run(_ tool: String, _ a: [String: Any]) throws { _ = try ClaudeTools.run(tool, a, on: editor, called: "Test") }
        func room(_ n: String, _ w: String, _ d: String, _ by: String? = nil, _ side: String = "east") -> [String: Any] {
            ["name": n, "width": w, "depth": d].merging(by.map { ["next_to": $0, "side": side] } ?? [:]) { a, _ in a }
        }
        func hole(_ t: String, _ r: String, _ s: String, _ w: String) -> [String: Any] { ["type": t, "room": r, "side": s, "width": w] }
        try run("add_rooms", ["rooms": [room("Living", "16 ft", "17 ft"), room("Stairs", "3 ft 6 in", "17 ft", "Living"), room("Kitchen", "12 ft", "17 ft", "Stairs")]])
        try run("add_stairs", ["room": "Stairs", "up": "north"])
        try run("add_openings", ["openings": [hole("door", "Living", "south", "3 ft"), hole("window", "Living", "west", "6 ft"), hole("window", "Kitchen", "south", "4 ft"),
                                              hole("window", "Kitchen", "east", "5 ft"), ["type": "door", "room": "Stairs", "side": "west", "from_corner": "14 ft"], ["type": "door", "room": "Stairs", "side": "east", "from_corner": "14 ft"]]])
        try run("add_floor", ["name": "Upstairs"])
        try run("add_rooms", ["rooms": [room("Bedroom", "16 ft", "17 ft"), room("Stairs", "3 ft 6 in", "17 ft", "Bedroom"), room("Bath", "12 ft", "8 ft", "Stairs")]])
        try run("add_openings", ["openings": [hole("window", "Bedroom", "south", "5 ft"), hole("window", "Bedroom", "west", "5 ft"), hole("window", "Bath", "south", "2 ft"), ["type": "door", "room": "Stairs", "side": "west", "from_corner": "1 ft"]]])
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            let small = Editor(showsStart: false)
            small.start(Setup(.blank))
            var (box, disc) = (Shape(.rectangle, Point(0, 0), Point(6, 4)), Shape(.ellipse, Point(1, 5), Point(4, 8)))
            (box.height, disc.height) = (3, 2)
            small.edit { $0.add([box, disc]) }
            small.togglePeek()
            try Export.picture(of: small, paper: false)?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("stand-small.png"))
            editor.go(to: 0)
            editor.peek = Editor.Peek(corner: 0)
            for (name, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let host = NSHostingView(rootView: ThreeQuarterView(editor: editor))
                (host.appearance, host.frame) = (NSAppearance(named: look), CGRect(x: 0, y: 0, width: 1100, height: 720))
                window.contentView = host
                settle()
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("stand-\(name).png"))
            }
        }
        let plain = editor.peekFaces.map(\.sunlight)
        editor.peek = editor.peek ?? .init()
        for (n, (time, season, corner)) in [(Daylight.Time.morning, Daylight.Season.winter, 0), (.midday, .winter, 0), (.midday, .summer, 0), (.afternoon, .between, 0), (.afternoon, .between, 2)].enumerated() {
            (editor.sunTime, editor.sunSeason, editor.peek) = (time, season, .init(corner: corner))
            editor.go(to: 0)
            #expect(editor.peekFaces.contains { $0.isDaylit } && editor.peekFaces.map(\.sunlight) != plain)
            var png: Data?
            let took = ContinuousClock().measure { png = Export.picture(of: editor, paper: false) }
            #expect(took < .milliseconds(1500), "\(took)")
            guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { continue }
            try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("sun-\(n).png"))
            func shoot(_ v: some View, _ w: Double, _ h: Double, _ name: String, _ look: NSAppearance.Name) throws {
                let host = NSHostingView(rootView: v)
                (host.appearance, host.frame) = (NSAppearance(named: look), CGRect(x: 0, y: 0, width: w, height: h))
                window.contentView = host
                settle()
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            }
            if n == 1 { try shoot(ThreeQuarterView(editor: editor), 1100, 720, "sun-window.png", .darkAqua) }
            if n == 2 {
                editor.setup.north = 30
                try shoot(NorthPanel(editor: editor).background(Color(nsColor: .windowBackgroundColor)), 320, 250, "sun-north.png", .aqua)
                editor.setup.north = 0
            }
        }
        editor.sunTime = nil
        for (all, floor) in [(true, 1), (false, 0), (false, 1)] {
            editor.peek = nil
            editor.go(to: floor)
            for corner in 0..<4 {
                editor.peek = Editor.Peek(corner: corner, allFloors: all)
                var png: Data?
                let took = ContinuousClock().measure { png = Export.picture(of: editor, paper: false) }
                #expect(png != nil && took < .milliseconds(1500), "\(took)")
                if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("stand-\(all ? "all" : "f\(floor)")-\(corner).png")) }
            }
        }
    }

    @Test func northAndLatitudeAreSaved() throws {
        #expect(NorthPanel.angle(to: CGPoint(x: 60, y: 0), in: 120) == 0 && NorthPanel.angle(to: CGPoint(x: 120, y: 60), in: 120) == 90)
        #expect(NorthPanel.angle(to: CGPoint(x: 0, y: 61), in: 120) == -90 && NorthPanel.angle(to: CGPoint(x: 60, y: 120), in: 120) == 180)
        var setup = Setup(.house)
        (setup.north, setup.latitude) = (-35, -30)
        let file = try SketchFile(data: SketchFile(setup: setup, floors: [Floor(name: "Floor 1")]).data())
        #expect(file.setup == setup && file.version == 1)
        // A file from before these settings.
        let old = try JSONDecoder().decode(Setup.self, from: Data(#"{"project":"house","units":"imperial","paper":"square"}"#.utf8))
        #expect(old.north == 0 && old.latitude == 40)
        // Only houses have a real sun.
        let blank = Editor(showsStart: false)
        blank.start(Setup(.blank))
        blank.sunTime = .midday
        #expect(blank.daylight == nil)
    }
}
