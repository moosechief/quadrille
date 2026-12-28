import Foundation

public struct Point: Codable, Equatable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static func + (l: Point, r: Point) -> Point { Point(l.x + r.x, l.y + r.y) }
    public static func - (l: Point, r: Point) -> Point { Point(l.x - r.x, l.y - r.y) }
    public static func * (l: Point, r: Double) -> Point { Point(l.x * r, l.y * r) }
    public var length: Double { hypot(x, y) }
    public func dot(_ o: Point) -> Double { x * o.x + y * o.y }
    public func cross(_ o: Point) -> Double { x * o.y - y * o.x }
    public func isNear(_ o: Point, _ tolerance: Double = 0.001) -> Bool { (self - o).length <= tolerance }

    public func rotated(by angle: Double, around c: Point = Point(0, 0)) -> Point {
        let d = self - c
        return Point(c.x + d.x * cos(angle) - d.y * sin(angle), c.y + d.x * sin(angle) + d.y * cos(angle))
    }

    public func nearest(onSegment a: Point, _ b: Point) -> Point {
        let d = b - a, l2 = d.dot(d)
        return l2 > 0 ? a + d * max(0, min(1, (self - a).dot(d) / l2)) : a
    }

    public func distance(toSegment a: Point, _ b: Point) -> Double { (self - nearest(onSegment: a, b)).length }
}

/// How the line of a shape is drawn. The names are written into files, so don't rename them.
public enum LineStyle: String, Codable, CaseIterable { case solid, dashed, dotted }

public struct Shape: Identifiable, Equatable {
    public enum Kind: String, Codable { case wall, line, rectangle, ellipse, polygon, text, door, window, stairs, roof, loft, grade, skylight }
    public var id = UUID()
    public var kind: Kind
    /// Wall, line, door, window: the two ends (of the center line). Boxes: opposite corners
    /// before rotation. Polygon: the corners of its bounding box.
    public var a, b: Point
    public var thickness = 0.0
    /// How tall it stands in the 3/4 view.
    public var height = 0.0
    /// Boxes only, in radians about the center.
    public var rotation = 0.0
    /// Polygons: the corners. Windows: the outline, see OddWindow.swift.
    public var points: [Point] = []
    public var text = ""
    public var textSize = 0.0
    /// Lofts: the A-frame they are in. Skylights: their roof, see Skylight.swift. Doors and windows: the wall they sit in, their center's distance from its first end, and their width.
    public var host: UUID?
    public var along = 0.0
    public var span = 0.0
    /// Doors: bit 0 swaps the hinge end, bit 1 the side it opens to, bit 2 makes it a garage door. Stairs and roofs: which side is up.
    public var swing = 0
    public var group: UUID?
    public var locked = false
    /// Settled shapes have a decided size and draw clean; the rest draw as rough sketches.
    public var settled = false
    /// Keeps its sizes showing when it isn't selected.
    public var labeled = false
    /// Windows: height of the sill above the floor. Ground marks: how far the ground is below the main floor.
    public var lift = 0.0
    /// Lines, boxes and polygons only.
    public var style = LineStyle.solid
    /// Lines: bit 0 puts an arrowhead at the second end, bit 1 at the first.
    public var heads = 0
    /// Roofs: the shape, how much it rises for each inch across, and how far it reaches past the walls.
    public var roof = RoofStyle.gable
    public var pitch = 0.0
    public var overhang = 0.0

    public init(_ kind: Kind, _ a: Point, _ b: Point) {
        self.kind = kind
        (self.a, self.b) = (a, b)
        if kind == .wall { (thickness, height) = (4.5, 96) }
        if isBox { setFrame(a, b) }
    }

    public init(polygon points: [Point]) {
        kind = .polygon
        self.points = points
        (a, b) = (Point(0, 0), Point(0, 0))
        fitBounds()
    }

    public init(_ kind: Kind, on wall: Shape, along: Double) {
        self.kind = kind
        (a, b) = (wall.a, wall.b)
        host = wall.id
        self.along = along
        span = kind == .door ? 32 : 36
        height = kind == .door ? 80 : 48
        lift = kind == .door ? 0 : 32
    }

    /// `size` is the measured width and height of the words at `textSize`.
    public init(text: String, at p: Point, textSize: Double, size: Point) {
        kind = .text
        (a, b) = (p, p + size)
        self.text = text
        self.textSize = textSize
    }

    /// Walls and lines: anything with two ends that can join end to end.
    public var isLinear: Bool { kind == .wall || kind == .line }
    public var isOpening: Bool { kind == .door || kind == .window }
    public var isBox: Bool { kind == .rectangle || kind == .ellipse || kind == .text || kind == .stairs || kind == .roof || kind == .loft || kind == .skylight }
    public var hasStyle: Bool { kind == .line || kind == .rectangle || kind == .ellipse || kind == .polygon }
    public var length: Double { (b - a).length }
    public var width: Double { isOpening ? span : b.x - a.x }
    public var depth: Double { b.y - a.y }
    public var center: Point { (a + b) * 0.5 }

    /// False for a shape too thin to see or pick up again.
    public var isDrawable: Bool {
        switch kind {
        case .wall, .line, .door, .window: length > 0
        case .rectangle, .ellipse, .text, .stairs, .roof, .loft, .skylight: width > 0 && depth > 0
        case .grade: true
        case .polygon: points.count > 2 && area > 1e-9
        }
    }

    private var area: Double {
        abs(zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { $0 + ($1.0 - points[0]).cross($1.1 - points[0]) }) / 2
    }

    public var corners: [Point] {
        switch kind {
        case .wall, .line, .door, .window: [a, b]
        case .polygon: points
        case .grade: [a]
        case .rectangle, .ellipse, .text, .stairs, .roof, .loft, .skylight: [a, Point(b.x, a.y), b, Point(a.x, b.y)].map { $0.rotated(by: rotation, around: center) }
        }
    }

    /// Straight sides other shapes can snap to.
    public var edges: [(Point, Point)] {
        switch kind {
        case .wall, .line: [(a, b)]
        case .rectangle, .polygon, .stairs, .roof, .loft, .skylight: Array(zip(corners, corners.dropFirst() + corners.prefix(1)))
        case .ellipse, .text, .door, .window, .grade: []
        }
    }

    public func contains(_ p: Point, slop: Double) -> Bool {
        switch kind {
        // It is drawn the same size however far away.
        case .grade: return (p - a).length <= 3 * slop
        case .wall, .line, .door, .window:
            return p.distance(toSegment: a, b) <= thickness / 2 + slop
        case .rectangle, .text, .ellipse, .stairs, .roof, .loft, .skylight:
            let q = p.rotated(by: -rotation, around: center) - center
            let (w, h) = (width / 2 + slop, depth / 2 + slop)
            return kind == .ellipse ? pow(q.x / w, 2) + pow(q.y / h, 2) <= 1 : abs(q.x) <= w && abs(q.y) <= h
        case .polygon:
            var inside = false
            for (s, e) in edges {
                if p.distance(toSegment: s, e) <= slop { return true }
                if (s.y > p.y) != (e.y > p.y), p.x < (e.x - s.x) * (p.y - s.y) / (e.y - s.y) + s.x { inside.toggle() }
            }
            return inside
        }
    }

    // MARK: Changes

    mutating func setFrame(_ p: Point, _ q: Point) {
        a = Point(min(p.x, q.x), min(p.y, q.y))
        b = Point(max(p.x, q.x), max(p.y, q.y))
    }

    mutating func fitBounds() {
        guard let first = points.first else { return }
        (a, b) = points.reduce((first, first)) {
            (Point(min($0.0.x, $1.x), min($0.0.y, $1.y)), Point(max($0.1.x, $1.x), max($0.1.y, $1.y)))
        }
    }

    public mutating func translate(_ d: Point) {
        a = a + d
        b = b + d
        points = points.map { $0 + d }
    }

    /// Scales position and size, but not wall thickness, height or door width: those are real sizes.
    mutating func scale(_ f: Double, around c: Point) {
        a = c + (a - c) * f
        b = c + (b - c) * f
        if !isOpening { points = points.map { c + ($0 - c) * f } }
        textSize *= f
        along *= f
    }

    mutating func rotate(by angle: Double, around c: Point) {
        if isBox {
            let old = center
            translate(old.rotated(by: angle, around: c) - old)
            rotation = remainder(rotation + angle, 2 * .pi)
        } else if kind == .polygon {
            points = points.map { $0.rotated(by: angle, around: c) }
            fitBounds()
        } else {
            a = a.rotated(by: angle, around: c)
            b = b.rotated(by: angle, around: c)
        }
    }

    mutating func moveCorner(_ i: Int, to p: Point) {
        if kind == .polygon {
            points[i] = p
            fitBounds()
        } else if isBox {
            // The opposite corner stays put, whatever the rotation.
            let opposite = corners[(i + 2) % 4], old = (corners[i] - opposite).length
            var target = p
            if kind == .text, old > 0 {
                let along = (corners[i] - opposite) * (1 / old)
                let new = max((p - opposite).dot(along), old * 0.05)
                target = opposite + along * new
                textSize *= new / old
            }
            let c = (target + opposite) * 0.5
            setFrame(target.rotated(by: -rotation, around: c), opposite.rotated(by: -rotation, around: c))
        }
    }

    mutating func resize(width w: Double? = nil, depth d: Double? = nil) {
        if kind == .polygon {
            let sx = w.map { width > 0 ? $0 / width : 1 } ?? 1, sy = d.map { depth > 0 ? $0 / depth : 1 } ?? 1
            let origin = a
            points = points.map { Point(origin.x + ($0.x - origin.x) * sx, origin.y + ($0.y - origin.y) * sy) }
            fitBounds()
        } else if kind == .text {
            let f = w.map { $0 / width } ?? d.map { $0 / depth } ?? 1, fixed = corners[0]
            b = a + (b - a) * f
            textSize *= f
            translate(fixed - corners[0])
        } else {
            let fixed = corners[0]
            if let w { b.x = a.x + w }
            if let d { b.y = a.y + d }
            translate(fixed - corners[0])
        }
    }
}

// Written by hand so that files saved before a field existed still open.
extension Shape: Codable {
    enum CodingKeys: String, CodingKey {
        case id, kind, a, b, thickness, height, rotation, points, text, textSize, host, along, span, swing, group, locked, settled, labeled, lift, style, heads, roof, pitch, overhang
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ k: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? fallback }
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        a = try c.decode(Point.self, forKey: .a)
        b = try c.decode(Point.self, forKey: .b)
        thickness = try value(.thickness, 0)
        height = try value(.height, 0)
        rotation = try value(.rotation, 0)
        points = try value(.points, [])
        text = try value(.text, "")
        textSize = try value(.textSize, 0)
        host = try c.decodeIfPresent(UUID.self, forKey: .host)
        along = try value(.along, 0)
        span = try value(.span, 0)
        swing = try value(.swing, 0)
        group = try c.decodeIfPresent(UUID.self, forKey: .group)
        locked = try value(.locked, false)
        settled = try value(.settled, false)
        labeled = try value(.labeled, false)
        lift = try value(.lift, kind == .window ? 32 : 0)
        style = LineStyle(rawValue: try value(.style, "")) ?? .solid
        heads = try value(.heads, 0)
        roof = RoofStyle(rawValue: try value(.roof, "")) ?? .gable
        pitch = try value(.pitch, 0)
        overhang = try value(.overhang, 0)
    }
}
