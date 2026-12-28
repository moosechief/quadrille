import SketchCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var editor: Editor

    var body: some View {
        Canvas(editor: editor)
            .overlay(alignment: .top) {
                HStack(spacing: 8) {
                    toolbar
                    if editor.facing != nil { WallBar(editor: editor) }
                }.padding(12)
            }
            .overlay(alignment: .topLeading) {
                if !editor.selection.isEmpty && editor.draft == nil {
                    SelectionPanel(editor: editor).padding(12).padding(.top, 52)
                } else if editor.facing == nil, [.line, .rectangle, .ellipse, .polygon].contains(editor.tool) {
                    LineOptions(editor: editor, heads: editor.tool == .line).padding(6).panel().padding(12).padding(.top, 52)
                }
            }
            .overlay(alignment: .bottomLeading) { paperBar.padding(12) }
            .overlay(alignment: .bottomTrailing) {
                if editor.facing == nil, editor.setup.hasWalls || editor.floors.count > 1 { FloorList(editor: editor).padding(12) }
            }
            .overlay(alignment: .bottom) {
                if editor.facing != nil, editor.tool == .polygon {
                    Text("Click each corner of the window. Click the first one again to finish.").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 8).panel().padding(12)
                }
            }
            .overlay {
                if let hint {
                    Text(hint).font(.title3).foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
            .overlay {
                if editor.peek != nil { ThreeQuarterView(editor: editor) }
            }
            .overlay {
                if let chosen = editor.choosing { StartScreen(editor: editor, chosen: chosen) }
            }
            .frame(minWidth: 760, minHeight: 520)
    }

    private var hint: String? {
        guard editor.drawing.shapes.isEmpty, editor.floorBelow?.shapes.isEmpty ?? true, editor.draft == nil, editor.placing.isEmpty, editor.polygon.isEmpty, editor.choosing == nil else { return nil }
        let name = editor.tool.name(in: editor.setup.project)
        switch editor.tool {
        case .line where editor.setup.project == .circuit: return "Drag to draw a wire, or pick a part above."
        case .resistor, .capacitor, .diode, .battery, .toggle, .ground: return "Click to place a \(name). Drag to choose which way it points."
        case .wall, .line: return "Drag to draw a \(editor.tool.rawValue). Then type its size, like \(example), and press Return."
        case .stairs: return "Click for stairs of the usual size, or drag from the bottom step to the top one."
        case .roof: return "Draw some walls first. Then click inside them to put a roof on."
        case .grade: return "Click a spot outside the house. Then type how far the ground there is below the main floor, like 4'. Inside a dotted shape, it levels just that shape."
        case .rectangle, .ellipse: return "Drag to draw. Then type its width, press Tab, and type its depth."
        case .polygon: return "Click each corner. Click the first one again to finish."
        case .text: return nil
        case .tape: return "Drag between two points to measure."
        case .door, .window: return "Draw a wall first, then click it to add a \(editor.tool.rawValue)."
        case .select, .hand: return "Pick a tool above to start drawing."
        }
    }

    private var example: String {
        switch (editor.tool == .wall, editor.units) {
        case (true, .imperial): "12' 6\""
        case (false, .imperial): "3 5/16\""
        case (true, .metric): "3.8 m"
        case (false, .metric): "40 mm"
        case (_, .decimal): "0.75"
        }
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            ForEach(editor.tools, id: \.self) { t in
                let name = editor.facing != nil && t == .polygon ? "Odd-Shaped Window" : t.name(in: editor.setup.project).capitalized, key = t.key(in: editor.setup.project)
                Button {
                    editor.finishText()
                    editor.tool = t
                    editor.focusCanvas()
                } label: {
                    HStack(alignment: .bottom, spacing: 2) {
                        if t == .wall {
                            Rectangle().strokeBorder(lineWidth: 1.5).frame(width: 19, height: 6)
                                .rotationEffect(.degrees(-45)).frame(width: 17, height: 17)
                        } else if let part = t.part {
                            PartIcon(part: part).stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 22, height: 17)
                        } else {
                            Image(systemName: t.symbol).font(.system(size: 15))
                        }
                        Text(key).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    .frame(width: 40, height: 32)
                    .background(editor.tool == t ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(name) (\(key))")
                .accessibilityLabel(name)
            }
        }
        .padding(4).panel()
    }

    private var paperBar: some View {
        HStack(spacing: 10) {
            Button { editor.zoomCentered(by: 1 / 1.25) } label: { Image(systemName: "minus") }.accessibilityLabel("Zoom out")
            Button { editor.zoomToFit() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                .help("Fit the whole drawing").accessibilityLabel("Fit the whole drawing")
            Button { editor.zoomCentered(by: 1.25) } label: { Image(systemName: "plus") }.accessibilityLabel("Zoom in")
            Divider().frame(height: 16)
            Menu("1 \(editor.setup.paper == .isometric ? "space" : "square") = \(editor.units.format(editor.grid.step))") {
                Picker("Paper", selection: $editor.setup.paper) { ForEach(Paper.allCases, id: \.self) { Text($0.title) } }
                    .pickerStyle(.inline)
                Picker("Units", selection: $editor.setup.units) { ForEach(UnitSystem.allCases, id: \.self) { Text($0.name) } }
                    .pickerStyle(.inline)
                Picker("Lines", selection: $editor.setup.look) { ForEach(Look.allCases, id: \.self) { Text($0.title) } }
                    .pickerStyle(.inline)
                Divider()
                Toggle("Show All Sizes", isOn: $editor.setup.showSizes)
            }
            .menuStyle(.borderlessButton).fixedSize()
            Divider().frame(height: 16)
            Button { editor.togglePeek() } label: { Label("3/4", systemImage: "cube") }
                .help("See it standing up (⌘3)").accessibilityLabel("3/4 view")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8).panel()
    }
}

/// The part's own lines, small.
private struct PartIcon: SwiftUI.Shape {
    let part: Part

    func path(in box: CGRect) -> Path {
        var path = Path()
        for stroke in part.strokes {
            // Ground hangs down; the rest lie flat, four squares wide.
            path.addLines(stroke.map { p in
                part == .ground ? CGPoint(x: box.midX - p.y * 9, y: box.minY + 2 + p.x * 8)
                    : CGPoint(x: box.minX + p.x * box.width / 4, y: box.midY + p.y * 8)
            })
        }
        return path
    }
}

/// Which wall is in view, and the way to the next one.
private struct WallBar: View {
    @ObservedObject var editor: Editor

    var body: some View {
        HStack(spacing: 14) {
            Button { editor.turn(-1); editor.focusCanvas() } label: { Image(systemName: "chevron.left") }.help("Previous wall (←)").accessibilityLabel("Previous wall")
            Text(editor.elevation?.title ?? "").lineLimit(1).frame(minWidth: 110)
            Button { editor.turn(1); editor.focusCanvas() } label: { Image(systemName: "chevron.right") }.help("Next wall (→)").accessibilityLabel("Next wall")
            Divider().frame(height: 16)
            Button("Other Side") { editor.turnAround(); editor.focusCanvas() }.help("See this from its other side")
            Divider().frame(height: 16)
            Button("Done") { editor.stopFacing(); editor.focusCanvas() }.help("Back to the plan (Esc)")
        }
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 12).panel()
    }
}

/// Top floor first, like a cutaway of the house.
private struct FloorList: View {
    @ObservedObject var editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(editor.floors.enumerated().reversed()), id: \.element.id) { i, f in
                Button { editor.go(to: i); editor.focusCanvas() } label: {
                    Text(f.name).lineLimit(1).frame(width: 96, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(i == editor.floor ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(i == editor.floor ? .isSelected : [])
                .contextMenu {
                    Button("Rename…") { rename(i) }
                    Button("Delete \(f.name)") { editor.deleteFloor(i) }.disabled(editor.floors.count < 2)
                }
            }
            Divider().frame(width: 112)
            Menu("Add Floor") {
                Button("Above") { editor.addFloor(above: true) }
                Button("Below") { editor.addFloor(above: false) }
                Divider()
                Button("Rename \(editor.floors[editor.floor].name)…") { rename(editor.floor) }
                Button("Delete \(editor.floors[editor.floor].name)") { editor.deleteFloor(editor.floor) }.disabled(editor.floors.count < 2)
            }
            .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 8).padding(.vertical, 3)
        }
        .buttonStyle(.plain).padding(6).panel()
    }

    private func rename(_ i: Int) {
        let alert = NSAlert(), field = NSTextField(string: editor.floors[i].name)
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        alert.messageText = "Rename floor"
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { editor.rename(floor: i, to: field.stringValue) }
    }
}

/// Solid, dashed or dotted, and arrowheads, for the selection or for what is drawn next.
private struct LineOptions: View {
    @ObservedObject var editor: Editor
    let heads: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LineStyle.allCases, id: \.self) { style in
                let on = editor.shownStyle == style
                Button { editor.setStyle(style); editor.focusCanvas() } label: {
                    Path { $0.move(to: CGPoint(x: 6, y: 13)); $0.addLine(to: CGPoint(x: 38, y: 13)) }
                        .stroke(style: StrokeStyle(lineWidth: style == .dotted ? 3 : 2, lineCap: .round, dash: (Renderer.dash(style) ?? []).map { $0 * 0.8 }))
                        .frame(width: 44, height: 26)
                        .background(on ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(meaning(style))
                .accessibilityLabel("\(style.rawValue.capitalized) line").accessibilityAddTraits(on ? .isSelected : [])
            }
            if heads {
                Divider().frame(height: 18)
                head(2, "arrow.left", "Arrowhead where the line starts")
                head(1, "arrow.right", "Arrowhead where the line ends")
            }
        }
    }

    /// In a house, closed shapes with a broken outline mean something.
    private func meaning(_ style: LineStyle) -> String {
        if !heads, editor.setup.hasWalls {
            if style == .dashed { return "Dashed: an area of floor, such as a porch or dining corner" }
            if style == .dotted { return "Dotted: landscape, such as a garden or driveway" }
        }
        return "\(style.rawValue.capitalized) line"
    }

    private func head(_ bit: Int, _ symbol: String, _ help: String) -> some View {
        let on = editor.shownHeads & bit != 0
        // Turned the way the selected line runs, so it is plain which end is which.
        let run = editor.selected.map { $0.b - $0.a } ?? Point(1, 0)
        return Button { editor.toggleHead(bit); editor.focusCanvas() } label: {
            Image(systemName: symbol).rotationEffect(.radians(atan2(run.y, run.x)))
                .frame(width: 26, height: 26)
                .background(on ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Settings for the selected roofs. A house with wings has several, usually set together.
private struct RoofOptions: View {
    @ObservedObject var editor: Editor
    let roofs: [SketchCore.Shape]

    private func change(_ body: @escaping (inout SketchCore.Shape) -> Void) {
        editor.edit { $0.update(Set(roofs.map(\.id)), body) }
        editor.focusCanvas()
    }

    var body: some View {
        let r = roofs[0], one = roofs.count == 1, units = editor.units
        let same = roofs.allSatisfy { $0.roof == r.roof }, level = roofs.allSatisfy { abs($0.pitch - r.pitch) < 1e-6 }, flat = roofs.contains { $0.roof == .flat }
        // An A-frame's slope is easier to picture in degrees.
        let degrees = r.roof == .aFrame || units == .metric
        VStack(alignment: .leading, spacing: 8) {
            Picker("Shape", selection: Binding(get: { same ? r.roof : nil }, set: { new in if let new { change { $0.setRoof(new) } } })) {
                if !same { Text("Mixed").tag(RoofStyle?.none) }
                ForEach(RoofStyle.allCases, id: \.self) { Text($0.name).tag(RoofStyle?.some($0)) }
            }
            if !flat {
                EntryField("Slope", level ? units.formatSlope(r.pitch, degrees: degrees) : "", prompt: level ? "" : "Mixed", parse: { text in
                    units.parseSlope(text, degrees: degrees).flatMap { v in roofs.allSatisfy { $0.roof.pitches.contains(v) } ? v : nil }
                }, editor) { v in change { $0.pitch = v } }
            }
            if one, r.roof == .aFrame {
                EntryField("Peak", units.format(r.roofRise), parse: { text in
                    units.parse(text).flatMap { r.roof.pitches.contains($0 * r.pitch / r.roofRise) ? $0 : nil }
                }, editor) { v in change { $0.pitch *= v / r.roofRise } }
            }
            EntryField("Overhang", roofs.allSatisfy { $0.overhang == r.overhang } ? units.format(r.overhang) : "", parse: { text in
                Double(text.trimmingCharacters(in: CharacterSet(charactersIn: " '\"cm"))) == 0 ? 0 : units.parse(text).flatMap { $0 <= 120 ? $0 : nil }
            }, editor) { v in change { $0.overhang = v } }
            if !flat {
                Button(roofs.contains { $0.roof == .shed } ? "Turn Slope" : roofs.count > 1 ? "Turn Ridges" : "Turn Ridge") {
                    // A shed roof can climb any of four ways. For the rest, two are the same.
                    change { $0.up = $0.up == .north ? .east : $0.up == .east ? ($0.roof == .shed ? .south : .north) : $0.up == .south ? .west : .north }
                }.controlSize(.small)
            }
            if one, let note = note(r) { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func note(_ r: SketchCore.Shape) -> String? {
        if r.roof == .aFrame { return "The peak is measured inside, from this floor." }
        if editor.isBuiltOver(r) { return "There are rooms above this roof. Only an A-frame goes over them; put other roofs on the top floor." }
        return r.roof == .flat ? nil : "Rises \(editor.units.format(r.roofRise)) above the walls."
    }
}

/// Appears only while something is selected.
private struct SelectionPanel: View {
    @ObservedObject var editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let roofs = editor.selectedShapes.filter { $0.kind == .roof && !$0.locked }
            if let s = editor.selected {
                if s.locked { Text("Locked").foregroundStyle(.secondary) } else { sizes(s).id(s.id) }
            } else {
                Text("\(editor.selection.count) shapes").foregroundStyle(.secondary)
            }
            if !roofs.isEmpty { RoofOptions(editor: editor, roofs: roofs) }
            if editor.selectedShapes.contains(where: \.hasStyle), !editor.movable.isEmpty {
                LineOptions(editor: editor, heads: editor.selectedShapes.contains { $0.kind == .line })
            }
            if editor.facing == nil, let s = editor.selected, s.kind == .wall || s.isOpening || s.kind == .roof || s.kind == .skylight {
                let isRoof = s.kind == .roof || s.kind == .skylight
                Button(s.kind == .wall ? "Face This Wall" : s.isOpening ? "Face Its Wall" : s.kind == .roof ? "Face This Roof" : "Face Its Slope") { editor.face(s); editor.focusCanvas() }.controlSize(.small)
                    .help(isRoof ? "See the slope straight on, to place skylights (or double-click it)" : "See the wall straight on, to place doors and windows (or double-click it)")
            }
            if editor.facing != nil, let s = editor.selected, s.kind == .window, !s.locked {
                HStack {
                    Button("Fill to Roof") { editor.fill(wide: false); editor.focusCanvas() }.help("Carry this window straight up to the roof, with an even border")
                    Button("Fill Wall") { editor.fill(wide: true); editor.focusCanvas() }.help("Carry it out to the sides as well, up to the slopes or the next door or window")
                }.controlSize(.small)
            }
            actions
        }
        .frame(width: 196).padding(12).panel()
    }

    @ViewBuilder private func sizes(_ s: SketchCore.Shape) -> some View {
        if s.isLinear { length("Length", s.length, .length) }
        if let inside = editor.drawing.insideLength(of: s) {
            EntryField("Inside", editor.units.format(inside), parse: editor.units.parse, editor) { editor.setInside(to: $0) }
        }
        if s.kind == .wall { length("Thickness", s.thickness, .thickness) }
        if s.kind == .loft {
            length("Depth", s.loftLength, s.ridgeIsLevel ? .width : .depth)
            Text("Drag either end to pull this floor back into a loft. It is \(editor.units.format(s.ridgeIsLevel ? s.depth : s.width)) wide between the slopes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if s.kind == .skylight {
            length("Width", s.span, .width)
            length("Length", s.height, .height)
            EntryField("Up Slope", editor.units.format(s.lift), parse: heightOrZero, editor) { v in editor.edit { $0.update([s.id]) { $0.lift = v } } }
            Text("Measured along the slope, from where it starts.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if s.isBox || s.kind == .polygon || s.isOpening { length("Width", s.width, .width) }
        if s.kind != .loft && s.kind != .skylight, s.isBox || s.kind == .polygon { length("Depth", s.depth, .depth) }
        if s.kind != .text && s.kind != .roof && s.kind != .loft && s.kind != .grade && s.kind != .skylight && !editor.isArea(s) {
            EntryField(s.kind == .stairs ? "Climb" : "Height", editor.units.format(s.height), parse: heightOrZero, editor) { v in
                editor.edit { $0.update([s.id]) { $0.height = v } }
            }
        }
        if s.kind == .grade {
            EntryField("Below", editor.units.formatSigned(s.lift), parse: editor.units.parseSigned, editor) { editor.set(.drop, to: $0) }
            Text(groundNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if let over = Solids.ground(over: s, editor.floors.map(\.drawing), main: editor.floors.main, floor: editor.floor) {
            Text(over >= s.height ? "This \(s.kind.rawValue) is under the ground." : "The ground outside is \(editor.units.format(over)) above the bottom of this \(s.kind.rawValue).")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        if editor.isArea(s) {
            Text("\(editor.units.formatArea(s.size)) of \(s.style == .dashed ? "floor, level with this one" : "ground"). Write inside it to name it.\(s.style == .dotted ? " Put a ground mark inside it to make it level." : "")")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if s.kind == .window {
            EntryField("Sill", editor.units.format(s.lift), parse: heightOrZero, editor) { v in
                editor.edit { $0.update([s.id]) { $0.lift = v } }
            }
        }
        if s.isBox, s.kind != .loft, s.kind != .skylight {
            EntryField("Angle", String(format: "%g°", (s.rotation * 1800 / .pi).rounded() / 10), prompt: "0°",
                       parse: { Double($0.replacingOccurrences(of: "°", with: "").trimmingCharacters(in: .whitespaces)) }, editor) { degrees in
                editor.edit { $0.rotate([s.id], by: degrees * .pi / 180 - s.rotation, around: s.center) }
            }
        }
        if s.kind == .stairs {
            Text("\(s.risers) steps, \(editor.units.format(s.stepHeight)) high and \(editor.units.format(s.tread)) deep."
                + (s.tread < Shape.shortestTread - 0.01 ? " That's steep: house stairs are usually at least \(editor.units.format(Shape.shortestTread)) deep, so \(editor.units.format(Double(s.risers - 1) * Shape.shortestTread)) long." : ""))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Flip Direction") { editor.edit { $0.update([s.id]) { $0.swing ^= 2 } } }.controlSize(.small)
        }
        if s.kind == .door {
            Picker("Opens", selection: Binding(get: { s.isGarage }, set: { on in editor.edit { $0.setGarage(s.id, on) } })) {
                Text("Hinged").tag(false)
                Text("Garage").tag(true)
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
            HStack {
                if !s.isGarage { Button("Flip Hinge") { editor.edit { $0.update([s.id]) { $0.swing ^= 1 } } } }
                Button("Flip Side") { editor.edit { $0.update([s.id]) { $0.swing ^= 2 } } }
            }.controlSize(.small)
        }
        if s.isLinear || s.kind == .rectangle || s.kind == .ellipse {
            Divider()
            Text("Rescale the whole drawing so this \(s.isLinear ? s.kind.rawValue : "width") is:")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            EntryField("Really", "", prompt: editor.units == .imperial ? "12'" : editor.units == .metric ? "4 m" : "2.5",
                       parse: editor.units.parse, editor) { editor.rescaleDrawing(soSelectedIs: $0) }
        }
    }

    private var groundNote: String {
        let marks = editor.drawing.grades, floor = editor.floors[editor.floor].name
        if let id = editor.selected?.id {
            if editor.drawing.pads.contains(where: { $0.mark.id == id }) { return "This dotted shape is level, this far below \(floor). The ground around it keeps its own slope." }
            if editor.drawing.idleMarks.contains(id) { return "This mark does nothing, because others already set the ground here. Drag it into a dotted shape to make that level." }
        }
        guard marks.count > 1 else { return "The ground is this far below \(floor) all the way around. Mark a second spot to make a slope." }
        let drop = abs(marks[0].lift - marks[1].lift), run = (marks[0].a - marks[1].a).length
        if run < 12 { return "The two marks are too close together to make a slope." }
        return drop < 0.01 ? "Both marks are the same, so the ground is level." : "The ground drops \(editor.units.format(drop)) over the \(editor.units.format(run)) between the marks, and keeps that slope beyond them."
    }

    /// Flat is a fine height for most things, but not for a wall, door or stairs.
    private func heightOrZero(_ text: String) -> Double? {
        if let v = editor.units.parse(text) { return v }
        let zero = Double(text.trimmingCharacters(in: CharacterSet(charactersIn: " '\"cm"))) == 0
        return zero && ![.wall, .door, .stairs].contains(editor.selected?.kind) ? 0 : nil
    }

    private func length(_ title: String, _ value: Double, _ m: Measure) -> some View {
        EntryField(title, editor.units.format(value), parse: editor.units.parse, editor) { editor.set(m, to: $0) }
    }

    private var actions: some View {
        let shapes = editor.selectedShapes, settled = shapes.allSatisfy(\.settled), locked = editor.movable.isEmpty
        let grouped = shapes.contains { $0.group != nil }
        return HStack(spacing: 2) {
            if shapes.contains(where: { $0.kind != .text }) {
                icon(settled ? "checkmark.seal.fill" : "scribble", settled ? "Settled: make rough (S)" : "Rough: mark settled (S)") { editor.toggleSettled() }
                let shown = shapes.allSatisfy { $0.labeled || $0.kind == .text }
                icon(shown ? "ruler.fill" : "ruler", shown ? "Stop keeping sizes on show (I)" : "Keep sizes on show (I)") { editor.toggleLabels() }
            }
            icon(locked ? "lock.fill" : "lock.open", locked ? "Unlock (⌘L)" : "Lock (⌘L)") { editor.toggleLock() }
            if shapes.count > 1 {
                icon(grouped ? "rectangle.3.group.fill" : "rectangle.3.group", grouped ? "Ungroup (⇧⌘G)" : "Group (⌘G)") {
                    grouped ? editor.ungroup() : editor.group()
                }
            }
            icon("plus.square.on.square", "Duplicate (⌘D)") { editor.duplicate() }
            icon("trash", "Delete") { editor.deleteSelection() }.disabled(locked)
        }
    }

    private func icon(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); editor.focusCanvas() } label: {
            Image(systemName: symbol).frame(width: 30, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

private struct EntryField: View {
    let title: String
    let current: String
    let prompt: String
    let parse: (String) -> Double?
    @ObservedObject var editor: Editor
    let commit: (Double) -> Void
    // Not @State: that needs a compiler plugin that only ships with full Xcode.
    @StateObject private var entry = Entry()

    private final class Entry: ObservableObject {
        @Published var text = ""
        @Published var bad = false
    }

    init(_ title: String, _ current: String, prompt: String = "", parse: @escaping (String) -> Double?, _ editor: Editor, commit: @escaping (Double) -> Void) {
        (self.title, self.current, self.prompt, self.parse, self.editor, self.commit) = (title, current, prompt, parse, editor, commit)
    }

    var body: some View {
        HStack {
            Text(title).frame(width: 66, alignment: .leading)
            TextField(title, text: $entry.text, prompt: Text(prompt))
                .labelsHidden().textFieldStyle(.roundedBorder)
                .foregroundStyle(entry.bad ? .red : .primary)
                .onSubmit {
                    guard let v = parse(entry.text) else { entry.bad = true; return }
                    commit(v)
                    entry.text = current
                    editor.focusCanvas()
                }
        }
        .onAppear { entry.text = current }
        .onChange(of: current) { entry.text = current }
        .onChange(of: entry.text) { entry.bad = false }
    }
}

private extension View {
    func panel() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
}
