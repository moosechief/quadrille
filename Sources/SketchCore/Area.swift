import Foundation

// In a house drawing, a closed shape with a broken outline marks an area. Dashed is a floor, with or without walls. Dotted is landscape, on the ground.

extension Shape {
    /// Whether this would be an area in a house drawing.
    public var isArea: Bool { hasStyle && kind != .line && style != .solid }

    /// The outline as straight sides, wound the way outlines of floors are.
    public var loop: [Point] {
        var p = corners
        if kind == .ellipse {
            p = (0..<40).map { i in
                let t = Double(i) / 40 * 2 * .pi
                return (center + Point(cos(t) * width / 2, sin(t) * depth / 2)).rotated(by: rotation, around: center)
            }
        }
        return Room.area(p) < 0 ? p.reversed() : p
    }

    /// Square inches inside the outline.
    public var size: Double { kind == .ellipse ? .pi / 4 * width * depth : abs(Room.area(corners)) }

    /// A point well inside, even for an L.
    public var heart: Point {
        guard kind == .polygon else { return center }
        let p = loop, pieces = Solids.convexPieces(p).map { $0.map { p[$0] } }
        guard let big = pieces.max(by: { abs(Room.area($0)) < abs(Room.area($1)) }) else { return center }
        return big.reduce(Point(0, 0), +) * (1 / Double(big.count))
    }
}

extension UnitSystem {
    public func formatArea(_ squareInches: Double) -> String {
        self == .metric ? String(format: "%.1f sq m", squareInches / 1550.0031) : String(format: "%.0f sq ft", squareInches / 144)
    }
}

/// Somewhere words can name: a room or an area.
struct Space {
    let loop: [Point], size: Double
    /// Nil for a room.
    let area: Shape?
    init(_ s: Shape) { (loop, size, area) = (s.loop, s.size, s) }
    init(_ r: Room) { (loop, size, area) = (r.middle, r.area, nil) }
    func contains(_ p: Point) -> Bool { Shape(polygon: loop).contains(p, slop: 0) }

    /// Words name the smallest space around them, and any other of nearly the same size.
    static func named(by p: Point, _ all: [Space]) -> [Int] {
        let around = all.indices.filter { all[$0].contains(p) }
        guard let least = around.map({ all[$0].size }).min() else { return [] }
        return around.filter { all[$0].size * 0.9 <= least }.sorted { all[$0].size < all[$1].size }
    }
}

extension Drawing {
    var areaShapes: [Shape] { shapes.filter { $0.isArea && $0.isDrawable } }

    /// Every area, with the words that name it. `rooms` are those of the same floor.
    public func areas(beside rooms: [Room]) -> [(shape: Shape, name: String, words: [UUID])] {
        let shapes = areaShapes, all = shapes.map(Space.init) + rooms.map(Space.init)
        guard !shapes.isEmpty else { return [] }
        let words = self.shapes.filter { $0.kind == .text }.map { ($0, Space.named(by: $0.center, all)) }
        return shapes.indices.map { i in
            let mine = words.filter { $0.1.contains(i) }.map(\.0)
            return (shapes[i], mine.map { $0.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " / "), mine.map(\.id))
        }
    }

    /// The area under a point. One that goes all around a room is left alone from inside that room.
    func area(at p: Point) -> Shape? {
        guard let s = areaShapes.filter({ $0.contains(p, slop: 0) }).min(by: { $0.size < $1.size }) else { return nil }
        return rooms.contains { $0.contains(p) && $0.area < 0.9 * s.size } ? nil : s
    }
}

/// The name of a room or area, lying flat in the 3/4 view.
public struct FlatName: Equatable {
    public var text: String
    public var textSize: Double
    /// The corner where the words begin, and which ways they read and go down.
    public var corner, right, down: Point3
}

extension Solids {
    /// Lays the names on a floor where they are written, turned end for end if they would read backward. Whatever stands in front covers them.
    mutating func addNames(_ house: [Drawing], floor i: Int, at base: Double, ground: Terrain) {
        let spaces = house[i].areaShapes.map(Space.init) + Self.rooms(house, floor: i).map(Space.init)
        for w in house[i].shapes where w.kind == .text && w.isDrawable {
            guard let mine = Space.named(by: w.center, spaces).first else { continue }
            let onGround = spaces[mine].area?.style == .dotted, g = onGround ? ground.grade(at: w.center) : Grade(z: base)
            var right = Point(1, 0).rotated(by: w.rotation)
            if Face.project(spin(Point3(right, 0))).x < -1e-6 { right = right * -1 }
            let down = Point(-right.y, right.x), r = right * (w.width / 2), d = down * (w.depth / 2), c = w.center
            let name = FlatName(text: w.text, textSize: w.textSize, corner: spin(g.on(c - r - d)), right: spin(Point3(right, g.slope.dot(right))), down: spin(Point3(down, g.slope.dot(down))))
            addName(name, [c - r - d, c + r - d, c + r + d, c - r + d].map(g.on), w.id, inGround: onGround ? g : nil)
        }
    }
}
