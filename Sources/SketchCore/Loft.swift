import Foundation

// A floor inside an A-frame. It fits itself between the slopes, so only its two ends along the ridge are anyone's choice.

extension Shape {
    /// What can be dragged: corners, but only the two ends of a loft.
    public var handles: [Point] {
        if kind == .grade { return [] }  // it moves whole
        guard kind == .loft else { return corners }
        let f = RoofFrame(self, plate: 0)
        return [f.at(-f.half.s, 0), f.at(f.half.s, 0)]
    }

    /// The edges across those ends.
    public var loftEnds: [(Point, Point)] {
        guard kind == .loft else { return [] }
        let f = RoofFrame(self, plate: 0)
        return [-f.half.s, f.half.s].map { (f.at($0, -f.half.t), f.at($0, f.half.t)) }
    }

    /// Clear length along the ridge.
    public var loftLength: Double { ridgeIsLevel ? width : depth }

    /// A floor between two places along an A-frame's ridge.
    fileprivate mutating func fitLoft(_ f: RoofFrame, _ lo: Double, _ hi: Double, _ inner: Double) {
        let c = f.at((lo + hi) / 2, 0), s = (hi - lo) / 2, half = f.shape.ridgeIsLevel ? Point(s, inner) : Point(inner, s)
        guard !(c - half).isNear(a, 1e-6) || !(c + half).isNear(b, 1e-6) || rotation != f.shape.rotation || swing != f.shape.swing || host != f.shape.id else { return }
        (a, b, rotation, swing, host) = (c - half, c + half, f.shape.rotation, f.shape.swing, f.shape.id)
    }
}

extension Drawing {
    /// Low walls along one end of a loft, on the loft itself.
    public func railings(of loft: Shape, end: Int) -> Set<UUID> {
        guard loft.kind == .loft else { return [] }
        let e = loft.loftEnds[end], h = loft.handles, u = (h[1 - end] - h[end]) * (1 / loft.loftLength), half = (e.1 - e.0).length / 2
        return Set(shapes.filter { w in
            w.kind == .wall && w.height <= 48 && [w.a, w.b].allSatisfy {
                let d = $0 - h[end], along = d.dot(u)
                return along > -1 && along < w.thickness / 2 + 3 && abs(d.cross(u)) < half + 24
            }
        }.map(\.id))
    }
}

extension RoofFrame {
    /// Which end of an A-frame a wall closes, if either.
    func end(of w: Shape) -> Double? {
        let (p, q) = (local(w.a), local(w.b))
        guard w.kind == .wall, w.length > 0, abs(p.t - q.t) > 0.9 * w.length, covers(w.center), abs(p.s) > half.s - w.thickness - 6 else { return nil }
        return p.s > 0 ? 1 : -1
    }

    /// How far a floor can reach along the ridge: to the inside of the end walls.
    func room(in d: Drawing) -> (lo: Double, hi: Double) {
        var r = (lo: -half.s, hi: half.s)
        for w in d.shapes {
            guard let e = end(of: w) else { continue }
            let s = local(w.center).s
            if e > 0 { r.hi = min(r.hi, s - w.thickness / 2) } else { r.lo = max(r.lo, s + w.thickness / 2) }
        }
        return r
    }

    /// Half the clear width of a floor this high above the A-frame's foot.
    func inner(_ level: Double) -> Double { half.t - level / shape.pitch }
}

extension Solids {
    /// The A-frames a floor is inside of, with the clear half width there and how far it can reach.
    private static func around(_ house: [Drawing], floor i: Int) -> [(frame: RoofFrame, inner: Double, room: (lo: Double, hi: Double))] {
        let z = levels(house).levels
        return (0..<i).flatMap { j in
            house[j].shapes.filter { $0.kind == .roof && $0.roof == .aFrame && $0.isDrawable && $0.pitch > 0 }.map { r in
                let f = RoofFrame(r, plate: 0)
                return (f, f.inner(z[i] - z[j]), f.room(in: house[j]))
            }
        }
    }

    /// Whole floors for one that was just added, one in each A-frame it is inside of.
    public static func lofts(_ house: [Drawing], floor i: Int) -> [Shape] {
        guard house.indices.contains(i) else { return [] }
        return around(house, floor: i).filter { $0.inner >= 18 && $0.room.hi - $0.room.lo > 24 }.map {
            var s = Shape(.loft, Point(0, 0), Point(1, 1))
            s.fitLoft($0.frame, $0.room.lo, $0.room.hi, $0.inner)
            return s
        }
    }

    /// Keeps every loft between its slopes. An end at an end wall stays there when that moves; an open end stays where it was put.
    public static func fitLofts(_ house: [Drawing], from old: [Drawing], rescaled: Bool = false) -> [Drawing] {
        var out = house
        let before = old.flatMap { d in d.shapes.map { ($0.id, ($0, d)) } }
        func was(_ id: UUID) -> (Shape, Drawing)? { before.first { $0.0 == id }?.1 }
        for i in house.indices {
            let frames = around(house, floor: i)
            for k in house[i].shapes.indices where house[i].shapes[k].kind == .loft {
                let now = house[i].shapes[k]
                guard let (f, inner, room) = frames.first(where: { $0.frame.shape.id == now.host }) else { continue }
                func along(_ s: Shape, _ f: RoofFrame) -> (lo: Double, hi: Double) {
                    let e = s.handles.map { f.local($0).s }
                    return (min(e[0], e[1]), max(e[0], e[1]))
                }
                var (lo, hi) = along(now, f)
                if now.ridgeIsLevel != f.shape.ridgeIsLevel {
                    (lo, hi) = room
                } else if let (then, _) = was(now.id), let (r, d) = was(f.shape.id), r.roof == .aFrame, rescaled || then == now {
                    let g = RoofFrame(r, plate: 0), had = g.room(in: d), e = along(then, g)
                    // Moved as a whole, the A-frame takes its loft along.
                    if !rescaled, abs(g.half.s - f.half.s) < 0.01 { (lo, hi) = e }
                    if abs(e.lo - had.lo) < 0.5 { lo = room.lo }
                    if abs(e.hi - had.hi) < 0.5 { hi = room.hi }
                }
                lo = max(room.lo, min(lo, room.hi - 12))
                hi = min(room.hi, max(hi, lo + 12))
                if lo - room.lo < 3 { lo = room.lo }
                if room.hi - hi < 3 { hi = room.hi }
                out[i].shapes[k].fitLoft(f, lo, hi, max(inner, 6))
            }
            // A house whose upper floor was added first gets its loft when the roof becomes an A-frame.
            if house[i].shapes.isEmpty {
                out[i].shapes += lofts(house, floor: i).filter { s in was(s.host!).map { $0.0.roof != .aFrame } ?? true }
            }
        }
        return out
    }

    /// The ends of a loft that stop short of the end walls, to look over.
    public static func openEnds(_ house: [Drawing], floor i: Int, of s: Shape) -> [Bool] {
        guard let (f, _, room) = around(house, floor: i).first(where: { $0.frame.shape.id == s.host }) else { return [false, false] }
        return s.handles.map { let x = f.local($0).s; return x > room.lo + 1 && x < room.hi - 1 }
    }

    /// Where walls inside an A-frame catch: where the slope meets the floor, at the end walls below and just inside an open edge.
    public static func loftGuides(_ house: [Drawing], floor i: Int, thickness: Double) -> (corners: [Point], edges: [(Point, Point)]) {
        var corners: [Point] = [], edges: [(Point, Point)] = []
        for (f, inner, room) in around(house, floor: i) where inner > 6 {
            var places = [room.lo - thickness / 2, room.hi + thickness / 2]
            for s in house[i].shapes where s.kind == .loft && s.host == f.shape.id {
                for (p, open) in zip(s.handles, openEnds(house, floor: i, of: s)) where open {
                    let x = f.local(p).s
                    places.append(x + (x > f.local(s.center).s ? -1 : 1) * thickness / 2)
                }
            }
            corners += places.flatMap { [f.at($0, -inner), f.at($0, inner)] }
            edges += places.map { (f.at($0, -inner), f.at($0, inner)) } + [-inner, inner].map { (f.at(room.lo, $0), f.at(room.hi, $0)) }
        }
        return (corners, edges)
    }

    /// The A-frame standing on a lower floor that is around `p` on this one.
    public static func aFrame(_ house: [Drawing], over p: Point, floor i: Int) -> (floor: Int, roof: Shape)? {
        guard let hit = around(house, floor: i).first(where: { abs($0.frame.local(p).t) < $0.inner && abs($0.frame.local(p).s) < $0.frame.half.s }) else { return nil }
        return house.firstIndex { $0[hit.frame.shape.id] != nil }.map { ($0, hit.frame.shape) }
    }
}
