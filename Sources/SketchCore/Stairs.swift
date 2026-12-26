import Foundation

/// A straight run of stairs is a box that climbs toward one of its sides. The steps are worked out from its size:
/// as many as it takes to keep each one an easy height.
extension Shape {
    /// A usual climb: 8 foot walls and a foot of floor on top.
    public static let usualRise = 108.0
    /// The highest step and shortest tread that US house rules allow.
    public static let highestStep = 7.75, shortestTread = 10.0

    /// Stairs of the usual size, or as long as the climb needs, with their northwest corner at `p`.
    public static func stairs(at p: Point, width: Double = 36, run: Double? = nil, rise: Double = usualRise, up: Side) -> Shape {
        var s = Shape(.stairs, p, p)
        (s.height, s.up) = (rise, up)
        let run = run ?? Double(s.risers - 1) * shortestTread, level = up == .east || up == .west
        s.setFrame(p, p + (level ? Point(run, width) : Point(width, run)))
        return s
    }

    /// The side the stairs climb toward, before any rotation.
    public var up: Side {
        get { [.north, .east, .south, .west][swing & 3] }
        set { swing = [.north, .east, .south, .west].firstIndex(of: newValue)! }
    }
    /// The last step up is onto the floor above, so there is one tread fewer than this.
    public var risers: Int { Swift.min(200, Swift.max(2, Int((height / Self.highestStep - 1e-6).rounded(.up)))) }
    public var run: Double { up == .east || up == .west ? width : depth }
    public var stepHeight: Double { height / Double(risers) }
    public var tread: Double { run / Double(risers - 1) }

    /// The two ends of a line across the stairs, `t` of the way from the foot (0) to the top (1).
    public func across(_ t: Double) -> (Point, Point) {
        let c = corners, k = [2, 3, 0, 1][swing & 3]
        let (p, q, r, s) = (c[k], c[(k + 1) % 4], c[(k + 2) % 4], c[(k + 3) % 4])
        return (p + (s - p) * t, q + (r - q) * t)
    }
    /// The middle of that line.
    public func path(_ t: Double) -> Point { let (p, q) = across(t); return (p + q) * 0.5 }
}
