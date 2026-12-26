import SketchCore
import SwiftUI

extension Daylight.Season {
    var title: String { self == .between ? "Spring/Fall" : rawValue.capitalized }
}

/// Turns true north on the page, and sets roughly where on Earth the house is.
struct NorthPanel: View {
    @ObservedObject var editor: Editor

    private static let places: [(Double, String)] = [
        (60, "60° N, like Oslo or Anchorage"), (50, "50° N, like London or Vancouver"), (40, "40° N, like New York or Madrid"),
        (30, "30° N, like Houston or Cairo"), (20, "20° N, like Mexico City or Mumbai"), (0, "Equator, like Quito or Singapore"),
        (-20, "20° S, like Belo Horizonte or Harare"), (-30, "30° S, like Durban or Perth"), (-40, "40° S, like Wellington or Valdivia"),
    ]

    var body: some View {
        VStack(spacing: 12) {
            dial
            Text(Self.words(editor.setup.north)).font(.callout).foregroundStyle(.secondary)
            Picker("Where", selection: $editor.setup.latitude) {
                ForEach(Self.places, id: \.0) { Text($0.1).tag($0.0) }
            }.fixedSize()
        }
        .padding(16)
    }

    private var dial: some View {
        let size = 120.0
        return ZStack {
            Circle().fill(Color.primary.opacity(0.05))
            Circle().strokeBorder(.separator)
            RoundedRectangle(cornerRadius: 2).strokeBorder(.secondary).frame(width: 34, height: 44)
            Text("page").font(.caption2).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                Text("N").font(.headline).rotationEffect(.degrees(-editor.setup.north))
                Image(systemName: "arrow.up")
                Spacer()
            }
            .padding(.top, 4).foregroundStyle(Color.accentColor).rotationEffect(.degrees(editor.setup.north))
        }
        .frame(width: size, height: size).contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { editor.setup.north = Self.angle(to: $0.location, in: size) })
        .help("Drag to point at true north")
        .accessibilityElement().accessibilityLabel("True north").accessibilityValue(Self.words(editor.setup.north))
        .accessibilityAdjustableAction { editor.setup.north = Self.tidy(editor.setup.north + ($0 == .increment ? 5 : -5)) }
    }

    /// Clockwise from the top, to the nearest 5 degrees.
    static func angle(to p: CGPoint, in size: Double) -> Double {
        tidy((atan2(p.x - size / 2, size / 2 - p.y) * 180 / .pi / 5).rounded() * 5)
    }
    private static func tidy(_ a: Double) -> Double { let b = remainder(a, 360); return b == -180 ? 180 : b + 0 }

    static func words(_ north: Double) -> String {
        north == 0 ? "North is the top of the page" : "North is \(Int(abs(north).rounded()))° \(north > 0 ? "right" : "left") of the top"
    }
}
