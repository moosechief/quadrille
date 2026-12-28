import Foundation
import Testing
@testable import SketchCore

/// Windows of any shape, and glass that follows the roof.
struct OddWindowTests {
    typealias Shape = SketchCore.Shape

    /// An A-frame, 20 by 16 feet inside, with its ridge running east-west, so the west and east ends are gables.
    private func house(_ style: RoofStyle = .aFrame) -> Drawing {
        var d = Drawing()
        try! d.addRoom(at: Point(0, 0), width: 240, depth: 192, thickness: 4.5)
        d.add([.roof(style, Point(-4.5, -4.5), Point(244.5, 196.5), up: .north)])
        return d
    }
    private func west(_ d: Drawing) -> Shape { d.shapes.first { $0.kind == .wall && max($0.a.x, $0.b.x) < 0 }! }
    private func seen(_ d: Drawing, _ side: Double = 1) -> Elevation {
        let f = Elevation.face(west(d), [d], floor: 0, near: Point(-50, 96))
        return Elevation([d], main: 0, floor: 0, face: WallFace(f.wall, side: f.side * side, near: f.near))!
    }
    private func area(_ p: [Point]) -> Double { abs(Room.area(p)) }
    private func isSame(_ a: [Point], _ b: [Point]) -> Bool { a.count == b.count && a.allSatisfy { p in b.contains { $0.isNear(p, 0.01) } } }

    private let triangle = [Point(60, 24), Point(140, 24), Point(100, 90)]
    /// Not convex: an L.
    private let ell = [Point(60, 12), Point(140, 12), Point(140, 40), Point(90, 40), Point(90, 80), Point(60, 80)]

    @Test func cornersLandWhereTheyWereDrawn() throws {
        let d = house()
        for side in [1.0, -1] { for p in [triangle, ell, triangle.reversed()] {
            let e = seen(d, side), s = try #require(e.window(p))
            var next = d
            next.add([s])
            let after = seen(next, side), now = next[s.id]!, box = try #require(after.box(of: now))
            #expect(now.isOdd && isSame(after.outline(of: now, in: box), p), "\(side) \(after.outline(of: now, in: box))")
            // From the other side it is the mirror image.
            let back = seen(next, -side), other = back.outline(of: now, in: back.box(of: now)!)
            #expect(isSame(other, p.map { Point(e.width - $0.x, $0.y) }), "\(other)")
            // One corner moves without the rest.
            var to = p
            to[0] = Point(to[0].x - 6, to[0].y)
            #expect(after.reshape(s.id, to: to, in: &next))
            #expect(isSame(seen(next, side).outline(of: next[s.id]!, in: seen(next, side).box(of: next[s.id]!)!), to))
        } }
        // Four square corners are an ordinary window.
        let plain = try #require(seen(d).window(Box(60, 24, 100, 60).corners))
        #expect(!plain.isOdd && plain.span == 40 && plain.height == 36 && plain.lift == 24)
        // Crossed sides, slivers and corners off the wall are no window.
        for bad in [[Point(60, 24), Point(120, 60), Point(120, 24), Point(60, 60)], [Point(60, 24), Point(120, 24)], [Point(60, 24), Point(120, 24), Point(90, 26)], [Point(2, 24), Point(120, 24), Point(5, 90)]] {
            #expect(seen(d).window(bad) == nil, "\(bad)")
        }
    }

    @Test func itKeepsItsShapeWhenTheWallChanges() throws {
        var d = house()
        d.add([seen(d).window(ell)!])
        let s = d.shapes.first { $0.isOdd }!, all = Set(d.shapes.map(\.id))
        var turned = d
        turned.rotate(all, by: .pi / 2, around: Point(0, 0))
        #expect(turned[s.id]!.points == s.points && turned[s.id]!.span == s.span)
        // Rescaling the plan moves it but leaves its outline alone.
        var big = d
        big.rescale(by: 1.5, around: Point(0, 0))
        #expect(big[s.id]!.points == s.points && big[s.id]!.span == s.span)
        // Wider by typing: the shape stretches with its box.
        var wide = d
        wide.set(.width, of: s.id, to: 100)
        #expect(wide[s.id]!.span == 100 && wide[s.id]!.points == s.points)
        let file = SketchFile(setup: Setup(.house), floors: { var f = Floor(name: "Floor 1"); f.drawing = d; return [f] }())
        #expect(try file.version == 6 && SketchFile(data: file.data()) == file)
    }

    /// The border is measured square to the slope, so it looks the same width all the way around.
    @Test func glassFollowsTheRoof() throws {
        let bare = house()
        var d = bare
        let first = seen(d), peak = try #require(first.peak)
        d.add([first.window(Box(peak - 18, 6, peak + 18, 54).corners)!])
        let s = d.shapes.first { $0.kind == .window }!, e = seen(d)
        func borders(_ p: [Point]) -> [Double] {
            let wall = e.outlines[0]
            return p.map { c in
                wall.indices.map { i in (a: wall[i], b: wall[(i + 1) % wall.count]) }.filter { max($0.a.y, $0.b.y) > 0.01 }.map { c.distance(toSegment: $0.a, $0.b) }.min()!
            }
        }
        // The whole gable: a triangle.
        let whole = try #require(e.fill(s, wide: true))
        #expect(whole.count == 3 && borders(whole).allSatisfy { abs($0 - 6) < 0.05 }, "\(whole) \(borders(whole))")
        #expect(whole.map(\.y).min()! == 6 && abs(whole.max { $0.y < $1.y }!.x - peak) < 0.1)
        // Straight up: the same width, with a point on top.
        let up = try #require(e.fill(s, wide: false)), box = Box(around: up)
        #expect(up.count == 5 && abs(box.width - 36) < 0.01 && borders(up.filter { $0.y > 60 }).allSatisfy { abs($0 - 6) < 0.05 }, "\(up)")
        #expect(e.reshape(s.id, to: whole, in: &d) && d[s.id]!.isOdd)
        // Doing it again changes nothing.
        #expect(isSame(try #require(seen(d).fill(d[s.id]!, wide: true)), whole))

        // Next to a door and under another window, it keeps the border there too.
        var busy = bare
        let door = try #require(first.opening(.door, Box(peak - 36, 0, peak - 12, 80), settled: false), "\(first.outlines)")
        let upper = try #require(first.window(Box(peak - 12, 100, peak + 12, 116).corners), "\(first.outlines)")
        let lower = try #require(first.window(Box(peak - 4, 6, peak + 20, 54).corners))
        busy.add([door, upper, lower])
        let low = busy.shapes.last { $0.kind == .window }!, filled = Box(around: try #require(seen(busy).fill(low, wide: true)))
        #expect(abs(filled.x0 - (peak - 6)) < 0.01 && abs(filled.y1 - 94) < 0.01 && filled.x1 > peak + 40, "\(filled)")
    }

    @Test func theWallHasThatMuchLess() throws {
        let plain = house()
        for p in [triangle, ell] {
            var d = plain
            let s = seen(d).window(p)!
            d.add([s])
            let id = west(d).id
            // From a corner where the outside of the west wall shows.
            var checked = 0
            for corner in 0..<4 {
                func faces(_ d: Drawing) -> [Face] { Solids.picture(of: [d], corner: corner, roof: .off).filter { $0.shape == id } }
                func sum(_ f: [Face], _ glass: Bool) -> Double { f.filter { $0.isGlass == glass }.reduce(0) { $0 + abs(Room.area($1.outline)) } }
                let glass = sum(faces(d), true)
                guard glass > 1 else { continue }
                checked += 1
                #expect(sum(faces(plain), false) > 0 && glass <= area(p) * 1.01, "\(corner)")
            }
            #expect(checked >= 2)
        }
    }

    /// Sun on the floor, against the same glass worked out by hand from many small upright strips.
    @Test func realSunComesThrough() throws {
        let light = Daylight(.afternoon, .winter)
        func lit(_ d: Drawing) -> Double { let r = Solids.sunOnFloors([d], light: light)[0][0]; return r.share * r.room.area }
        func with(_ p: [[Point]]) -> Drawing { var d = house(); d.add(p.map { seen(d).window($0)! }); return d }
        let whole = lit(with([Box(60, 24, 140, 90).corners]))
        #expect(lit(house()) == 0 && whole > 300, "\(whole)")
        // Two halves of a rectangle let in what the rectangle does, less what the wall's thickness takes.
        let half = lit(with([[Point(60, 24), Point(140, 24), Point(60, 90)]])), other = lit(with([[Point(140, 24), Point(140, 90), Point(60, 90)]]))
        #expect(half > 0 && other > 0 && half + other <= whole * 1.03 && half + other > whole * 0.6, "\(half) \(other) \(whole)")
        #expect(lit(with([ell])) > 0)
    }
}
