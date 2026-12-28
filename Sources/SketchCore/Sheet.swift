import Foundation

/// One side of a plane: the points where this is zero or less.
struct Half {
    var n: Point3
    var c: Double
    init(_ n: Point3, _ c: Double) { (self.n, self.c) = (n, c) }
    init(_ n: Point3, through p: Point3) { self.init(n, n.dot(p)) }
    func callAsFunction(_ p: Point3) -> Double { n.dot(p) - c }
    static prefix func - (h: Half) -> Half { Half(h.n * -1, -h.c) }
}

/// A flat convex piece that can be cut up, remembering which of its sides are real edges to draw.
struct Sheet {
    var points: [Point3]
    var edges: [Bool]
    static let tolerance = 1e-5

    /// The parts beyond a plane and within it. `edge` says whether the cut shows as a line.
    func cut(_ h: Half, edge: Bool) -> (beyond: Sheet?, within: Sheet?) {
        let d = points.map { h($0) }, side = d.map { $0 > Self.tolerance ? 1 : $0 < -Self.tolerance ? -1 : 0 }
        if !side.contains(1) { return (nil, self) }
        if !side.contains(-1) { return (self, nil) }
        var a = Sheet(points: [], edges: []), b = a
        for i in points.indices {
            let j = (i + 1) % points.count, (s, t) = (side[i], side[j]), e = edges[i]
            if s >= 0 { a.points.append(points[i]); a.edges.append(s == 0 && t < 0 ? edge : e) }
            if s <= 0 { b.points.append(points[i]); b.edges.append(s == 0 && t > 0 ? edge : e) }
            if s * t < 0 {
                let m = points[i] + (points[j] - points[i]) * (d[i] / (d[i] - d[j]))
                a.points.append(m); a.edges.append(t > 0 ? e : edge)
                b.points.append(m); b.edges.append(t < 0 ? e : edge)
            }
        }
        return (a.points.count > 2 ? a : nil, b.points.count > 2 ? b : nil)
    }

    func within(_ halves: [Half], edge: Bool = true) -> Sheet? {
        halves.reduce(Optional(self)) { $0?.cut($1, edge: edge).within }
    }

    /// What is left after taking out a convex region, with lines drawn only where it really was cut.
    func minus(_ region: [Half], edge: Bool = true) -> [Sheet] {
        var rest = self, out: [Sheet] = []
        for h in region {
            let (beyond, within) = rest.cut(h, edge: false)
            guard let within else { return [self] }
            if let beyond { out.append(beyond) }
            rest = within
        }
        return edge ? out.map { $0.lined(along: rest) } : out
    }

    /// Turns the stretches of this piece's sides that touch `o` into real edges.
    private func lined(along o: Sheet) -> Sheet {
        var out = Sheet(points: [], edges: [])
        for i in points.indices {
            let p = points[i], d = points[(i + 1) % points.count] - p, long = d.dot(d).squareRoot()
            guard long > 1e-9 else { continue }
            let u = d * (1 / long)
            var spans: [(Double, Double)] = []
            for k in o.points.indices {
                let (q, r) = (o.points[k] - p, o.points[(k + 1) % o.points.count] - p), (a, b) = (q.dot(u), r.dot(u))
                let (x, y) = (q - u * a, r - u * b)
                if x.dot(x) < 1e-6, y.dot(y) < 1e-6 {
                    let (lo, hi) = (max(0, min(a, b)), min(long, max(a, b)))
                    if hi - lo > 1e-3 { spans.append((lo, hi)) }
                }
            }
            let stops = ([0] + spans.flatMap { [$0.0, $0.1] }.filter { $0 > 1e-3 && $0 < long - 1e-3 }.sorted() + [long])
            for (a, b) in zip(stops, stops.dropFirst()) where b - a > 1e-6 {
                out.points.append(p + u * a)
                out.edges.append(edges[i] || spans.contains { $0.0 < (a + b) / 2 && (a + b) / 2 < $0.1 })
            }
        }
        return out
    }

    /// The outside of an upright block, cut down to what lies within some planes. Cut faces are left open.
    static func solid(_ loop: [Point], _ from: Double, _ to: Double, _ halves: [Half]) -> [Sheet] {
        var all = [loop.map { Point3($0, from) }, loop.map { Point3($0, to) }]
        for i in loop.indices {
            let (p, q) = (loop[i], loop[(i + 1) % loop.count])
            all.append([Point3(p, from), Point3(q, from), Point3(q, to), Point3(p, to)])
        }
        return all.compactMap { Sheet(points: $0, edges: $0.map { _ in false }).within(halves) }
    }
}
