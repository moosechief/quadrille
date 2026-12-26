import SketchCore
import SwiftUI

/// "What are you drawing?" Pick a bundle, adjust it if you like, press Return.
struct StartScreen: View {
    @ObservedObject var editor: Editor
    let chosen: Setup

    private static let cards: [(Setup.Project, String, String, String)] = [
        (.house, "House", "Walls and rooms", "house"),
        (.circuit, "Circuit", "Wires and parts on a 0.1\" grid", "cpu"),
        (.parts, "Parts", "Small objects, simple CAD", "wrench.and.screwdriver"),
        (.blank, "Blank paper", "Lines and basic shapes", "square.grid.3x3"),
    ]

    private func setting<V>(_ path: WritableKeyPath<Setup, V>) -> Binding<V> {
        Binding { chosen[keyPath: path] } set: { value in
            var next = chosen
            next[keyPath: path] = value
            editor.choosing = next
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.18).contentShape(Rectangle()).onTapGesture {}
            VStack(alignment: .leading, spacing: 18) {
                Text("What are you drawing?").font(.title2.bold())
                HStack(spacing: 10) { ForEach(Self.cards, id: \.0) { card($0) } }
                Form {
                    Picker("Units", selection: setting(\.units)) { ForEach(UnitSystem.allCases, id: \.self) { Text($0.name) } }
                    Picker("Paper", selection: setting(\.paper)) { ForEach(Paper.allCases, id: \.self) { Text($0.title) } }
                    if chosen.hasWalls {
                        Picker("Walls", selection: setting(\.wallThickness)) {
                            Text("\(chosen.units.format(4.5)) thick (2×4)").tag(4.5)
                            Text("\(chosen.units.format(6.5)) thick (2×6)").tag(6.5)
                        }
                    }
                    LabeledContent("Starts at", value: "1 \(chosen.paper == .isometric ? "space" : "square") = \(chosen.units.format(chosen.square))")
                }
                .frame(width: 330)
                HStack {
                    Spacer()
                    Button("Skip") { editor.start(Setup(.blank)) }
                    Button("Start Drawing") { editor.start(chosen) }.buttonStyle(.borderedProminent)
                }
            }
            .padding(24).frame(width: 620)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
        }
    }

    private func card(_ c: (Setup.Project, String, String, String)) -> some View {
        let on = chosen.project == c.0
        return Button { editor.choosing = Setup(c.0) } label: {
            VStack(spacing: 6) {
                Image(systemName: c.3).font(.system(size: 24)).frame(height: 30)
                Text(c.1).font(.headline)
                Text(c.2).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(height: 30, alignment: .top)
            }
            .padding(10).frame(maxWidth: .infinity)
            .background(on ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
