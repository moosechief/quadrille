import Foundation

/// The lines and lattice of isometric paper: one axis upright, two at 30° to level.
/// Distances along any axis are true lengths.
public enum Iso {
    static let c = cos(Double.pi / 6)

    static func round(_ d: Point, to grid: Double) -> Point {
        let i = ((d.x / c + d.y * 2) / 2 / grid).rounded(), j = ((d.x / c - d.y * 2) / 2 / grid).rounded()
        return Point((i + j) * c * grid, (i - j) / 2 * grid)
    }

    private static func axis(_ k: Int) -> Point { Point(1, 0).rotated(by: .pi / 6 + Double(k) * .pi / 3) }

    /// A "rectangle" dragged on isometric paper: its sides follow the two axes either side of the drag,
    /// so dragging sideways draws a floor and dragging up or down draws a wall face.
    public static func box(from s: Point, to e: Point) -> [Point] {
        let d = e - s, k = Int(((atan2(d.y, d.x) - .pi / 6) / (.pi / 3)).rounded(.down))
        let u = axis(k), v = axis(k + 1), det = u.cross(v)
        let p = u * (d.cross(v) / det), q = v * (u.cross(d) / det)
        return [s, s + p, s + p + q, s + q]
    }

    static func straighten(_ d: Point, grid: Double) -> Point {
        let u = (0..<3).map(axis).max { abs($0.dot(d)) < abs($1.dot(d)) }!
        return u * ((d.dot(u) / grid).rounded() * grid)
    }
}

/// How the pointer catches on things.
public struct Snapper {
    public var grid: Double
    /// How close counts as touching.
    public var reach: Double
    public var isometric = false
    /// Extra corners to line up with, such as the floor below.
    public var guides: [Point] = []
    /// Extra edges to catch on, such as wall faces while measuring.
    public var edges: [(Point, Point)] = []

    public init(grid: Double, reach: Double, isometric: Bool = false, guides: [Point] = []) {
        (self.grid, self.reach, self.isometric, self.guides) = (grid, reach, isometric, guides)
    }

    private func onGrid(_ d: Point) -> Point {
        isometric ? Iso.round(d, to: grid) : Point((d.x / grid).rounded() * grid, (d.y / grid).rounded() * grid)
    }

    /// A corner wins, then an edge, then lining up with corners, then the grid.
    /// Grid steps count from `start` while drawing, so lengths come out round.
    public func snap(_ p: Point, in drawing: Drawing, start: Point? = nil, ignoring: [Point] = []) -> Point {
        func ignored(_ c: Point) -> Bool { ignoring.contains { $0.isNear(c) } }
        let corners = (drawing.shapes.filter { $0.kind != .text && $0.kind != .roof && $0.kind != .loft && $0.kind != .skylight && $0.kind != .grade }.flatMap(\.corners) + guides).filter { !ignored($0) }
        if let c = corners.min(by: { ($0 - p).length < ($1 - p).length }), (c - p).length <= reach { return c }

        let from = start ?? Point(0, 0)
        var best = from + onGrid(p - from)
        if !isometric {
            func line(_ v: Double, _ fallback: Double, _ lines: [Double]) -> Double {
                guard let l = lines.min(by: { abs($0 - v) < abs($1 - v) }), abs(l - v) <= reach / 2 else { return fallback }
                return l
            }
            best = Point(line(p.x, best.x, corners.map(\.x) + (start.map { [$0.x] } ?? [])),
                         line(p.y, best.y, corners.map(\.y) + (start.map { [$0.y] } ?? [])))
        }
        let edge = (drawing.shapes.filter { $0.kind != .roof && $0.kind != .loft && $0.kind != .skylight && $0.kind != .grade }.flatMap(\.edges) + edges)
            .filter { !ignored($0.0) && !ignored($0.1) }
            .map { ($0, p.distance(toSegment: $0.0, $0.1)) }
            .min { $0.1 < $1.1 }
        if let ((a, b), d) = edge, d <= reach / 2 { best = best.nearest(onSegment: a, b) }
        return best
    }

    /// How far to move shapes for a drag of `d`: corner to corner if close, else whole grid steps.
    /// `stays` lets corners that touch already hold on, instead of catching only on new ones.
    public func move(_ ids: Set<UUID>, by d: Point, in drawing: Drawing, stays: Bool = false) -> Point {
        let moving = drawing.shapes.filter { ids.contains($0.id) && !$0.isOpening && $0.kind != .text }.flatMap(\.corners)
        let still = (drawing.shapes.filter { !ids.contains($0.id) && !$0.isOpening && $0.kind != .text && $0.kind != .roof && $0.kind != .loft && $0.kind != .skylight && $0.kind != .grade }.flatMap(\.corners) + guides)
            .filter { s in stays || !moving.contains { $0.isNear(s) } }
        var best: (Point, Double)?
        for m in moving {
            for s in still {
                let off = (m + d - s).length
                if off <= reach, off < best?.1 ?? .infinity { best = (s - m, off) }
            }
        }
        return best?.0 ?? onGrid(d)
    }

    /// Shift held: lines lock to 45° steps, or to the axes of isometric paper; boxes become square.
    public func straighten(_ end: Point, from start: Point, square: Bool) -> Point {
        let d = end - start
        if isometric && !square { return start + Iso.straighten(d, grid: grid) }
        let side = max(abs(d.x), abs(d.y)), diagonal = start + Point(d.x < 0 ? -side : side, d.y < 0 ? -side : side)
        if square { return diagonal }
        if abs(d.x) > 2 * abs(d.y) { return Point(end.x, start.y) }
        if abs(d.y) > 2 * abs(d.x) { return Point(start.x, end.y) }
        return diagonal
    }
}
