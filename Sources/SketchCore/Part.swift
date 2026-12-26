import Foundation

/// Circuit parts. Each is only a group of ordinary lines, so a drawing with parts in it is like any other.
public enum Part: String, CaseIterable {
    case resistor, capacitor, diode, battery, toggle, ground

    /// Strokes in grid squares, from the first pin at (0, 0) along x. A stroke that ends where it began is filled in.
    public var strokes: [[Point]] {
        func plate(_ x: Double, _ half: Double) -> [Point] { [Point(x, -half), Point(x, half)] }
        func lead(_ a: Double, _ b: Double) -> [Point] { [Point(a, 0), Point(b, 0)] }
        return switch self {
        case .resistor:
            [lead(0, 1), [Point(1, 0), Point(1.17, -0.45), Point(1.5, 0.45), Point(1.83, -0.45), Point(2.17, 0.45),
                          Point(2.5, -0.45), Point(2.83, 0.45), Point(3, 0)], lead(3, 4)]
        case .capacitor: [lead(0, 1.8), plate(1.8, 0.75), plate(2.2, 0.75), lead(2.2, 4)]
        case .diode: [lead(0, 1.5), [Point(1.5, -0.6), Point(1.5, 0.6), Point(2.5, 0), Point(1.5, -0.6)], plate(2.5, 0.6), lead(2.5, 4)]
        case .battery: [lead(0, 1.8), plate(1.8, 0.85), plate(2.2, 0.4), lead(2.2, 4)]
        case .toggle: [lead(0, 1), [Point(1, 0), Point(2.85, -0.75)], lead(3, 4)]
        case .ground: [lead(0, 1), plate(1, 0.75), plate(1.3, 0.45), plate(1.6, 0.15)]
        }
    }

    /// Ground hangs down from its pin; everything else lies flat.
    public var restingAngle: Double { self == .ground ? .pi / 2 : 0 }

    /// The part as one group, with its first pin at `pin`.
    public func shapes(at pin: Point, angle: Double, square: Double) -> [Shape] {
        // Whole numbers for quarter turns, so pins land exactly on the grid.
        func exact(_ v: Double) -> Double { abs(v - v.rounded()) < 1e-12 ? v.rounded() : v }
        let c = exact(cos(angle)), s = exact(sin(angle)), group = UUID()
        func place(_ p: Point) -> Point { pin + Point(p.x * c - p.y * s, p.x * s + p.y * c) * square }
        return strokes.flatMap { stroke -> [Shape] in
            let p = stroke.map(place)
            return stroke.count > 2 && stroke.first == stroke.last ? [Shape(polygon: Array(p.dropLast()))]
                : zip(p, p.dropFirst()).map { Shape(.line, $0, $1) }
        }.map {
            var piece = $0
            piece.group = group
            return piece
        }
    }
}
