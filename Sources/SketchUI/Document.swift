import AppKit
import SketchCore
import SwiftUI

/// One .quadrille file and its window. macOS supplies autosave, versions, recent files and the save prompts.
@objc(SketchDocument)
public final class SketchDocument: NSDocument {
    public static let fileType = "local.quadrille.drawing"
    /// What the first versions, called Scale Sketch, saved. The contents are the same; only the name differs.
    public static let oldFileType = "local.scale-sketch.drawing"
    let editor = Editor()

    public override init() {
        super.init()
        hasUndoManager = false  // the editor keeps its own undo history
        editor.changed = { [weak self] in self?.updateChangeCount($0) }
    }

    public override class var autosavesInPlace: Bool { true }
    public override class var readableTypes: [String] { [fileType, oldFileType] }
    public override class var writableTypes: [String] { [fileType] }
    public override class func isNativeType(_ type: String) -> Bool { readableTypes.contains(type) }
    public override func fileNameExtension(forType type: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        type == Self.oldFileType ? "scalesketch" : "quadrille"
    }

    /// An old file is saved where it is, under its own name. Everything else becomes a .quadrille file.
    public override func writableTypes(for operation: NSDocument.SaveOperationType) -> [String] {
        // With no type set yet, `fileType` asks this method what it could be, so don't ask it back.
        guard !choosingType else { return [Self.fileType] }
        choosingType = true
        defer { choosingType = false }
        let inPlace = operation == .saveOperation || operation == .autosaveInPlaceOperation || operation == .autosaveElsewhereOperation
        return inPlace && fileType == Self.oldFileType ? [Self.oldFileType] : [Self.fileType]
    }
    private var choosingType = false

    public override func makeWindowControllers() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ContentView(editor: editor))
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.isReleasedWhenClosed = false  // the window controller owns it
        window.center()
        addWindowController(NSWindowController(window: window))
    }

    public override func data(ofType type: String) throws -> Data {
        editor.finishText()
        return try editor.file.data()
    }

    /// macOS calls this on the main thread, because `canConcurrentlyReadDocuments` is off.
    public override nonisolated func read(from data: Data, ofType type: String) throws {
        let file = try SketchFile(data: data)
        MainActor.assumeIsolated { editor.load(file) }
    }

    // MARK: Menu commands

    private var drawing: Bool { editor.isDrawing }

    public override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let some = drawing && !editor.selection.isEmpty
        switch item.action {
        case #selector(undoDrawing): return editor.canUndo || typingWords != nil
        case #selector(redoDrawing): return editor.canRedo || typingWords != nil
        case #selector(groupShapes): return drawing && editor.selection.count > 1
        case #selector(ungroupShapes): return some && editor.selectedShapes.contains { $0.group != nil }
        case #selector(duplicateShapes), #selector(toggleLock), #selector(toggleSettled), #selector(toggleLabels): return some
        case #selector(toggleThreeQuarter): return editor.choosing == nil
        case #selector(exportPicture), #selector(copyPicture), #selector(exportPDF): return editor.choosing == nil && editor.floors.contains { !$0.drawing.shapes.isEmpty }
        case #selector(rotateShapes): return drawing && !editor.movable.isEmpty
        case #selector(zoomIn), #selector(zoomOut), #selector(zoomToFit): return drawing
        case #selector(floorUp): return drawing && editor.floor + 1 < editor.floors.count
        case #selector(floorDown): return drawing && editor.floor > 0
        default: return super.validateMenuItem(item)
        }
    }

    /// While words or a size field are being typed, undo belongs to that text.
    private var typingWords: NSTextView? { windowControllers.first?.window?.firstResponder as? NSTextView }

    @objc func undoDrawing(_ s: Any?) { if let t = typingWords { t.undoManager?.undo() } else { editor.undo() } }
    @objc func redoDrawing(_ s: Any?) { if let t = typingWords { t.undoManager?.redo() } else { editor.redo() } }
    @objc func duplicateShapes(_ s: Any?) { editor.duplicate() }
    @objc func groupShapes(_ s: Any?) { editor.group() }
    @objc func ungroupShapes(_ s: Any?) { editor.ungroup() }
    @objc func toggleLock(_ s: Any?) { editor.toggleLock() }
    @objc func toggleSettled(_ s: Any?) { editor.toggleSettled() }
    @objc func toggleLabels(_ s: Any?) { editor.toggleLabels() }
    @objc func toggleThreeQuarter(_ s: Any?) { editor.togglePeek() }
    @objc func copyPicture(_ s: Any?) { editor.finishText(); Export.copyPicture(of: editor) }
    @objc func exportPicture(_ s: Any?) { editor.finishText(); Export.savePicture(of: editor, name: exportName, from: windowForSheet) }
    @objc func exportPDF(_ s: Any?) { editor.finishText(); Export.savePDF(of: editor, name: exportName, from: windowForSheet) }
    private var exportName: String { fileURL?.deletingPathExtension().lastPathComponent ?? displayName ?? "Drawing" }
    @objc func rotateShapes(_ s: Any?) { editor.rotateSelection(by: .pi / 2) }
    @objc func zoomIn(_ s: Any?) { editor.zoomCentered(by: 1.25) }
    @objc func zoomOut(_ s: Any?) { editor.zoomCentered(by: 1 / 1.25) }
    @objc func zoomToFit(_ s: Any?) { editor.zoomToFit() }
    @objc func floorUp(_ s: Any?) { editor.go(to: editor.floor + 1) }
    @objc func floorDown(_ s: Any?) { editor.go(to: editor.floor - 1) }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    public override init() { super.init() }

    public func applicationWillFinishLaunching(_ n: Notification) {
        // Without a storyboard nothing else creates this in time, and then no file or blank drawing opens.
        _ = NSDocumentController.shared
        NSApp.mainMenu = makeMenu()
    }
    public func applicationDidFinishLaunching(_ n: Notification) {
        listener = Listener(path: Listener.standardPath) { ClaudeTools.answer($0, $1) }
    }
    private var listener: Listener?

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title), holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            m.items = items
            holder.submenu = m
            bar.addItem(holder)
            if title == "Window" { NSApp.windowsMenu = m }
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = flags
            return i
        }
        let line = NSMenuItem.separator, shift: NSEvent.ModifierFlags = [.command, .shift]
        let recent = item("Open Recent", nil), recents = NSMenu(title: "Open Recent")
        recents.delegate = self
        recent.submenu = recents

        menu("Quadrille", [
            item("About Quadrille", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), line(),
            item("Hide Quadrille", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), line(),
            item("Quit Quadrille", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("File", [
            item("New Drawing", #selector(NSDocumentController.newDocument(_:)), "n"),
            item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"), recent, line(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Save…", #selector(NSDocument.save(_:)), "s"),
            item("Save As…", #selector(NSDocument.saveAs(_:)), "s", shift),
            item("Rename…", #selector(NSDocument.rename(_:))),
            item("Move To…", #selector(NSDocument.move(_:))),
            item("Revert to Saved", #selector(NSDocument.revertToSaved(_:))), line(),
            item("Export Picture…", #selector(SketchDocument.exportPicture), "e", shift),
            item("Export PDF to Scale…", #selector(SketchDocument.exportPDF), "p"),
        ])
        menu("Edit", [
            item("Undo", #selector(SketchDocument.undoDrawing), "z"), item("Redo", #selector(SketchDocument.redoDrawing), "z", shift), line(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Copy as Picture", #selector(SketchDocument.copyPicture), "c", shift),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Duplicate", #selector(SketchDocument.duplicateShapes), "d"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        menu("Arrange", [
            item("Group", #selector(SketchDocument.groupShapes), "g"), item("Ungroup", #selector(SketchDocument.ungroupShapes), "g", shift), line(),
            item("Rotate 90°", #selector(SketchDocument.rotateShapes), "r"),
            item("Lock or Unlock", #selector(SketchDocument.toggleLock), "l"),
            item("Settled or Rough", #selector(SketchDocument.toggleSettled)),
            item("Keep Sizes on Show", #selector(SketchDocument.toggleLabels)),
        ])
        menu("View", [
            item("Zoom In", #selector(SketchDocument.zoomIn), "="), item("Zoom Out", #selector(SketchDocument.zoomOut), "-"),
            item("Fit Drawing", #selector(SketchDocument.zoomToFit), "0"), line(),
            item("3/4 View", #selector(SketchDocument.toggleThreeQuarter), "3"), line(),
            item("Floor Above", #selector(SketchDocument.floorUp), "]"), item("Floor Below", #selector(SketchDocument.floorDown), "["), line(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        return bar
    }

    /// Fills Open Recent each time it opens.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs {
            let i = NSMenuItem(title: url.deletingPathExtension().lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = url
            menu.addItem(i)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(NSMenuItem(title: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: ""))
    }

    @objc private func openRecent(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}
