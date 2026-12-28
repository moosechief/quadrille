import Foundation

/// Where the real sun is at a named time, for a house at some latitude that may not face north.
public struct Daylight: Equatable {
    public enum Time: String, CaseIterable { case morning, midday, afternoon }
    public enum Season: String, CaseIterable {
        case summer, between = "spring or fall", winter
        /// How far the sun is toward the summer side of the equator, in degrees.
        var tilt: Double { self == .summer ? 23.44 : self == .winter ? -23.44 : 0 }
    }

    public var time: Time
    public var season: Season
    /// Degrees north; negative is south. Kept where the sun rises and sets every day of the year.
    public var latitude: Double
    /// How far true north is turned clockwise from the top of the page, in degrees.
    public var north: Double

    public init(_ time: Time, _ season: Season, latitude: Double = 40, north: Double = 0) {
        (self.time, self.season, self.north) = (time, season, north)
        self.latitude = min(max(latitude, -60), 60)
    }

    /// Toward the sun, as (east, north, up). Morning and afternoon are halfway between noon and sunrise or sunset.
    private var compass: (east: Double, north: Double, up: Double) {
        let lat = latitude * .pi / 180, tilt = season.tilt * (latitude < 0 ? -1 : 1) * .pi / 180
        let halfDay = acos(-tan(lat) * tan(tilt)), hour = time == .midday ? 0 : halfDay / 2 * (time == .morning ? -1 : 1)
        return (-cos(tilt) * sin(hour), cos(lat) * sin(tilt) - sin(lat) * cos(tilt) * cos(hour), sin(lat) * sin(tilt) + cos(lat) * cos(tilt) * cos(hour))
    }

    /// Toward the sun on the page: x right, y down, z up.
    var sun: Point3 {
        let c = compass, a = north * .pi / 180
        return Point3(c.east * cos(a) + c.north * sin(a), c.east * sin(a) - c.north * cos(a), c.up)
    }

    /// Degrees above the horizon.
    public var height: Double { asin(min(1, compass.up)) * 180 / .pi }
    /// Compass bearing in degrees, clockwise from true north.
    public var bearing: Double { (atan2(compass.east, compass.north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360) }
}

extension Solids {
    /// How much of each room's floor is in direct sun, from 0 to 1, counting doors as open. One list for each floor shown.
    public static func sunOnFloors(_ house: [Drawing], only: Int? = nil, light: Daylight, main: Int = 0) -> [[(room: Room, share: Double)]] {
        let s = standing(house, only: only, corner: 0, light: light, main: main), n = 30
        return zip(s.closed, s.bases).map { d, base in
            d.rooms.map { r in
                var (all, lit) = (0, 0)
                for i in 0..<n {
                    for j in 0..<n {
                        let p = Point(r.min.x + r.width * (Double(i) + 0.5) / Double(n), r.min.y + r.depth * (Double(j) + 0.5) / Double(n))
                        guard r.contains(p) else { continue }
                        all += 1
                        if !(s.blocks + s.roofBlocks + s.earthBlocks).contains(where: { $0.stops(Point3(p, base + 0.02), toward: s.sun) }) { lit += 1 }
                    }
                }
                return (r, all > 0 ? Double(lit) / Double(all) : 0)
            }
        }
    }
}

extension Block {
    /// Whether a ray from `p` passes through.
    func stops(_ p: Point3, toward sun: Point3) -> Bool {
        var (near, far) = (max(0, (from - p.z) / sun.z), (to - p.z) / sun.z)
        let way = Room.area(loop) > 0 ? 1.0 : -1
        for i in loop.indices {
            let side = (loop[(i + 1) % loop.count] - loop[i]) * way
            let start = side.cross(Point(p.x, p.y) - loop[i]), slope = side.cross(Point(sun.x, sun.y))
            if abs(slope) < 1e-12 { if start < 0 { return false } } else if slope > 0 { near = max(near, -start / slope) } else { far = min(far, -start / slope) }
        }
        for h in cuts {
            let start = h(p), slope = h.n.dot(sun)
            if abs(slope) < 1e-12 { if start > 0 { return false } } else if slope > 0 { far = min(far, -start / slope) } else { near = max(near, -start / slope) }
        }
        return far > near
    }
}
