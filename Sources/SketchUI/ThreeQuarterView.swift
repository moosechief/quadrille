import AppKit
import SketchCore
import SwiftUI

/// The drawing standing up, seen from one of four corners. Look only.
struct ThreeQuarterView: View {
    @ObservedObject var editor: Editor

    var body: some View {
        let peek = editor.peek ?? .init(), faces = editor.peekFaces
        Picture(faces: faces, setup: editor.setup)
            .overlay {
                if faces.isEmpty { Text("Nothing on this floor to show yet.").font(.title3).foregroundStyle(.secondary) }
            }
            .overlay(alignment: .top) {
                HStack(spacing: 14) {
                    Button { editor.peek?.corner += 3 } label: { Image(systemName: "arrow.counterclockwise") }
                        .help("Previous corner (←)").accessibilityLabel("Previous corner")
                    Text("Corner \(peek.corner % 4 + 1) of 4").monospacedDigit()
                    Button { editor.peek?.corner += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .help("Next corner (→)").accessibilityLabel("Next corner")
                    if editor.floors.count > 1 {
                        Divider().frame(height: 16)
                        Picker("Floors", selection: Binding { peek.allFloors } set: { editor.peek?.allFloors = $0 }) {
                            Text(editor.floors[editor.floor].name).tag(false)
                            Text("All Floors").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    Divider().frame(height: 16)
                    Button("Done") { editor.togglePeek() }.help("Back to drawing (Esc)")
                }
                .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 9)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                .padding(12)
            }
    }

    private struct Picture: NSViewRepresentable {
        let faces: [Face]
        let setup: Setup
        func makeNSView(context: Context) -> PictureView { PictureView() }
        func updateNSView(_ v: PictureView, context: Context) {
            (v.faces, v.setup) = (faces, setup)
            v.needsDisplay = true
        }
    }

    private final class PictureView: NSView {
        var faces: [Face] = []
        var setup = Setup(.blank)
        override var isFlipped: Bool { true }
        override func mouseDown(with event: NSEvent) {}   // keeps clicks off the drawing underneath
        override func scrollWheel(with event: NSEvent) {}
        override func magnify(with event: NSEvent) {}
        override func draw(_ dirty: NSRect) {
            NSColor.textBackgroundColor.setFill()
            bounds.fill()
            Renderer.framing(faces, size: bounds.size, margin: 80, setup: setup)?.draw(faces)
        }
    }
}
