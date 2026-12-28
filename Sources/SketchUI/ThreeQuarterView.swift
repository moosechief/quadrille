import AppKit
import SketchCore
import SwiftUI

/// The drawing standing up, seen from one of four corners. Look only.
struct ThreeQuarterView: View {
    @ObservedObject var editor: Editor

    var body: some View {
        let peek = editor.peek ?? .init(), scene = editor.peekScene
        Picture(scene: scene, setup: editor.setup)
            .overlay {
                if scene.faces.isEmpty { Text("Nothing on this floor to show yet.").font(.title3).foregroundStyle(.secondary) }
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
                        Menu(editor.peekFloor.map { editor.floors[$0].name } ?? "All Floors") {
                            Picker("Floors", selection: Binding { editor.peekFloor } set: { editor.peekFloor = $0 }) {
                                Text("All Floors").tag(Int?.none)
                                ForEach(editor.floors.indices.reversed(), id: \.self) { Text(editor.floors[$0].name).tag(Optional($0)) }
                            }.pickerStyle(.inline).labelsHidden()
                        }
                        .menuStyle(.borderlessButton).fixedSize().help("Show the whole house, or one floor by itself")
                    }
                    if editor.hasRoof {
                        Divider().frame(height: 16)
                        Text("Roof").foregroundStyle(.secondary)
                        Picker("Roof", selection: $editor.roofView) {
                            ForEach(RoofView.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().help("Hide the roof, cut it open to look inside, or show it whole")
                    }
                    if editor.isSunk, peek.allFloors || editor.floor == 0 {
                        Divider().frame(height: 16)
                        Text("Ground").foregroundStyle(.secondary)
                        Picker("Ground", selection: $editor.groundView) {
                            ForEach(GroundView.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().help("Break the ground away in front of the basement, or show it whole")
                    }
                    if editor.setup.hasWalls {
                        Divider().frame(height: 16)
                        LightMenu(editor: editor)
                    }
                    if editor.hasNames {
                        Divider().frame(height: 16)
                        Toggle("Labels", isOn: $editor.showNames).toggleStyle(.checkbox).help("Show the names of rooms and areas")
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

    private struct LightMenu: View {
        @ObservedObject var editor: Editor

        var body: some View {
            Menu(editor.sunTime.map { "\(editor.sunSeason.title) \($0.rawValue.capitalized)" } ?? "Drawing Light") {
                Picker("Light", selection: $editor.sunTime) {
                    Text("Drawing Light").tag(Daylight.Time?.none)
                    ForEach(Daylight.Time.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                }.pickerStyle(.inline).labelsHidden()
                Picker("Season", selection: $editor.sunSeason) {
                    ForEach(Daylight.Season.allCases, id: \.self) { Text($0.title) }
                }.pickerStyle(.inline).labelsHidden().disabled(editor.sunTime == nil)
            }
            .menuStyle(.borderlessButton).fixedSize().help("Where the light comes from")
            if editor.sunTime != nil {
                Button { editor.aimingSun.toggle() } label: {
                    HStack(spacing: 3) { Image(systemName: "arrow.up").rotationEffect(.radians(arrow)); Text("N") }
                }
                .help("Which way is north, and where the house is")
                .accessibilityLabel("North and location")
                .popover(isPresented: $editor.aimingSun, arrowEdge: .bottom) { NorthPanel(editor: editor) }
            }
        }

        /// The way north points in the picture.
        private var arrow: Double {
            let a = editor.setup.north * .pi / 180, p = Solids.onScreen(Point(sin(a), -cos(a)), corner: editor.peek?.corner ?? 0)
            return atan2(p.x, -p.y)
        }
    }

    private struct Picture: NSViewRepresentable {
        let scene: Solids.Scene
        let setup: Setup
        func makeNSView(context: Context) -> PictureView { PictureView() }
        func updateNSView(_ v: PictureView, context: Context) {
            (v.scene, v.setup) = (scene, setup)
            v.needsDisplay = true
        }
    }

    private final class PictureView: NSView {
        var scene = Solids.Scene()
        var setup = Setup(.blank)
        override var isFlipped: Bool { true }
        override func mouseDown(with event: NSEvent) {}   // keeps clicks off the drawing underneath
        override func scrollWheel(with event: NSEvent) {}
        override func magnify(with event: NSEvent) {}
        override func draw(_ dirty: NSRect) {
            NSColor.textBackgroundColor.setFill()
            bounds.fill()
            Renderer.framing(scene.frame, size: bounds.size, margin: 80, setup: setup)?.draw(scene)
        }
    }
}
