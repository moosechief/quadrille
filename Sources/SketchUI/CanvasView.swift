import AppKit
import SketchCore
import SwiftUI

struct Canvas: NSViewRepresentable {
    @ObservedObject var editor: Editor
    func makeNSView(context: Context) -> CanvasView { CanvasView(editor: editor) }
    func updateNSView(_ view: CanvasView, context: Context) {
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

final class CanvasView: NSView, NSTextFieldDelegate {
    private enum Drag {
        case pan(CGPoint)
        case draw(Point)
        case opening
        case part(Point)
        case move(Point, Drawing)
        case corner(Int, UUID, Point, Drawing)
        case rotate(Point, Double, Drawing)
        case marquee(CGPoint, Set<UUID>)
        case tape(Point)
    }

    let editor: Editor
    private var drag: Drag?
    private var spaceDown = false
    private(set) var textField: NSTextField?
    private var textSpot: (at: Point, size: Double, existing: UUID?)?

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        editor.focusCanvas = { [weak self] in self?.window?.makeFirstResponder(self) }
        editor.finishText = { [weak self] in self?.endText(keep: true) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        editor.canvasResized(s)
    }
    override func resetCursorRects() {
        let cursor: NSCursor = switch editor.tool {
        case _ where spaceDown: .openHand
        case .hand: .openHand
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    // MARK: Pointer

    private func location(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private func snapped(_ p: Point, start: Point? = nil, ignoring: [Point] = []) -> Point {
        editor.tool == .roof ? editor.roofSnapper.snap(p, in: Drawing(), start: start) : editor.snapper.snap(p, in: editor.drawing, start: start, ignoring: ignoring)
    }

    override func mouseMoved(with e: NSEvent) {
        guard !editor.polygon.isEmpty else { return }
        if let wall = editor.elevation { return editor.pointer = nextWallCorner(location(e), wall, straight: e.modifierFlags.contains(.shift)) }
        editor.pointer = nextCorner(e)
    }

    /// Where the next polygon corner would go.
    private func nextCorner(_ e: NSEvent) -> Point {
        let p = editor.toPaper(location(e))
        if let first = editor.polygon.first, (first - p).length <= 10 / editor.zoom { return first }
        let q = snapped(p, start: editor.polygon.last)
        guard e.modifierFlags.contains(.shift), let last = editor.polygon.last else { return q }
        return editor.snapper.straighten(q, from: last, square: false)
    }

    override func mouseDown(with e: NSEvent) {
        if textField != nil {
            endText(keep: true)
            return
        }
        window?.makeFirstResponder(self)
        if editor.typing != nil {
            editor.finishTyping()
            editor.typing = nil
        }
        draftID = UUID()
        let screen = location(e), p = editor.toPaper(screen)
        if spaceDown || editor.tool == .hand {
            drag = .pan(screen)
            NSCursor.closedHand.set()
            return
        }
        if let wall = editor.elevation { return wallDown(screen, wall, clicks: e.clickCount, straight: e.modifierFlags.contains(.shift)) }
        switch editor.tool {
        case .select: press(screen, p, e)
        case .hand: break
        case .tape:
            let start = editor.tapeSnapper.snap(p, in: editor.drawing)
            editor.selection = []
            editor.tape = nil
            drag = .tape(start)
        case .wall, .line, .rectangle, .ellipse, .stairs, .roof:
            editor.selection = []
            drag = .draw(snapped(p))
        case .door, .window:
            editor.selection = []
            drag = .opening
            placeOpening(p)
        case .resistor, .capacitor, .diode, .battery, .toggle, .ground:
            editor.selection = []
            let pin = snapped(p)
            drag = .part(pin)
            place(at: pin, toward: pin)
        case .grade: editor.addGrade(at: snapped(p))
        case .polygon:
            editor.selection = []
            let c = nextCorner(e)
            if editor.polygon.count > 2, e.clickCount > 1 || c == editor.polygon[0] { return editor.finishPolygon() }
            if editor.polygon.last != c { editor.polygon.append(c) }
            editor.pointer = c
        case .text:
            editor.selection = []
            beginText(at: p)
        }
    }

    private func press(_ screen: CGPoint, _ p: Point, _ e: NSEvent) {
        if let h = rotateHandle(), (h.at - screen).length <= 10 {
            drag = .rotate(h.center, atan2(p.y - h.center.y, p.x - h.center.x), editor.drawing)
            return
        }
        if let s = editor.selected, !s.locked,
           let i = s.handles.firstIndex(where: { (editor.toScreen($0) - screen).length <= 9 }) {
            drag = .corner(i, s.id, s.handles[i], editor.drawing)
            return
        }
        let extending = e.modifierFlags.contains(.shift)
        guard let hit = editor.drawing.hit(p, slop: 4 / editor.zoom, areas: editor.setup.hasWalls) else {
            if !extending { editor.selection = [] }
            if e.clickCount > 1, editor.faceSlope(at: p) { return }
            drag = .marquee(screen, editor.selection)
            return
        }
        if e.clickCount > 1 {
            // Double-click: edit words, or reach one shape inside a group.
            editor.selection = [hit.id]
            if hit.kind == .text && !hit.locked { beginText(at: hit.a, size: hit.textSize, existing: hit) }
            if hit.kind == .wall || hit.isOpening || hit.kind == .roof || hit.kind == .skylight { editor.face(hit, near: p) }
            if hit.kind == .loft { editor.faceSlope(at: p) }
            return
        }
        editor.pick(hit.id, extending: extending)
        if hit.kind == .loft {
            // Its ends can be pulled from anywhere along them. The rest doesn't move, so a drag there selects.
            if !extending, !hit.locked, let i = hit.loftEnds.firstIndex(where: { p.distance(toSegment: $0.0, $0.1) <= 9 / editor.zoom }) {
                drag = .corner(i, hit.id, hit.handles[i], editor.drawing)
            } else { drag = .marquee(screen, []) }
            return
        }
        // A railing and the edge it stands on move together, whichever is dragged.
        if !extending, !hit.locked, editor.selection == [hit.id] {
            for s in editor.drawing.shapes where s.kind == .loft && !s.locked {
                let open = Solids.openEnds(editor.floors.map(\.drawing), floor: editor.floor, of: s)
                if let i = [0, 1].first(where: { open[$0] && editor.drawing.railings(of: s, end: $0).contains(hit.id) }) {
                    drag = .corner(i, s.id, s.handles[i], editor.drawing)
                    return
                }
            }
        }
        drag = .move(p, editor.drawing)
    }

    /// Puts the current circuit part's first pin at `pin`. Dragging away from it picks which way the part points.
    private func place(at pin: Point, toward p: Point) {
        guard let part = editor.tool.part else { return }
        let d = p - pin, isometric = editor.snapper.isometric
        // Quarter turns, or along the lines of isometric paper.
        let step = isometric ? Double.pi / 3 : .pi / 2, first = isometric ? Double.pi / 6 : 0
        let angle = d.length * editor.zoom < 12 ? (part == .ground ? part.restingAngle : first) : ((atan2(d.y, d.x) - first) / step).rounded() * step + first
        var new = part.shapes(at: pin, angle: angle, square: editor.setup.square)
        // Same pieces as before the pointer moved, so their pencil lines hold still.
        if new.count == editor.placing.count {
            for i in new.indices { (new[i].id, new[i].group) = (editor.placing[i].id, editor.placing[i].group) }
        }
        editor.placing = new
    }

    /// One identity for a whole drag. The hand-drawn wobble comes from it, so a new one each move would make the line squirm.
    private(set) var draftID = UUID()
    var wallDrag: WallDrag?

    private func placeOpening(_ p: Point) {
        guard let kind = editor.tool.shape,
              let wall = editor.drawing.shapes.last(where: { $0.kind == .wall && $0.contains(p, slop: 12 / editor.zoom) }) else {
            // With no wall there, a window goes in the roof overhead.
            var sky = editor.tool == .window && editor.setup.hasWalls ? Solids.skylight(editor.floors.map(\.drawing), floor: editor.floor, at: p, grid: editor.grid.snap) : nil
            sky?.id = draftID
            editor.draft = sky
            return
        }
        let g = editor.grid.snap, t = (p - wall.a).dot(wall.b - wall.a) / wall.length
        var s = Shape(kind, on: wall, along: (t / g).rounded() * g)
        s.id = draftID
        s.settled = wall.settled
        // Try it in a scratch copy, which fits it to the wall.
        var trial = editor.drawing
        trial.add([s])
        editor.draft = trial[s.id]
    }

    override func mouseDragged(with e: NSEvent) {
        let screen = location(e), p = editor.toPaper(screen), snapper = editor.snapper
        let shift = e.modifierFlags.contains(.shift)
        if wallDrag != nil {
            if let wall = editor.elevation { wallDragged(screen, wall) }
            return
        }
        switch drag {
        case .pan(let last):
            editor.origin = editor.origin - Point((screen.x - last.x) / editor.zoom, (screen.y - last.y) / editor.zoom)
            drag = .pan(screen)
        case .draw(let start):
            guard let kind = editor.tool.shape else { return }
            var end = snapped(p, start: start)
            if shift { end = snapper.straighten(end, from: start, square: kind != .wall && kind != .line) }
            var shape = Shape(kind, start, end)
            if kind == .rectangle && snapper.isometric { shape = Shape(polygon: Iso.box(from: start, to: end)) }
            if kind == .wall { shape.thickness = editor.setup.wallThickness }
            if shape.hasStyle { shape.style = editor.lineStyle }
            if kind == .line { shape.heads = editor.lineHeads }
            if kind == .stairs {
                // Up is the way the pointer went, along the longer side.
                let d = end - start
                shape.height = Shape.usualRise
                shape.up = abs(d.x) > abs(d.y) ? (d.x > 0 ? .east : .west) : (d.y > 0 ? .south : .north)
            }
            if kind == .roof { shape = .roof(.gable, start, end) }
            shape.id = draftID
            editor.draft = shape
        case .opening: placeOpening(p)
        case .part(let pin): place(at: pin, toward: p)
        case .tape(let start):
            let s = editor.tapeSnapper
            var end = s.snap(p, in: editor.drawing, start: start)
            if shift { end = s.straighten(end, from: start, square: false) }
            editor.tape = (start, end)
        case .move(let start, let before):
            let detached = e.modifierFlags.contains(.option)
            var next = before
            if editor.movable.count == 1, let s = before[editor.movable.first!], s.kind == .skylight {
                // It stays on the roof, whichever slope that takes it to.
                if let there = editor.moved(s, by: p - start) { next.update([s.id]) { $0 = there } } else { next = editor.drawing }
                editor.drawing = next
                return
            }
            // Roofs moved by themselves catch on wall faces.
            let roofs = before.shapes.filter { editor.movable.contains($0.id) }
            var alone = Drawing()
            alone.shapes = roofs
            let by = roofs.allSatisfy { $0.kind == .roof } ? editor.roofSnapper.move(editor.movable, by: p - start, in: alone, stays: true) : snapper.move(editor.movable, by: p - start, in: before)
            next.move(editor.movable, by: by, detached: detached)
            editor.drawing = editor.fitted(next, from: before)
        case .corner(let i, let id, let old, let before):
            var next = before
            next.moveCorner(i, of: id, to: before[id]?.kind == .roof ? editor.roofSnapper.snap(p, in: Drawing(), start: old) : (before[id]?.kind == .loft ? editor.plainSnapper : snapper).snap(p, in: loftless(before, id), start: old, ignoring: [old]))
            next = editor.fitted(next, from: before)
            if next[id]?.isDrawable == true { editor.drawing = next }
        case .rotate(let c, let from, let before):
            var turn = atan2(p.y - c.y, p.x - c.x) - from
            // Whole degrees, or 15° steps with Shift, counted from level for a single box.
            let base = editor.selected.map { before[$0.id]?.rotation ?? 0 } ?? 0, step = (shift ? 15.0 : 1.0) * .pi / 180
            turn = ((turn + base) / step).rounded() * step - base
            var next = before
            next.rotate(editor.movable, by: turn, around: c)
            editor.drawing = editor.fitted(next, from: before)
        case .marquee(let start, let kept):
            let box = CGRect(x: min(start.x, screen.x), y: min(start.y, screen.y), width: abs(screen.x - start.x), height: abs(screen.y - start.y))
            guard editor.marquee != nil || max(box.width, box.height) > 3 else { return }
            editor.marquee = box
            let inside = editor.drawing.shapes.filter { $0.corners.allSatisfy { box.contains(editor.toScreen($0)) } }
            editor.selection = editor.drawing.withGroups(kept.union(inside.map(\.id)))
        case nil: break
        }
    }

    /// What the edge of a loft can catch on: everything but its own railing. Other shapes catch on it all.
    private func loftless(_ d: Drawing, _ id: UUID) -> Drawing {
        guard let s = d[id], s.kind == .loft else { return d }
        var d = d
        let rails = d.railings(of: s, end: 0).union(d.railings(of: s, end: 1))
        d.shapes.removeAll { rails.contains($0.id) }
        return d
    }

    override func mouseUp(with e: NSEvent) {
        if wallDrag != nil {
            wallUp()
            window?.invalidateCursorRects(for: self)
            return
        }
        switch drag {
        case .draw, .opening:
            // A click is enough for stairs of the usual size.
            if case .draw(let start) = drag, editor.tool == .stairs, editor.draft.map({ max($0.width, $0.depth) * editor.zoom < 8 }) ?? true { editor.draft = .stairs(at: start, up: .north) }
            if case .draw = drag, editor.tool == .roof, editor.draft.map({ min($0.width, $0.depth) * editor.zoom < 8 }) ?? true {
                editor.draft = nil
                editor.addRoof(at: editor.toPaper(location(e)))
                break
            }
            if let s = editor.draft, s.isDrawable {
                var s = s
                if editor.isRailing(s) { s.height = 36 }
                editor.edit { $0.add([s]) }
                editor.selection = [s.id]
                // Walls and lines usually come in runs, so their tools stay on.
                if !s.isLinear { editor.tool = .select }
            } else if editor.tool.shape == .door || editor.tool.shape == .window {
                NSSound.beep()
            }
            editor.draft = nil
        case .part:
            let new = editor.placing
            editor.placing = []
            editor.edit { $0.add(new) }
            editor.selection = Set(new.map(\.id))
            editor.tool = .select
        case .move(_, let before), .corner(_, _, _, let before), .rotate(_, _, let before): editor.commit(from: before)
        case .marquee: editor.marquee = nil
        case .pan, .tape, nil: break
        }
        drag = nil
        window?.invalidateCursorRects(for: self)
    }

    override func scrollWheel(with e: NSEvent) {
        endText(keep: true)
        if e.modifierFlags.contains(.command) {
            editor.zoom(by: exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1)), at: location(e))
        } else {
            let k = (e.hasPreciseScrollingDeltas ? 1.0 : 12.0) / editor.zoom
            editor.origin = editor.origin - Point(e.scrollingDeltaX * k, e.scrollingDeltaY * k)
        }
    }

    override func magnify(with e: NSEvent) {
        endText(keep: true)
        editor.zoom(by: 1 + e.magnification, at: location(e))
    }

    // MARK: Words

    func beginText(at p: Point, size: Double? = nil, existing: Shape? = nil) {
        let size = size ?? 18 / editor.zoom, at = editor.toScreen(p)
        let field = NSTextField(string: existing?.text ?? "")
        field.font = Editor.font(max(11, size * editor.zoom))
        field.placeholderString = "Type, then Return"
        field.isBordered = false
        field.focusRingType = .none
        field.backgroundColor = .textBackgroundColor
        field.delegate = self
        field.sizeToFit()
        field.frame = CGRect(x: at.x - 2, y: at.y, width: max(320, field.frame.width + 80), height: field.frame.height)
        addSubview(field)
        (textField, textSpot) = (field, (p, size, existing?.id))
        window?.makeFirstResponder(field)
    }

    func endText(keep: Bool) {
        guard let field = textField, let spot = textSpot else { return }
        let words = field.stringValue
        (textField, textSpot) = (nil, nil)
        window?.makeFirstResponder(self)
        field.removeFromSuperview()
        if keep { editor.setText(words, at: spot.at, textSize: spot.size, existing: spot.existing) } else { editor.tool = .select }
    }

    func controlTextDidEndEditing(_ n: Notification) { endText(keep: true) }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        guard s == #selector(NSResponder.cancelOperation(_:)) else { return false }
        endText(keep: false)
        return true
    }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        guard drag == nil, wallDrag == nil, let keys = e.characters, e.modifierFlags.isDisjoint(with: [.command, .control]) else { return }
        let isReturn = [36, 76].contains(e.keyCode), isEscape = e.keyCode == 53, isDelete = [51, 117].contains(e.keyCode)
        if let chosen = editor.choosing {
            if isReturn { editor.start(chosen) }
            if isEscape { editor.start(Setup(.blank)) }
            return
        }
        if editor.peek != nil {
            if isEscape { editor.peek = nil }
            if e.keyCode == 123 { editor.peek!.corner += 3 }
            if e.keyCode == 124 { editor.peek!.corner += 1 }
            return
        }
        if !editor.polygon.isEmpty {
            if isReturn { return editor.finishPolygon() }
            if isEscape { editor.polygon = []; return }
            if isDelete { editor.polygon.removeLast(); return }
        }
        switch e.keyCode {
        case _ where isReturn: editor.finishTyping()
        case 48: editor.finishTyping(moveToNext: true)
        case _ where isEscape:
            if editor.typing != nil { editor.typing = nil }
            else if editor.facing != nil { if editor.tool == .select { editor.stopFacing() } else { editor.tool = .select } }
            else { editor.selection = []; editor.tape = nil; editor.tool = .select }
        case _ where isDelete:
            if editor.typing == nil { editor.deleteSelection() }
            else if editor.typing!.text.isEmpty { editor.typing = nil }
            else { editor.typing!.text.removeLast() }
        // With nothing selected, on to the next wall.
        case 123, 124:
            let way = e.keyCode == 124 ? 1 : -1
            if editor.facing != nil && editor.selection.isEmpty { editor.turn(way) } else { editor.nudge(Double(way), 0) }
        case 125: editor.nudge(0, 1)
        case 126: editor.nudge(0, -1)
        default:
            if editor.type(keys) { return }
            if keys == " " {
                spaceDown = true
                window?.invalidateCursorRects(for: self)
            } else if keys.lowercased() == "s" {
                editor.toggleSettled()
            } else if keys.lowercased() == "i" {
                editor.toggleLabels()
            } else if let t = editor.tools.first(where: { $0.key(in: editor.setup.project) == keys.uppercased() }) {
                editor.tool = t
            }
        }
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49, spaceDown {
            spaceDown = false
            window?.invalidateCursorRects(for: self)
        }
    }

    override func resignFirstResponder() -> Bool {
        spaceDown = false
        return super.resignFirstResponder()
    }

    // MARK: Clipboard

    private static let clipboard = NSPasteboard.PasteboardType("local.quadrille.shapes")
    private struct Clip: Codable { var floor: UUID; var shapes: [Shape] }

    @objc func copy(_ sender: Any?) {
        if editor.peek != nil { return Export.copyPicture(of: editor) }
        let ids = editor.selection
        guard !ids.isEmpty, let data = try? JSONEncoder().encode(Clip(floor: editor.floors[editor.floor].id, shapes: editor.drawing.shapes.filter {
            ids.contains($0.id) || $0.host.map(ids.contains) ?? false
        })) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: Self.clipboard)
    }

    @objc func cut(_ sender: Any?) {
        guard !editor.selection.isEmpty, editor.peek == nil else { return }
        copy(sender)
        editor.deleteSelection()
    }

    /// Pasting on another floor lands in exactly the same spot, so walls stack.
    @objc func paste(_ sender: Any?) {
        guard editor.isDrawing, editor.facing == nil, let data = NSPasteboard.general.data(forType: Self.clipboard),
              let clip = try? JSONDecoder().decode(Clip.self, from: data) else { return }
        let step = clip.floor == editor.floors[editor.floor].id ? editor.grid.step * 2 : 0
        editor.insert(clip.shapes, offset: Point(step, step))
    }

    override func selectAll(_ sender: Any?) { if editor.isDrawing { editor.selectAll() } }

    // MARK: Drawing

    private var r: Renderer { editor.renderer }
    private let accent = NSColor.controlAccentColor

    override func draw(_ dirty: NSRect) {
        let r = r
        r.paperColor.setFill()
        bounds.fill()
        if let wall = editor.elevation { return drawWall(wall) }
        r.drawPaper()

        if let below = editor.floorBelow { r.drawFaint(below) }

        var shown = editor.drawing, active = editor.selection
        if let d = editor.draft {
            shown.shapes.append(d)
            active.insert(d.id)
        }
        shown.shapes += editor.placing
        active.formUnion(editor.placing.map(\.id))
        if let id = textSpot?.existing { shown.shapes.removeAll { $0.id == id } }
        r.draw(shown, active: active)
        if !editor.skylightsAbove.shapes.isEmpty { r.drawFaint(editor.skylightsAbove) }
        r.drawHeadroom(editor.headroom)
        r.drawDimensions(shown, except: (editor.draft ?? editor.selected)?.id)
        drawPolygonInProgress()

        if let box = editor.marquee {
            accent.withAlphaComponent(0.1).setFill(); box.fill()
            accent.setStroke(); NSBezierPath(rect: box.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
        if textField == nil {
            if editor.draft == nil { drawHandles() }
            if let s = editor.draft ?? editor.selected { r.drawSizes(s, in: shown, typing: editor.typing) }
        }
        if let t = editor.tape { r.drawTape(t.from, t.to) }
    }

    func drawPolygonInProgress() {
        guard !editor.polygon.isEmpty else { return }
        let p = (editor.polygon + [editor.pointer]).map(editor.toScreen)
        accent.setStroke()
        let path = r.polygon(p, closed: false)
        path.lineWidth = 1.5
        path.stroke()
        for c in p.dropLast() { r.dot(c) }
        let last = editor.polygon.last!, l = (editor.pointer - last).length
        if l > 0 {
            let m = editor.toScreen((editor.pointer + last) * 0.5)
            r.label(editor.units.format(l), at: CGPoint(x: m.x, y: m.y - 16), beside: false, typing: false)
        }
    }

    // MARK: Handles and sizes

    /// A round handle above the selection. Lines and walls turn by dragging an end instead.
    func rotateHandle() -> (at: CGPoint, stem: CGPoint, center: Point)? {
        guard editor.tool == .select, !editor.movable.isEmpty, let (lo, hi) = editor.drawing.bounds(of: editor.movable) else { return nil }
        if let s = editor.selected {
            if s.isLinear || s.isOpening || s.kind == .loft || s.kind == .grade || s.kind == .skylight { return nil }
            if s.isBox {
                let top = editor.toScreen((s.corners[0] + s.corners[1]) * 0.5)
                return (CGPoint(x: top.x + sin(s.rotation) * 42, y: top.y - cos(s.rotation) * 42), top, s.center)
            }
        } else if editor.selectedShapes.allSatisfy(\.isOpening) { return nil }
        let top = editor.toScreen(Point((lo.x + hi.x) / 2, lo.y))
        return (CGPoint(x: top.x, y: top.y - 42), top, (lo + hi) * 0.5)
    }

    private func drawHandles() {
        if let h = rotateHandle() {
            accent.setStroke()
            r.polygon([h.stem, h.at], closed: false).stroke()
            r.dot(h.at)
        }
        if let s = editor.selected, !s.locked { s.handles.map(editor.toScreen).forEach(r.dot) }
    }
}

func - (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x - r.x, y: l.y - r.y) }
private extension CGPoint { var length: Double { hypot(x, y) } }
