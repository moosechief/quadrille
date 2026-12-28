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

    /// Pictures of every kind of roof, to look at.
    @Test func roofPictures() throws {
        typealias Shape = SketchCore.Shape
        var d = Drawing(), loft = Drawing()
        let south = Shape(.wall, Point(0, 381.75), Point(288, 381.75)), north = Shape(.wall, Point(0, 2.25), Point(288, 2.25))
        var glass = Shape(.window, on: south, along: 144), left = Shape(.window, on: south, along: 75), right = Shape(.window, on: south, along: 213)
        (glass.span, glass.height, glass.lift) = (72, 72, 96)
        for i in [0, 1] { if i == 0 { (left.span, left.height, left.lift) = (36, 54, 20) } else { (right.span, right.height, right.lift) = (36, 54, 20) } }
        var door = Shape(.door, on: south, along: 144)
        door.span = 40
        d.add([south, north, door, glass, left, right, Shape(.wall, Point(0, 190), Point(288, 190)), .stairs(at: Point(196, 200), up: .north)])
        d.add([Shape(.door, on: d.shapes[6], along: 100)])
        d.add([.roof(.aFrame, Point(0, 0), Point(288, 384))])
        var rail = Shape(.wall, Point(80, 190), Point(208, 190))
        rail.height = 36
        loft.add([Shape(.wall, Point(80, 2.25), Point(208, 2.25)), rail])
        var bed = Shape(.rectangle, Point(110, 30), Point(170, 110))
        bed.height = 22
        loft.add([bed])

        func house(_ style: RoofStyle) throws -> Drawing {
            var d = Drawing()
            try d.addRoom(at: Point(0, 0), width: 180, depth: 204, thickness: 4.5)
            try d.addRoom(at: Point(184.5, 0), width: 140, depth: 204, thickness: 4.5)
            let s = d.shapes.filter { $0.kind == .wall && $0.a.y > 200 && $0.b.y > 200 }
            d.add([Shape(.door, on: s[0], along: 60), Shape(.window, on: s[1], along: 70), .roof(style, Point(-4.5, -4.5), Point(329, 208.5))])
            return d
        }
        var ell = Drawing()
        try ell.addRoom(at: Point(0, 0), width: 360, depth: 180, thickness: 4.5)
        try ell.addRoom(at: Point(0, 184.5), width: 150, depth: 160, thickness: 4.5)
        ell.add([.roof(.gable, Point(-4.5, -4.5), Point(364.5, 184.5)), .roof(.gable, Point(-4.5, 90), Point(154.5, 349), up: .east)])

        var low = Drawing(), high = Drawing()
        try low.addRoom(at: Point(0, 0), width: 200, depth: 220, thickness: 4.5)
        try low.addRoom(at: Point(204.5, 40), width: 130, depth: 140, thickness: 4.5)
        try high.addRoom(at: Point(0, 0), width: 200, depth: 220, thickness: 4.5)
        low.add(low.roofs(at: Point(270, 100), under: high))
        high.add(high.roofs(at: Point(100, 100)))
        let sets: [(String, [Drawing], Int?)] = [("wing", [low, high], nil), ("aframe", [d, loft], nil), ("aframe1", [d, loft], 0), ("gable", [try house(.gable)], nil), ("hip", [try house(.hip)], nil), ("shed", [try house(.shed)], nil), ("ell", [ell], nil)]
        for (name, floors, only) in sets {
            for view in RoofView.allCases {
                for corner in name.hasPrefix("aframe") ? [0, 1, 2] : [0] {
                    var png: Data?
                    let took = ContinuousClock().measure { png = Export.standing(Solids.scene(of: floors, only: only, corner: corner, roof: view), setup: Setup(.house)) }
                    #expect(png != nil && took < .milliseconds(1500), "\(name) \(view) \(took)")
                    if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("roof-\(name)-\(view.rawValue)-\(corner).png")) }
                }
            }
        }
    }

    @Test func roofsGoOnWithOneClick() throws {
        typealias Shape = SketchCore.Shape
        func shot(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
            settle()
            let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        func click(_ p: Point) { drag(p, p) }
        editor.edit {
            try? $0.addRoom(at: Point(0, 0), width: 288, depth: 180, thickness: 4.5)
            try? $0.addRoom(at: Point(0, 184.5), width: 130, depth: 110, thickness: 4.5)
        }
        editor.zoomToFit()
        press("f")
        #expect(editor.tool == .roof)
        click(Point(100, 60))
        #expect(editor.tool == .select && editor.selection.count == 2 && editor.selectedShapes.allSatisfy { $0.kind == .roof && !$0.settled })
        try shot("roof-plan-ell.png")
        // The rooms and walls under it can still be picked, and so can it.
        editor.selection = []
        click(Point(292, 100))
        #expect(editor.selected == nil || editor.selected?.kind == .wall)
        try shot("roof-plan-idle.png")
        editor.selection = []
        click(Point(200, 90))
        #expect(editor.selected?.kind == .roof)
        try shot("roof-plan-one.png")
        // Clicking with the tool again selects what is there.
        press("f")
        click(Point(100, 60))
        #expect(editor.drawing.shapes.filter { $0.kind == .roof }.count == 2)
        #expect(editor.file.version == 3)
        let copy = try SketchFile(data: editor.file.data())
        #expect(copy.floors[0].drawing == editor.drawing)
        editor.undo()
        #expect(!editor.hasRoof)
        editor.redo()
        #expect(editor.hasRoof)
        editor.undo()

        // Dragged by hand, it catches on the outside of the walls.
        press("f")
        drag(Point(-3, -3), Point(291, 183))
        let r = try #require(editor.selected)
        #expect(r.kind == .roof && r.a.isNear(Point(-4.5, -4.5)) && r.b.isNear(Point(292.5, 184.5)), "\(r.a) \(r.b)")
        editor.edit { $0.update([r.id]) { $0.setRoof(.hip) } }
        try shot("roof-plan-hip.png")

        // An A-frame with a loft, from two end walls.
        editor.selectAll()
        editor.deleteSelection()
        editor.edit { $0.add([Shape(.wall, Point(0, 2.25), Point(288, 2.25)), Shape(.wall, Point(0, 381.75), Point(288, 381.75))]) }
        editor.zoomToFit()
        press("f")
        click(Point(100, 200))
        let a = try #require(editor.selected)
        editor.edit { $0.update([a.id]) { $0.setRoof(.aFrame) } }
        #expect(!a.ridgeIsLevel && editor.headroom.count == 2)
        try shot("roof-plan-aframe.png")
        editor.addFloor(above: true)
        #expect(editor.selected?.kind == .loft)
        editor.selection = []
        #expect(editor.headroom.count == 4)
        try shot("roof-plan-loft.png")
        #expect(Export.picture(of: editor, paper: true) != nil)
    }

    /// Everything about a loft by hand, the way a person would do it.
    @Test func aLoftIsAFloorPulledBack() throws {
        typealias Shape = SketchCore.Shape
        func both(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
            func shot(_ name: String) throws {
                settle()
                let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("loft-" + name + ".png"))
            }
            try shot(name + "-plan")
            editor.togglePeek(); editor.roofView = .cutaway
            try shot(name + "-34")
            editor.togglePeek()
        }
        func click(_ p: Point) { drag(p, p) }
        var loft: Shape { editor.floors[1].drawing.shapes.first { $0.kind == .loft }! }
        press("w"); drag(Point(0, 0), Point(288, 0))
        press("w"); drag(Point(0, 384), Point(288, 384))
        editor.zoomToFit()
        press("f"); click(Point(144, 200))
        let roof = editor.selected!.id
        editor.edit { $0.update([roof]) { $0.setRoof(.aFrame) } }

        // The floor is just there, from wall to wall, and one Undo takes it away again.
        editor.addFloor(above: true)
        #expect(editor.selected?.kind == .loft && editor.tool == .select && loft.a.y == 2.25 && loft.b.y == 381.75)
        try both("1-added")
        editor.undo()
        #expect(editor.floors.count == 1)
        editor.redo()
        editor.go(to: 1)

        // Its end is pulled back from any spot along it, without selecting it first.
        let left = loft.a.x, right = loft.b.x
        drag(Point(100, 381.75), Point(90, 193))
        #expect(loft.a == Point(left, 2.25) && loft.b.x == right && abs(loft.b.y - 192) < 3, "\(loft.a) \(loft.b)")
        try both("2-pulled")
        // Or its depth is typed, and the far end stays at its wall.
        editor.selection = [loft.id]
        press("16'"); press("\r", code: 36)
        #expect(loft.a.y == 2.25 && abs(loft.b.y - 194.25) < 1e-6 && loft.settled, "\(loft.a) \(loft.b)")
        // The middle doesn't drag; past the end wall it stops.
        drag(Point(144, 100), Point(180, 130))
        #expect(loft.a.x == left && abs(loft.b.y - 194.25) < 1e-6)
        editor.selection = []
        click(Point(144, 100))
        #expect(editor.selected?.kind == .loft)

        // A wall along the open edge, by eye, is a railing, caught between the slopes.
        press("w"); drag(Point(left + 3, 195), Point(right - 3, 190))
        let rail = try #require(editor.selected)
        #expect(rail.kind == .wall && rail.height == 36 && abs(rail.a.x - left) < 0.01 && abs(rail.b.x - right) < 0.01 && abs(rail.a.y - 192) < 0.01 && abs(rail.b.y - 192) < 0.01, "\(rail.a) \(rail.b) \(rail.height)")
        press("v")
        try both("3-railing")
        // Another wall is just a wall.
        press("w"); drag(Point(left + 3, 98), Point(right - 3, 98))
        #expect(editor.selected?.height == 96 && Solids.rooms(editor.floors.map(\.drawing), floor: 1).count == 2)
        editor.undo()
        press("v")
        drag(loft.handles.max { $0.y < $1.y }!, Point(144, 240))
        #expect(abs(loft.b.y - 240) < 3 && abs(editor.drawing[rail.id]!.a.y - loft.b.y + 2.25) < 0.01, "\(loft.b.y) \(editor.drawing[rail.id]!.a.y)")
        // And back: a small drag moves it a little, not onto its own railing.
        let edge = loft.b.y
        drag(Point(100, edge), Point(100, edge + 13))
        #expect(abs(loft.b.y - edge - 12) < 1.5, "\(loft.b.y - edge)")
        editor.undo()
        editor.undo()
        #expect(abs(loft.b.y - 194.25) < 1e-6)

        // The Roof tool finds the A-frame.
        press("f"); click(Point(144, 100))
        #expect(editor.floor == 0 && editor.selected?.id == roof && editor.floors[1].drawing.shapes.allSatisfy { $0.kind != .roof })
        // A new slope or a longer house refits the loft, as one step.
        editor.edit { $0.update([roof]) { $0.pitch = 2 } }
        #expect(abs(loft.a.x - 54) < 1e-6)
        editor.undo()
        #expect(loft.a.x == left)

        // Added before the roof was an A-frame, the floor still gets there.
        editor.start(Setup(.house))
        editor.selectAll(); editor.deleteSelection()
        while editor.floors.count > 1 { editor.deleteFloor(1) }
        editor.edit { $0.add([Shape(.wall, Point(0, 0), Point(288, 0)), Shape(.wall, Point(0, 384), Point(288, 384))]); $0.add($0.roofs()) }
        editor.addFloor(above: true)
        #expect(editor.drawing.shapes.isEmpty)
        editor.go(to: 0)
        editor.edit { d in d.update(Set(d.shapes.map(\.id))) { if $0.kind == .roof { $0.setRoof(.aFrame) } } }
        #expect(editor.floors[1].drawing.shapes.map(\.kind) == [.loft])
    }

    @Test func areasAreDrawnWithABrokenOutline() throws {
        press("r"); editor.setStyle(.dashed); drag(Point(0, 0), Point(120, 96))
        let id = editor.selected!.id
        #expect(editor.isArea(editor.selected!) && editor.drawing[id]?.style == .dashed)
        // From its middle it moves, as any shape does.
        editor.selection = []
        press("v"); drag(Point(60, 48), Point(108, 48))
        #expect(editor.selection == [id] && abs(editor.drawing[id]!.a.x - 48) < 3)
        editor.setText("Porch", at: Point(80, 40), textSize: 10, existing: nil)
        editor.togglePeek()
        #expect(editor.hasNames && Set(editor.peekScene.faces.compactMap(\.name?.text)) == ["Porch"])
        editor.showNames = false
        #expect(!editor.peekScene.faces.contains { $0.name != nil } && editor.peekScene.faces.contains { $0.mark != nil })
        editor.showNames = true
        editor.togglePeek()
        // On blank paper it is a drawing of a box, and nothing more.
        editor.start(Setup(.blank))
        #expect(!editor.isArea(editor.drawing[id] ?? editor.floors[0].drawing.shapes.first { $0.isArea } ?? SketchCore.Shape(.line, Point(0, 0), Point(1, 1))))
    }

    /// Turning, changing the light and lifting the roof all leave the house where it is on screen, at the same size.
    @Test func theHouseHoldsStillWhenItTurns() throws {
        editor.start(Setup(.house))
        editor.edit { d in
            d.shapes = []
            try? d.addRoom(at: Point(0, 0), width: 300, depth: 150, thickness: 4.5)
            var yard = SketchCore.Shape(.rectangle, Point(-100, 160), Point(100, 500))
            yard.style = .dotted
            d.add([.roof(.gable, Point(-4.5, -4.5), Point(304.5, 154.5)), yard])
        }
        editor.togglePeek()
        var spots: [CGPoint] = [], zooms: Set<Double> = []
        for time in [nil] + Daylight.Time.allCases.map(Optional.some) {
            for season in Daylight.Season.allCases {
                for roof in RoofView.allCases {
                    for corner in 0..<4 {
                        (editor.sunTime, editor.sunSeason, editor.roofView) = (time, season, roof)
                        editor.peek?.corner = corner
                        let scene = editor.peekScene, r = try #require(Renderer.framing(scene.frame, size: CGSize(width: 1200, height: 800), margin: 80, setup: editor.setup))
                        // The middle of the house, turned with it.
                        let turned: [Point] = [Point(150, 75), Point(75, -150), Point(-150, -75), Point(-75, 150)]
                        let p = turned[corner]
                        spots.append(r.toScreen(Face.project(Point3(p.x, p.y, 0))))
                        zooms.insert((r.zoom * 1e9).rounded())
                        // Everything but a long shadow stays inside the margin.
                        let inside = CGRect(x: 79, y: 79, width: 1042, height: 642)
                        for f in scene.faces where !f.isGround {
                            let seen: [CGPoint] = f.outline.map { r.toScreen($0) }
                            #expect(seen.allSatisfy { inside.contains($0) })
                        }
                    }
                }
            }
        }
        let first = spots[0]
        let still = spots.allSatisfy { abs($0.x - 600) < 1e-6 && abs($0.y - first.y) < 1e-6 }
        #expect(zooms.count == 1 && still, "\(zooms) \(spots.prefix(4))")
    }

    /// The hillside A-frame: a walk-out basement, a loft over the north end, and windows in both gables.
    private func hillside() {
        editor.start(Setup(.house))
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 135, depth: 156, thickness: 4.5)
            try? d.addRoom(at: Point(139.5, 0), width: 196.5, depth: 156, thickness: 4.5)
            try? d.addRoom(at: Point(0, 160.5), width: 336, depth: 270, thickness: 4.5)
            let south = d.shapes.filter { $0.kind == .wall && min($0.a.y, $0.b.y) > 420 }[0]
            d.add([SketchCore.Shape(.window, on: south, along: 100), SketchCore.Shape(.window, on: south, along: 220), .stairs(at: Point(104, 190), up: .north),
                   .roof(.aFrame, Point(-4.5, -4.5), Point(340.5, 435), up: .east), .grade(at: Point(400, 0), below: 6), .grade(at: Point(400, 430), below: 110)])
        }
        editor.addFloor(above: false)
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 336, depth: 430.5, thickness: 4.5)
            let south = d.shapes.filter { $0.kind == .wall && min($0.a.y, $0.b.y) > 420 }[0]
            d.add([SketchCore.Shape(.door, on: south, along: 168), SketchCore.Shape(.window, on: south, along: 60)])
        }
        editor.addFloor(above: true, name: "Loft")
        editor.edit { d in let l = d.shapes[0]; d.moveCorner(l.handles[0].y > l.handles[1].y ? 0 : 1, of: l.id, to: Point(168, 192)) }
        editor.go(to: 1)
        editor.zoomToFit()
    }
    private func shot(_ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        settle()
        let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    /// A spot on the wall in view, as the pointer finds it.
    private func on(_ x: Double, _ y: Double) -> Point { Point(x, -y) }

    @Test func aWallSeenStraightOn() throws {
        hillside()
        var d: Drawing { editor.drawing }
        let south = d.shapes.filter { $0.kind == .wall && min($0.a.y, $0.b.y) > 420 }[0], plan = (editor.origin, editor.zoom)
        let double = { [self] (p: Point) in
            let e = NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(editor.toScreen(p), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
            canvas.mouseDown(with: e); canvas.mouseUp(with: e)
        }
        editor.tool = .select
        double(Point(30, south.a.y))
        var e: Elevation { editor.elevation! }
        #expect(editor.facing?.wall == south.id && e.isOutside && e.title == "South side" && e.openings.count == 2)
        #expect(e.peak != nil && abs(e.peak! - e.width / 2) < 0.1 && e.height > 250 && e.ground!.0.y < -90 && editor.tools == [.select, .hand, .door, .window, .polygon])
        // Seen from the south, east is to the right.
        let pair = d.shapes.filter { $0.kind == .window }.sorted { $0.center.x < $1.center.x }, first = pair[0]
        #expect(abs(e.box(of: pair[1])!.x0 - e.box(of: first)!.x0 - pair[1].center.x + first.center.x) < 0.01)
        try shot("wall-1-south")

        // Dragged up and over, it catches on the middle of the peak, and the plan has it there too.
        let was = e.box(of: first)!
        editor.selection = []
        drag(on(was.middle, 50), on(e.peak! + 2, 160))
        let now = e.box(of: d[first.id]!)!
        #expect(abs(now.middle - e.peak!) < 0.01 && abs(now.y0 - 142) < 7 && now.width == 36 && now.height == 48, "\(now)")
        #expect(abs(d[first.id]!.center.x - 168) < 0.01 && d[first.id]!.host == south.id)
        try shot("wall-2-moved")
        editor.undo()
        #expect(e.box(of: d[first.id]!)! == was && editor.facing != nil)
        editor.redo()
        // It stops at the slope.
        drag(on(now.middle, now.y0 + 24), on(20, now.y0 + 24))
        #expect(e.holds(e.box(of: d[first.id]!)!))
        // A corner pulls it bigger, and typed sizes set all three.
        editor.selection = [first.id]
        let b = e.box(of: d[first.id]!)!
        drag(on(b.x1, b.y0), on(b.x1 + 18, b.y0 - 12))
        let big = e.box(of: d[first.id]!)!
        #expect(big.x0 == b.x0 && big.y1 == b.y1 && big.width > 45 && big.height > 52, "\(b) \(big)")
        press("4'"); press("\t", code: 48); press("5'"); press("\t", code: 48); press("9'"); try shot("wall-3-typing"); press("\r", code: 36)
        #expect(d[first.id]!.span == 48 && d[first.id]!.height == 60 && d[first.id]!.lift == 108)
        // Arrows move what is selected.
        press("", code: 126)
        #expect(d[first.id]!.lift > 108 && editor.facing?.wall == south.id)

        // A drag draws a window and a click puts in a door.
        press("n"); drag(on(60, 24), on(108, 84))
        let new = try #require(editor.selected)
        #expect(new.kind == .window && new.host == south.id && abs(new.span - 48) < 7 && abs(new.lift - 24) < 7 && editor.tool == .select)
        press("d"); click(on(270, 40))
        #expect(editor.selected?.kind == .door && editor.selected?.lift == 0 && editor.selected?.span == 32)
        editor.duplicate()
        #expect(d.shapes.filter { $0.kind == .door }.count == 2 && Set(d.shapes.filter { $0.kind == .door }.map(\.along)).count == 2)
        editor.deleteSelection()
        try shot("wall-4-drawn")

        // Around the house: along the sides, the slopes are the walls.
        editor.selection = []
        press("", code: 124)
        #expect(e.title == "West slope" && e.isSlope && e.openings.isEmpty && editor.tools == [.select, .hand, .window], "\(e.title)")
        press("", code: 124)
        #expect(e.title == "North side" && !e.levels.isEmpty && e.stairs.isEmpty, "\(e.title)")
        try shot("wall-5-north")
        press("", code: 124)
        #expect(e.title == "East slope")
        press("", code: 124)
        #expect(e.title == "South side")
        editor.turnAround()
        #expect(e.title == "Room, south wall" && !e.isOutside)
        try shot("wall-6-inside")
        // Esc goes back to the plan just as it was.
        press("\u{1b}", code: 53)
        #expect(editor.facing == nil && editor.origin == plan.0 && editor.zoom == plan.1 && editor.tools.contains(.wall))
        // Taking away the wall leaves the view too.
        editor.go(to: 0)
        let low = d.shapes.first { $0.kind == .door }!
        editor.face(low)
        #expect(editor.selection == [low.id] && e.ground != nil && !e.otherOpenings.isEmpty)
        try shot("wall-7-basement")
        editor.go(to: 1)
        #expect(editor.facing == nil)
    }

    @Test func oddWindowsOnAWall() throws {
        hillside()
        var d: Drawing { editor.drawing }
        var e: Elevation { editor.elevation! }
        let south = d.shapes.filter { $0.kind == .wall && min($0.a.y, $0.b.y) > 420 }[0]
        editor.face(south)
        let peak = e.peak!, count = d.shapes.count
        func shape(_ id: UUID) -> [Point] { e.outline(of: d[id], in: e.box(of: d[id]!)!) }

        // Corner by corner, closed on the first one.
        press("p")
        #expect(editor.tool == .polygon)
        for p in [on(peak - 36, 150), on(peak + 36, 150)] { click(p) }
        #expect(editor.polygon.count == 2 && d.shapes.count == count)
        click(on(peak, 210))
        try shot("odd-1-drawing")
        click(on(peak - 36, 150))
        let tri = try #require(editor.selected)
        #expect(tri.isOdd && tri.host == south.id && editor.tool == .select && editor.polygon.isEmpty && shape(tri.id).count == 3, "\(tri)")
        try shot("odd-2-drawn")
        // A corner far outside stops at the slope, and one corner drags by itself.
        let top = shape(tri.id).max { $0.y < $1.y }!
        drag(on(top.x, top.y), on(top.x + 24, top.y - 12))
        let moved = shape(tri.id)
        #expect(moved.contains { abs($0.x - top.x - 24) < 7 && abs($0.y - top.y + 12) < 7 } && moved.filter { abs($0.y - 150) < 7 }.count == 2, "\(moved)")
        editor.undo()
        // All of it moves together.
        let was = Box(around: shape(tri.id))
        drag(on(was.middle, was.y0 + 10), on(was.middle, was.y0 - 20))
        #expect(shape(tri.id).count == 3 && abs(Box(around: shape(tri.id)).y0 - was.y0 + 30) < 7)
        // Escape gives up on one that isn't finished, and Delete takes back a corner.
        press("p"); click(on(60, 24)); click(on(100, 24)); press("\u{7f}", code: 51)
        #expect(editor.polygon.count == 1)
        press("\u{1b}", code: 53)
        #expect(editor.polygon.isEmpty && editor.facing != nil)
        // Crossed sides can't be glass. The corners stay, to be fixed.
        for p in [on(60, 24), on(120, 60), on(120, 24), on(60, 60)] { click(p) }
        press("\r", code: 36)
        #expect(editor.polygon.count == 4 && editor.facing != nil)
        press("\u{1b}", code: 53); press("v")

        // The classic front: everything else off the wall, then one window filled out to the slopes.
        editor.edit { d in d.delete(Set(d.shapes.filter { $0.host == south.id }.map(\.id))) }
        press("n"); drag(on(peak - 24, 12), on(peak + 24, 60))
        let front = try #require(editor.selected)
        try shot("odd-3-before")
        editor.fill(wide: false)
        #expect(shape(front.id).count == 5 && abs(e.box(of: d[front.id]!)!.width - front.span) < 0.01, "\(shape(front.id))")
        try shot("odd-4-to-roof")
        editor.fill(wide: true)
        #expect(shape(front.id).count == 3 && e.box(of: d[front.id]!)!.width > 200, "\(shape(front.id))")
        try shot("odd-5-front")
        editor.undo()
        #expect(shape(front.id).count == 5)
        editor.redo()
        press("\u{1b}", code: 53); press("\u{1b}", code: 53)
        #expect(editor.facing == nil)
        try shot("odd-6-plan")
        for (name, view) in [("on", RoofView.on), ("cutaway", .cutaway), ("sun", .off)] {
            editor.peek = Editor.Peek(corner: 1, allFloors: true)
            (editor.roofView, editor.sunTime, editor.sunSeason) = (view, name == "sun" ? .midday : nil, .winter)
            try shot("odd-7-" + name)
        }
        editor.peek = nil
    }

    @Test func garageDoors() throws {
        editor.start(Setup(.house))
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 288, depth: 264, thickness: 4.5)
            try? d.addRoom(at: Point(292.5, 0), width: 168, depth: 264, thickness: 4.5)
        }
        editor.zoomToFit()
        var d: Drawing { editor.drawing }
        // Clicked in as a door, then typed as wide as a garage door: it becomes one, opening indoors.
        press("d"); click(Point(144, 266))
        let id = try #require(editor.selected).id
        #expect(d[id]?.isGarage == false)
        press("16'"); press("\r", code: 36)
        #expect(d[id]!.isGarage && d[id]!.span == 192 && d[id]!.height == 84)
        #expect(d.extent!.max.y < 300, "\(d.extent!)")
        try shot("garage-1-plan")
        // Undo takes the width and the kind back together. By the switch, it gets the usual size.
        editor.undo()
        #expect(d[id]?.isGarage == false && d[id]?.span == 32)
        editor.edit { $0.setGarage(id, true) }
        #expect(d[id]!.isGarage && d[id]!.span == 108 && d[id]!.height == 84 && d.extent!.max.y < 300)
        editor.edit { $0.setGarage(id, false) }
        #expect(!d[id]!.isGarage && d[id]!.span == 32 && d[id]!.height == 80)
        editor.edit { $0.set(.width, of: id, to: 192) }

        editor.edit { $0.update([id]) { $0.settled = false } }
        editor.face(d[d[id]!.host!]!)
        try shot("garage-2-wall")
        // Drawn wide on the wall, it is one from the start.
        press("d"); drag(on(330, 0), on(426, 84))
        #expect(editor.selected?.isGarage == true && editor.selected!.id != id, "\(String(describing: editor.selected))")
        editor.undo()
        press("\u{1b}", code: 53); press("\u{1b}", code: 53)
        for corner in [0, 1, 2] {
            editor.peek = Editor.Peek(corner: corner, allFloors: true)
            try shot("garage-3-corner\(corner)")
        }
        editor.peek = nil
        // Closed, it keeps the sun out. An open doorway doesn't.
        let light = Daylight(.midday, .winter)
        func lit(_ d: Drawing) -> Double { Solids.sunOnFloors([d], light: light)[0].reduce(0) { $0 + $1.share } }
        var open = d
        open.update([id]) { $0.swing &= ~4 }
        #expect(lit(d) == 0 && lit(open) > 0, "\(lit(d)) \(lit(open))")
        let file = SketchFile(setup: Setup(.house), floors: { var f = Floor(name: "Floor 1"); f.drawing = d; return [f] }())
        #expect(try SketchFile(data: file.data()) == file)
    }

    @Test func skylightsInTheRoof() throws {
        hillside()
        var d: Drawing { editor.drawing }
        var e: Elevation { editor.elevation! }
        let roof = d.shapes.first { $0.kind == .roof }!, double = { [self] (p: Point) in
            click(p)
            let e = NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(editor.toScreen(p), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
            canvas.mouseDown(with: e); canvas.mouseUp(with: e)
        }
        // The Window tool still prefers a wall, and takes the roof where there is none.
        press("n"); click(Point(60, 330))
        let low = try #require(editor.selected)
        #expect(low.kind == .skylight && low.host == roof.id && low.up == .east && editor.tool == .select)
        try shot("sky-1-plan")
        // Dragged past the ridge, it is in the other slope.
        drag(Point(60, 330), Point(280, 330))
        #expect(editor.selected?.up == .west && editor.selected!.center.x > 200 && editor.selected?.height == 48)
        editor.undo()
        #expect(editor.selected?.up == .east)
        press("3'"); press("\t", code: 48); press("5'"); press("\r", code: 36)
        #expect(d[low.id]!.span == 36 && d[low.id]!.height == 60)
        let at = d[low.id]!.lift
        press("", code: 124)
        #expect(d[low.id]!.lift > at && d[low.id]!.lift < at + 12.01)

        // From the loft, the A-frame around it counts, and that skylight belongs to the loft.
        editor.go(to: 2)
        press("n"); click(Point(130, 100))
        let high = try #require(editor.selected)
        #expect(high.kind == .skylight && high.host == roof.id && editor.floor == 2)
        try shot("sky-2-loft")
        let plan = (editor.origin, editor.zoom)
        double(high.center)
        #expect(e.title == "West slope" && e.openings.count == 2 && editor.selection == [high.id] && e.levels.count == 1)
        try shot("sky-3-slope")
        // Both can be moved from here, whichever floor they belong to, and Esc comes back to the loft.
        let was = e.box(of: low.id == high.id ? high : editor.find(low.id)!)!
        drag(on(was.middle, was.y0 + 10), on(was.middle + 30, was.y0 + 34))
        let now = e.box(of: editor.find(low.id)!)!
        #expect(editor.floor == 1 && now.x0 > was.x0 + 15 && now.y0 > was.y0 + 15 && now.width == 36 && now.height == 60)
        press("n"); drag(on(20, 60), on(60, 130))
        #expect(editor.selected?.kind == .skylight && abs(editor.selected!.span - 40) < 7 && abs(editor.selected!.height - 70) < 7)
        try shot("sky-4-drawn")
        editor.turnAround()
        #expect(!e.isOutside && e.openings.count == 3)
        press("\u{1b}", code: 53)
        #expect(editor.facing == nil && editor.floor == 2 && editor.origin == plan.0 && editor.zoom == plan.1)
        // Double-clicking the wall under the slope faces the slope.
        editor.go(to: 1)
        editor.face(d.shapes.first { $0.kind == .wall && max($0.a.x, $0.b.x) < 0 && $0.length > 200 }!)
        #expect(editor.elevation?.title == "West slope")
        press("\u{1b}", code: 53)

        for (name, view, all) in [("on", RoofView.on, true), ("cutaway", .cutaway, true), ("sun", .off, true)] {
            editor.peek = Editor.Peek(corner: 1, allFloors: all)
            (editor.roofView, editor.sunTime, editor.sunSeason) = (view, name == "sun" ? .afternoon : nil, .summer)
            try shot("sky-5-" + name)
        }
        editor.peek = nil
        // Taking the roof away takes them too, on every floor, and Undo brings them back.
        editor.selection = [roof.id]
        editor.deleteSelection()
        #expect(!editor.floors.contains { $0.drawing.shapes.contains { $0.kind == .skylight } })
        editor.undo()
        #expect(editor.floors.flatMap(\.drawing.shapes).filter { $0.kind == .skylight }.count == 3)
    }

    @Test func turningGoesAllTheWayAround() throws {
        editor.start(Setup(.house))
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 180, depth: 144, thickness: 4.5)
            try? d.addRoom(at: Point(184.5, 0), width: 120, depth: 144, thickness: 4.5)
            d.add([SketchCore.Shape(text: "Kitchen", at: Point(70, 60), textSize: 12, size: Point(50, 14)), .stairs(at: Point(4, 6), up: .south), .roof(.gable, Point(-4.5, -4.5), Point(309, 148.5))])
        }
        editor.addFloor(above: true)
        editor.go(to: 0)
        func titles(_ n: Int, _ code: UInt16) -> [String] { (0..<n).map { _ in press("", code: code); return editor.elevation!.title } }
        let walls = editor.drawing.shapes.filter { $0.kind == .wall }
        let south = walls.first { min($0.a.y, $0.b.y) > 140 }!, middle = walls.first { abs($0.a.x - 182.25) < 1 && abs($0.b.x - 182.25) < 1 }!
        editor.face(south)
        // The two rooms' south walls are one side of the house.
        #expect(editor.elevation!.crossings.count == 1 && editor.elevation!.width > 308)
        try shot("wall-8-plain")
        #expect(titles(4, 124) == ["West side", "North side", "East side", "South side"])
        #expect(titles(4, 123) == ["East side", "North side", "West side", "South side"])
        editor.face(middle, near: Point(170, 70))
        #expect(editor.elevation!.title == "Kitchen, east wall")
        #expect(titles(4, 124) == ["Kitchen, south wall", "Kitchen, west wall", "Kitchen, north wall", "Kitchen, east wall"])
        _ = titles(2, 124)
        #expect(!editor.elevation!.stairs.isEmpty)
        try shot("wall-9-stairs")
        editor.start(Setup(.blank))
        editor.edit { $0.add([SketchCore.Shape(.line, Point(0, 0), Point(50, 0))]) }
        editor.face(editor.drawing.shapes[0])
        #expect(editor.facing == nil)
    }

    @Test func anyFloorStandsByItself() throws {
        editor.start(Setup(.house))
        drawRoom()
        editor.addFloor(above: false); drawRoom()
        editor.addFloor(above: true); drawRoom(); press("n"); click(Point(120, 144))
        #expect(editor.floors.map(\.name) == ["Basement", "Floor 1", "Floor 2"])
        editor.go(to: 1)
        editor.togglePeek()
        #expect(editor.peekFloor == nil)
        let all = editor.peekFaces.count
        for i in 0..<3 {
            editor.peekFloor = i
            #expect(editor.peekFloor == i && editor.floor == i && editor.peek != nil && !editor.peekFaces.isEmpty && editor.peekFaces.count < all)
            #expect(editor.peekFaces.contains(where: \.isGlass) == (i == 2))
            if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
                settle()
                let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("floor-\(i).png"))
            }
        }
        editor.peekFloor = nil
        #expect(editor.peekFaces.count == all)
        press("\u{1b}", code: 53)
        #expect(editor.floor == 2, "the plan shows the floor last looked at")
        // Words beside a ground mark at the edge fit in a picture of the plan.
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 120, depth: 240, thickness: 4.5)
        func wide(_ d: Drawing) -> Int { Export.plan(d, setup: Setup(.house), paper: true, sharpness: 1).flatMap(NSBitmapImageRep.init(data:))?.pixelsWide ?? 0 }
        d.add([.grade(at: Point(200, 0), below: 6)])
        var bare = d
        bare.shapes[bare.shapes.count - 1] = Shape(.line, Point(200, 0), Point(200, 1))
        let (w, b) = (wide(d), wide(bare))
        #expect(b > 0 && w > b + 60, "\(w) \(b)")
    }

    @Test func theGroundIsClickedAndTyped() throws {
        func shot(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
            settle()
            let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("mark-" + name + ".png"))
        }
        editor.start(Setup(.house))
        drawRoom()
        editor.edit { try? $0.addRoom(at: Point(-60, -80), width: 1, depth: 1, thickness: 1) }
        editor.undo()
        editor.addFloor(above: false)
        #expect(editor.floors.main == 1 && editor.isSunk == false, "an empty floor has nothing to bury")
        drawRoom()
        press("n"); click(Point(120, 144))
        #expect(editor.isSunk)

        // From the basement, a click goes to the main floor. The mark starts where the ground is, so nothing moves yet.
        let before = editor.peekScene.faces.count
        press("g"); click(Point(120, -40))
        var marks: [SketchCore.Shape] { editor.floors[1].drawing.grades }
        #expect(editor.floor == 1 && editor.tool == .select && marks.count == 1 && editor.selected?.kind == .grade && before == editor.peekScene.faces.count)
        #expect(marks[0].lift == 12, "\(marks[0].lift)")
        press("6\""); press("\r", code: 36)
        #expect(marks[0].lift == 6 && marks[0].settled)
        press("g"); click(Point(120, 190))
        press("9'"); try shot("typing"); press("\r", code: 36)
        #expect(marks.count == 2 && marks[1].lift == 108)
        editor.selection = []; try shot("slope")
        editor.selection = [marks[1].id]; try shot("selected")
        // A third click moves the nearer one, and keeps its depth.
        press("g"); click(Point(60, 200))
        #expect(marks.count == 2 && marks[1].lift == 108 && (marks[1].a - Point(60, 200)).length < 7)
        editor.undo()
        #expect(marks[1].a.x > 100)
        // It drags like anything else.
        editor.selection = []
        drag(marks[1].a, marks[1].a + Point(24, 24))
        #expect(marks[1].a.x > 130 && marks[1].a == marks[1].b)
        press("-1'"); press("\r", code: 36)
        #expect(marks[1].lift == -12)
        editor.edit { $0.delete(Set(marks.map(\.id))) }
        #expect(marks.isEmpty && editor.isSunk)

        editor.go(to: 0)
        editor.selection = [try #require(editor.drawing.shapes.first { $0.isOpening }).id]
        try shot("window")
        editor.togglePeek(); try shot("view"); editor.togglePeek()
        editor.start(Setup(.blank))
        #expect(!editor.tools.contains(.grade))
    }

    @Test func theHouseHoldsStillInTheGround() throws {
        var low = Drawing()
        try low.addRoom(at: Point(0, 0), width: 300, depth: 150, thickness: 4.5)
        var top = low
        top.add([.grade(at: Point(0, -10), below: 6), .grade(at: Point(80, 170), below: 90)])
        var frames: [Solids.Frame] = [], spots: [Point] = []
        for ground in GroundView.allCases {
            for light in [nil, Daylight(.midday, .winter), Daylight(.morning, .summer)] {
                for corner in 0..<4 {
                    let f = Solids.scene(of: [low, top], corner: corner, light: light, main: 1, ground: ground).frame
                    let p = [Point(150, 75), Point(75, -150), Point(-150, -75), Point(-75, 150)][corner]
                    frames.append(f)
                    spots.append(Face.project(Point3(p.x, p.y, 0)) - f.center)
                }
            }
        }
        #expect(frames.allSatisfy { $0.half.isNear(frames[0].half) } && spots.allSatisfy { $0.isNear(spots[0]) })
    }

    @Test func groundPictures() throws {
        typealias Shape = SketchCore.Shape
        func words(_ s: String, _ x: Double, _ y: Double, _ size: Double = 10) -> Shape {
            let m = Editor.measure(s, textSize: size)
            return Shape(text: s, at: Point(x - m.x / 2, y - m.y / 2), textSize: size, size: m)
        }
        func house(_ marks: [Shape]) throws -> [Drawing] {
            var low = Drawing(), d = Drawing()
            for i in [0, 1] {
                var f = Drawing()
                try f.addRoom(at: Point(0, 0), width: 180, depth: 216, thickness: 4.5)
                try f.addRoom(at: Point(184.5, 0), width: 150, depth: 216, thickness: 4.5)
                let south = f.shapes.filter { $0.kind == .wall && $0.a.y > 210 && $0.b.y > 210 }, east = f.shapes.filter { $0.kind == .wall && $0.a.x > 330 && $0.b.x > 330 }
                f.add([Shape(.door, on: south[0], along: 60), Shape(.window, on: south[1], along: 70), Shape(.window, on: east[0], along: 100)])
                if i == 0 { low = f } else { d = f }
            }
            low.add([words("Shop", 90, 90), .stairs(at: Point(190, 20), up: .north)])
            var yard = Shape(.rectangle, Point(-150, 10), Point(-30, 200)), drive = Shape(.rectangle, Point(200, 240), Point(300, 420))
            (yard.style, drive.style) = (.dotted, .dotted)
            d.add([yard, words("Garden", -90, 100, 14), drive, words("Drive", 250, 330, 14), .roof(.gable, Point(-4.5, -4.5), Point(339, 220.5))] + marks)
            return [low, d]
        }
        let north = Point(165, -4.5), south = Point(165, 220.5)
        let sets: [(String, [Shape])] = [("full", []), ("half", [.grade(at: north, below: 48)]), ("walkout", [.grade(at: north, below: 6), .grade(at: south, below: 108)])]
        for (name, marks) in sets {
            let h = try house(marks)
            for view in GroundView.allCases {
                for corner in 0..<4 {
                    var png: Data?
                    let took = ContinuousClock().measure { png = Export.standing(Solids.scene(of: h, corner: corner, main: 1, ground: view), setup: Setup(.house)) }
                    #expect(png != nil && took < .milliseconds(1500), "\(name) \(took)")
                    if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ground-\(name)-\(view)-\(corner).png")) }
                }
            }
            if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
                try Export.standing(Solids.scene(of: h, only: 0, corner: 0, main: 1), setup: Setup(.house))?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ground-\(name)-only.png"))
                try Export.standing(Solids.scene(of: h, corner: 0, light: Daylight(.afternoon, .winter), main: 1), setup: Setup(.house))?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ground-\(name)-sun.png"))
            }
        }
    }

    @Test func aDottedShapeIsMadeLevel() throws {
        editor.start(Setup(.house))
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 240, depth: 240, thickness: 4.5)
            let south = d.shapes.filter { $0.kind == .wall && min($0.a.y, $0.b.y) > 230 }[0]
            var door = SketchCore.Shape(.door, on: south, along: 120), drive = SketchCore.Shape(.rectangle, Point(20, 244.5), Point(220, 480))
            (door.span, door.height, door.swing, drive.style) = (192, 84, 4, .dotted)
            d.add([door, drive, .grade(at: Point(-150, 120), below: 40), .grade(at: Point(450, 120), below: -20)])
        }
        editor.zoomToFit()
        var d: Drawing { editor.drawing }
        let base = d.grades, drive = d.shapes.first { $0.style == .dotted }!
        press("g"); click(Point(120, 400))
        let pad = try #require(d.pads.first)
        #expect(d.pads.count == 1 && editor.selected?.id == pad.mark.id && d.grades == base && d.idleMarks.isEmpty)
        // It starts from how high the ground was right there.
        #expect(abs(pad.mark.lift - 13) < 1, "\(pad.mark.lift)")
        press("1'"); press("\r", code: 36)
        #expect(d.pads[0].mark.lift == 12)
        try shot("pad-1-plan")
        // A second click in it finds the same mark.
        editor.selection = []; press("g"); click(Point(60, 300))
        #expect(d.pads.count == 1 && editor.selected?.id == pad.mark.id)
        // Moving or deleting the shape takes its mark along, so the hill never changes.
        editor.edit { $0.move([drive.id], by: Point(0, 24)) }
        #expect(d.pads.count == 1 && d.grades == base && d.pads[0].mark.a.y > pad.mark.a.y + 23)
        editor.undo()
        editor.edit { $0.delete([drive.id]) }
        #expect(d.pads.isEmpty && d.grades == base && d.idleMarks.isEmpty)
        editor.undo()
        // Dragged out of its shape, it does nothing, and says so.
        editor.edit { $0.move([pad.mark.id], by: Point(300, 0)) }
        #expect(d.idleMarks == [pad.mark.id] && d.grades == base)
        editor.selection = []; try shot("pad-2-idle")
        editor.undo()
        editor.face(d.shapes.first { $0.kind == .wall && min($0.a.y, $0.b.y) > 230 }!)
        #expect(editor.elevation!.groundSteps.count == 1)
        try shot("pad-3-wall")
        press("\u{1b}", code: 53)
        for corner in 0..<4 { editor.peek = Editor.Peek(corner: corner, allFloors: true); try shot("pad-4-corner\(corner)") }
        editor.sunTime = .morning; try shot("pad-5-sun")
        editor.sunTime = nil; editor.peek = nil

        // A garage in the basement, with a drive dug down to it.
        editor.edit { d in d.delete(Set(d.shapes.map(\.id))) }
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 288, depth: 240, thickness: 4.5)
            var drive = SketchCore.Shape(.rectangle, Point(40, 244.5), Point(248, 480))
            drive.style = .dotted
            d.add([drive, .grade(at: Point(140, 400), below: 108)])
        }
        editor.addFloor(above: false)
        editor.edit { d in
            try? d.addRoom(at: Point(0, 0), width: 288, depth: 240, thickness: 4.5)
            let south = d.shapes.filter { $0.kind == .wall && min($0.a.y, $0.b.y) > 230 }[0]
            var door = SketchCore.Shape(.door, on: south, along: 144)
            (door.span, door.height, door.swing) = (192, 84, 4)
            d.add([door])
        }
        #expect(editor.floors.count == 2 && editor.floors[1].drawing.pads.count == 1 && editor.isSunk)
        for corner in [0, 1, 2] { for ground in GroundView.allCases {
            editor.groundView = ground
            editor.peek = Editor.Peek(corner: corner, allFloors: true)
            try shot("pad-6-dug-\(corner)-\(ground)")
        } }
        editor.peek = nil
    }

    @Test func areaPictures() throws {
        typealias Shape = SketchCore.Shape
        func words(_ s: String, _ x: Double, _ y: Double, _ size: Double = 10) -> Shape {
            let m = Editor.measure(s, textSize: size)
            return Shape(text: s, at: Point(x - m.x / 2, y - m.y / 2), textSize: size, size: m)
        }
        func area(_ s: Shape, _ style: LineStyle) -> Shape { var s = s; s.style = style; return s }
        var d = Drawing(), up = Drawing()
        try d.addRoom(at: Point(0, 0), width: 264, depth: 216, thickness: 4.5)
        try d.addRoom(at: Point(268.5, 0), width: 144, depth: 132, thickness: 4.5)
        try d.addRoom(at: Point(268.5, 136.5), width: 144, depth: 79.5, thickness: 4.5)
        d.add([words("Living", 80, 70), area(Shape(.rectangle, Point(150, 110), Point(264, 216)), .dashed), words("Dining", 207, 165), words("Bedroom", 340, 66), words("Bath", 340, 176),
               area(Shape(.rectangle, Point(40, 220.5), Point(230, 300)), .dashed), words("Porch", 135, 260),
               area(Shape(polygon: [Point(290, 230), Point(410, 230), Point(410, 460), Point(560, 460), Point(560, 560), Point(290, 560)]), .dotted), words("Driveway", 350, 400, 16),
               area(Shape(.ellipse, Point(-220, 10), Point(-40, 250)), .dotted), words("Garden", -130, 130, 16)])
        try up.addRoom(at: Point(0, 0), width: 264, depth: 216, thickness: 4.5)
        up.add([words("Studio", 130, 100), area(Shape(.ellipse, Point(90, 180), Point(200, 290)), .dashed), words("Balcony", 145, 255)])
        let dir = ProcessInfo.processInfo.environment["SHOTS"]
        for corner in 0..<4 {
            var png: Data?
            let took = ContinuousClock().measure { let s = Solids.scene(of: [d], corner: corner); png = Export.standing(s, setup: Setup(.house)) }
            #expect(took < .milliseconds(1500), "\(took)")
            if let dir { try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("area-\(corner).png")) }
        }
        guard let dir else { return }
        let s = Solids.scene(of: [d, up], corner: 0)
        try Export.standing(s, setup: Setup(.house))!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("area-two.png"))
        editor.start(Setup(.house))
        editor.selectAll(); editor.deleteSelection()
        editor.edit { $0.add(d.shapes) }
        editor.zoomToFit()
        editor.selection = [d.shapes.first { $0.isArea }!.id]
        for name in ["plan", "dark"] {
            settle()
            let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("area-\(name).png"))
            editor.togglePeek()
        }
    }
}
