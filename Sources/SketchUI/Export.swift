import AppKit
import SketchCore
import UniformTypeIdentifiers

@MainActor
enum Export {
    // MARK: Pictures

    /// PNG of the open floor, or of the 3/4 view if that is showing. Always on white, whatever the Mac's appearance.
    static func picture(of editor: Editor, paper: Bool) -> Data? {
        if editor.peek != nil {
            return standing(editor.peekScene, setup: editor.setup)
        }
        return plan(editor.drawing, headroom: editor.headroom, setup: editor.setup, paper: paper)
    }

    /// PNG of the 3/4 view. `sharpness` is pixels per point.
    static func standing(_ scene: Solids.Scene, setup: Setup, sharpness: Double = 2) -> Data? {
        let size = CGSize(width: 1400, height: 1000)
        guard let r = Renderer.framing(scene.frame, size: size, margin: 40, setup: setup) else { return nil }
        return png(size, sharpness) { r.draw(scene) }
    }

    /// PNG of one floor from above, with the floor below showing through if it is given. `sharpness` is pixels per point.
    static func plan(_ d: Drawing, over below: Drawing? = nil, headroom: [Headroom] = [], setup: Setup, paper: Bool, sharpness: Double = 2) -> Data? {
        var all = d
        all.shapes += below?.shapes ?? []
        guard let (lo, hi) = all.extent else { return nil }
        let margin = 56.0, zoom = 1100 / max(hi.x - lo.x, hi.y - lo.y, 0.01)
        var size = CGSize(width: ((hi.x - lo.x) * zoom + 2 * margin).rounded(.up), height: ((hi.y - lo.y) * zoom + 2 * margin).rounded(.up))
        let from = lo - Point(margin, margin) * (1 / zoom)
        size.width = max(size.width, Renderer(zoom: zoom, origin: from, size: size, setup: setup).groundReach(all).rounded(.up))
        let r = Renderer(zoom: zoom, origin: from, size: size, setup: setup)
        return png(size, sharpness) {
            if paper { r.drawPaper() }
            if let below { r.drawFaint(below) }
            r.draw(d, active: [])
            r.drawHeadroom(headroom)
            r.drawDimensions(d)
        }
    }

    /// PNG of one wall seen straight on, on graph paper.
    static func wall(_ e: Elevation, of house: [Drawing], setup: Setup) -> Data? {
        let size = CGSize(width: 1400, height: 1000), ground = e.ground.map { min($0.0.y, $0.1.y) } ?? 0
        let low = max(min(0, ground), -e.height) - 12, top = e.height, zoom = min(1100 / max(e.width, 1), 840 / max(top - low, 1))
        let r = Renderer(zoom: zoom, origin: Point(e.width / 2 - 700 / zoom, -(top + low) / 2 - 500 / zoom), size: size, setup: setup)
        return png(size, 1) {
            r.drawPaper()
            let all = e.openings.compactMap { o in house.lazy.compactMap { $0[o.id] }.first.map { ($0, o.box) } }
            r.drawElevation(e, openings: all, active: [])
            for (s, b) in all where !s.labeled && !setup.showSizes { r.drawElevationSizes(s, b, typing: nil, color: r.ink) }
        }
    }

    private static func png(_ size: CGSize, _ sharpness: Double = 2, _ draw: () -> Void) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * sharpness), pixelsHigh: Int(size.height * sharpness), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let g = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        g.scaleBy(x: sharpness, y: sharpness)
        paint(g, height: size.height) {
            NSColor.white.setFill()
            CGRect(origin: .zero, size: size).fill()
            draw()
        }
        rep.size = size
        return rep.representation(using: .png, properties: [:])
    }

    /// Runs `draw` with y pointing down and light colors.
    private static func paint(_ g: CGContext, height: Double, _ draw: () -> Void) {
        g.saveGState()
        g.translateBy(x: 0, y: height)
        g.scaleBy(x: 1, y: -1)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance(draw)
        NSGraphicsContext.current = old
        g.restoreGState()
    }

    static func copyPicture(of editor: Editor) {
        guard let data = picture(of: editor, paper: false) else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    static func savePicture(of editor: Editor, name: String, from window: NSWindow?) {
        let panel = NSSavePanel(), grid = NSButton(checkboxWithTitle: "Include the graph paper", target: nil, action: nil)
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = editor.floors.count > 1 && editor.peek?.allFloors != true ? "\(name) - \(editor.floors[editor.floor].name)" : name
        if editor.peek == nil { panel.accessoryView = padded([grid]) }
        save(panel, from: window) { picture(of: editor, paper: grid.state == .on) }
    }

    private static func save(_ panel: NSSavePanel, from window: NSWindow?, _ make: @escaping () -> Data?) {
        let done = { (r: NSApplication.ModalResponse) in
            guard r == .OK, let url = panel.url else { return }
            do {
                guard let data = make() else { return NSSound.beep() }
                try data.write(to: url, options: .atomic)
            } catch { NSApp.presentError(error) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    private static func padded(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        stack.setFrameSize(stack.fittingSize)
        return stack
    }

    // MARK: PDF to scale

    struct PDFOptions {
        /// Paper inches per real inch.
        var scale: Double
        var page: CGSize
        var paper: Bool
    }

    static func scales(_ units: UnitSystem) -> [(String, Double)] {
        units == .metric
            ? [("1:100", 0.01), ("1:50", 0.02), ("1:20", 0.05), ("1:10", 0.1), ("1:5", 0.2), ("1:2", 0.5), ("Full size", 1), ("Twice size", 2)]
            : [("1/8\" = 1'", 1.0 / 96), ("1/4\" = 1'", 1.0 / 48), ("1/2\" = 1'", 1.0 / 24), ("1\" = 1'", 1.0 / 12), ("3\" = 1' (quarter size)", 0.25),
               ("Half size", 0.5), ("Full size", 1), ("Twice size", 2)]
    }

    static let pages: [(String, CGSize)] = [
        ("US Letter", CGSize(width: 612, height: 792)), ("US Tabloid", CGSize(width: 792, height: 1224)),
        ("A4", CGSize(width: 595.28, height: 841.89)), ("A3", CGSize(width: 841.89, height: 1190.55)),
    ]

    struct Sheet {
        var floor: Int
        var row, column, rows, columns: Int
        var page: CGSize
        /// Paper position at the top-left of this sheet's drawing area.
        var origin: Point
    }

    private nonisolated static let margin = 36.0, footer = 26.0

    private nonisolated static func area(_ page: CGSize) -> CGRect {
        CGRect(x: margin, y: margin, width: page.width - 2 * margin, height: page.height - 2 * margin - footer)
    }

    /// Lays each floor out on as few sheets as possible, upright or sideways.
    static func sheets(floors: [Floor], setup: Setup, _ o: PDFOptions) -> [Sheet] {
        let zoom = 72 * o.scale
        return floors.indices.flatMap { i -> [Sheet] in
            let d = floors[i].drawing
            guard let (lo, hi) = d.extent else { return [] }
            // Room for line thickness, and for dimension labels if any show.
            let pad = setup.showSizes || d.shapes.contains(where: \.labeled) ? 40.0 : 4.0
            // And for the words beside a ground mark at the right.
            let words = max(0, Renderer(zoom: zoom, origin: lo, size: o.page, setup: setup).groundReach(d) - (hi.x - lo.x) * zoom - pad)
            let w = (hi.x - lo.x) * zoom + 2 * pad + words, h = (hi.y - lo.y) * zoom + 2 * pad
            func grid(_ p: CGSize) -> (Int, Int) {
                (max(1, Int((h / area(p).height - 1e-6).rounded(.up))), max(1, Int((w / area(p).width - 1e-6).rounded(.up))))
            }
            let side = CGSize(width: o.page.height, height: o.page.width), (r0, c0) = grid(o.page), (r1, c1) = grid(side)
            let turned = r1 * c1 < r0 * c0 || (r1 * c1 == r0 * c0 && w > h)
            let (rows, columns, page) = turned ? (r1, c1, side) : (r0, c0, o.page), a = area(page)
            let corner = Point(lo.x - (Double(columns) * a.width - w + 2 * pad) / 2 / zoom, lo.y - (Double(rows) * a.height - h + 2 * pad) / 2 / zoom)
            return (0..<rows).flatMap { r in
                (0..<columns).map { c in
                    Sheet(floor: i, row: r, column: c, rows: rows, columns: columns, page: page,
                          origin: corner + Point(Double(c) * a.width / zoom, Double(r) * a.height / zoom))
                }
            }
        }
    }

    static func pdf(floors: [Floor], setup: Setup, name: String, _ o: PDFOptions) -> Data {
        let data = NSMutableData()
        guard let g = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: nil, [kCGPDFContextTitle: name] as CFDictionary) else { return Data() }
        let scaleName = scales(setup.units).first { abs($0.1 - o.scale) < 1e-9 }?.0 ?? "1:\(1 / o.scale)"
        for s in sheets(floors: floors, setup: setup, o) {
            var box = CGRect(origin: .zero, size: s.page)
            g.beginPage(mediaBox: &box)
            paint(g, height: s.page.height) {
                let a = area(s.page), d = floors[s.floor].drawing
                let r = Renderer(zoom: 72 * o.scale, origin: s.origin, size: a.size, setup: setup)
                g.saveGState()
                g.clip(to: a)
                g.translateBy(x: a.minX, y: a.minY)
                if o.paper { r.drawPaper() }
                r.draw(d, active: [])
                r.drawHeadroom(Solids.headroom(floors.map(\.drawing), floor: s.floor, clear: Renderer.standing(setup.units)))
                r.drawDimensions(d)
                g.restoreGState()
                drawFooter(s, name: name, floor: floors.count > 1 ? floors[s.floor].name : nil, scale: scaleName, metric: setup.units == .metric)
            }
            g.endPage()
        }
        g.closePDF()
        return data as Data
    }

    /// Title, scale and a bar to check with a ruler. Split drawings also get a frame to trim and tape along.
    private static func drawFooter(_ s: Sheet, name: String, floor: String?, scale: String, metric: Bool) {
        let a = area(s.page), y = a.maxY + 10
        NSColor.gray.setStroke()
        var words = [name, floor, scale].compactMap { $0 }.joined(separator: "   ")
        if s.rows * s.columns > 1 {
            let frame = NSBezierPath(rect: a)
            frame.lineWidth = 0.4
            frame.stroke()
            words += "   Row \(s.row + 1) of \(s.rows), column \(s.column + 1) of \(s.columns)"
        }
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5), .foregroundColor: NSColor.darkGray]
        NSAttributedString(string: words, attributes: style).draw(at: CGPoint(x: a.minX, y: y))
        let length = metric ? 50 * 72 / 25.4 : 144.0, bar = NSBezierPath(), x = a.maxX - length
        for (p, q) in [((x, y + 12.0), (a.maxX, y + 12.0)), ((x, y + 8), (x, y + 16)), ((a.maxX, y + 8), (a.maxX, y + 16))] {
            bar.move(to: CGPoint(x: p.0, y: p.1))
            bar.line(to: CGPoint(x: q.0, y: q.1))
        }
        bar.lineWidth = 0.75
        bar.stroke()
        NSAttributedString(string: "Printed at 100%, this is \(metric ? "50 mm" : "2\"")", attributes: style).draw(at: CGPoint(x: x + 4, y: y - 1))
    }

    static func savePDF(of editor: Editor, name: String, from window: NSWindow?) {
        let panel = NSSavePanel(), form = PDFForm(editor)
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = name
        panel.accessoryView = padded([form.scale, form.page, form.grid, form.count])
        save(panel, from: window) { pdf(floors: editor.floors, setup: editor.setup, name: name, form.options) }
    }

    /// The choices under the save panel, with a running count of sheets.
    @MainActor
    private final class PDFForm: NSObject {
        let scale = NSPopUpButton(), page = NSPopUpButton(), count = NSTextField(labelWithString: "")
        let grid = NSButton(checkboxWithTitle: "Include the graph paper", target: nil, action: nil)
        private let editor: Editor

        init(_ editor: Editor) {
            self.editor = editor
            super.init()
            let metric = editor.units == .metric, roomSized = editor.setup.project == .house || editor.setup.project == .blank
            scale.addItems(withTitles: Export.scales(editor.units).map { "Scale: " + $0.0 })
            scale.selectItem(at: roomSized ? 1 : 6)
            page.addItems(withTitles: Export.pages.map { "Paper: " + $0.0 })
            page.selectItem(at: metric ? 2 : 0)
            for c in [scale, page, grid] as [NSControl] {
                c.target = self
                c.action = #selector(update)
            }
            update()
        }

        var options: PDFOptions {
            PDFOptions(scale: Export.scales(editor.units)[scale.indexOfSelectedItem].1, page: Export.pages[page.indexOfSelectedItem].1, paper: grid.state == .on)
        }

        @objc private func update() {
            let n = Export.sheets(floors: editor.floors, setup: editor.setup, options).count
            count.stringValue = "\(n) sheet\(n == 1 ? "" : "s"). Print at 100% to keep the scale."
            count.sizeToFit()
        }
    }
}
