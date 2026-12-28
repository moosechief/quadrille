import Foundation
import Testing
@testable import SketchCore

/// Skylights belong to a slope of a roof, let the sun in, and go where the roof goes.
struct SkylightTests {
    typealias Shape = SketchCore.Shape

    /// A 20 by 16 foot house inside, with the ridge running east-west unless told otherwise.
    private func house(_ style: RoofStyle, up: Side = .north) -> Drawing {
        var d = Drawing()
        try! d.addRoom(at: Point(0, 0), width: 240, depth: 192, thickness: 4.5)
        d.add([.roof(style, Point(-4.5, -4.5), Point(244.5, 196.5), up: up)])
        return d
    }
    private func roof(_ d: Drawing) -> Shape { d.shapes.first { $0.kind == .roof }! }
    private func light(_ d: Drawing) -> Shape? { d.shapes.first { $0.kind == .skylight } }
    /// The house after a change, as the editor leaves it.
    private func changed(_ old: Drawing, rescaled: Bool = false, _ change: (inout Drawing) -> Void) -> Drawing {
        var d = old
        change(&d)
        return Solids.fitSkylights([d], from: [old], rescaled: rescaled)[0]
    }

    @Test func aClickPutsOneInTheSlopeOverhead() throws {
        for (style, stretch) in [(RoofStyle.gable, 1.25.squareRoot()), (.aFrame, 2), (.hip, 1.25.squareRoot()), (.shed, 1.0625.squareRoot()), (.flat, 1)] {
            let d = house(style), s = try #require(Solids.skylight([d], floor: 0, at: Point(120, 150), grid: 1))
            #expect(s.host == roof(d).id && s.span == 24 && s.height == 48)
            // Its real length runs up the slope, so it looks shorter from above.
            #expect(abs(s.width - 24) < 0.01 && abs(s.depth - 48 / stretch) < 0.01, "\(style)")
            #expect((s.center - Point(120, 150)).length < 1.5, "\(style) \(s.center)")
        }
        #expect(Solids.skylight([house(.gable)], floor: 0, at: Point(500, 500), grid: 1) == nil)
        // Near the ridge or the walls it moves over to where it fits.
        let d = house(.gable), high = try #require(Solids.skylight([d], floor: 0, at: Point(120, 97), grid: 1)), low = try #require(Solids.skylight([d], floor: 0, at: Point(1, 195), grid: 1))
        #expect(high.a.y >= 95.99 && low.b.y <= 196.51 && low.a.x >= -4.51)
        // Under the pointed end of a hip roof too.
        let hip = try #require(Solids.skylight([house(.hip)], floor: 0, at: Point(4, 96), grid: 1))
        #expect(hip.up == .east && RoofFrame(roof(house(.hip)), plate: 0).sides.first { $0.up == .east }!.holds(Box(100.5 + hip.along - 12, hip.lift, 100.5 + hip.along + 12, hip.lift + 48)), "\(hip)")
    }

    @Test func itGoesWhereTheRoofGoes() throws {
        var d = house(.gable)
        d.add([Solids.skylight([d], floor: 0, at: Point(60, 150), grid: 1)!])
        let was = light(d)!, id = roof(d).id
        // Moved and turned with the whole house.
        let all = Set(d.shapes.map(\.id))
        let moved = changed(d) { $0.move(all, by: Point(30, -12)) }
        #expect((light(moved)!.center - was.center - Point(30, -12)).length < 0.01)
        let turned = changed(d) { $0.rotate(all, by: .pi / 6, around: Point(0, 0)) }
        #expect((light(turned)!.center - was.center.rotated(by: .pi / 6)).length < 0.01 && abs(light(turned)!.rotation - .pi / 6) < 1e-9)
        // A steeper roof keeps its real size and how far up it is.
        let steep = changed(d) { $0.update([id]) { $0.pitch = 1 } }
        #expect(light(steep)!.height == 48 && light(steep)!.lift == was.lift && abs(light(steep)!.depth - 48 / 2.0.squareRoot()) < 0.01 && abs(light(steep)!.center.x - was.center.x) < 0.01)
        // A longer house leaves it where it was.
        let east = d.shapes.first { $0.kind == .wall && min($0.a.x, $0.b.x) > 240 }!
        let longer = changed(d) { $0.move([east.id], by: Point(60, 0)) }
        #expect(roof(longer).width > 300 && (light(longer)!.center - was.center).length < 0.01)
        // With the ridge the other way, it is in the slope that is over it now.
        let across = changed(d) { $0.update([id]) { $0.up = .east } }
        #expect(light(across)!.up == .east && (light(across)!.center - was.center).length < 24)
        // Rescaling moves it but keeps its size.
        let half = changed(d, rescaled: true) { $0.rescale(by: 1.5, around: Point(0, 0)) }
        #expect(light(half)!.span == 24 && light(half)!.height == 48 && (light(half)!.center - was.center * 1.5).length < 8)
        // Without the roof there is nothing to hold it.
        #expect(light(changed(d) { $0.delete([id]) }) == nil)
        // Pulled bigger on the plan, it is measured along the slope.
        let pulled = changed(d) { $0.moveCorner(2, of: was.id, to: was.b + Point(12, 0)) }
        #expect(abs(light(pulled)!.span - 36) < 0.01 && abs(light(pulled)!.height - 48) < 0.01)
        // It saves, and older copies are told they can't open it.
        let file = SketchFile(setup: Setup(.house), floors: { var f = Floor(name: "Floor 1"); f.drawing = d; return [f] }())
        #expect(try file.version == 5 && SketchFile(data: file.data()) == file)
    }

    @Test func facingASlope() throws {
        var d = house(.gable)
        d.add([Solids.skylight([d], floor: 0, at: Point(60, 150), grid: 1)!])
        let s = light(d)!, face = try #require(Solids.slope([d], floor: 0, at: Point(60, 150)))
        let e = try #require(Elevation([d], main: 0, floor: 0, face: face)), long = 100.5 * 1.25.squareRoot()
        #expect(e.title == "South slope" && e.isSlope && e.isOutside && abs(e.width - 249) < 0.01 && abs(e.height - long) < 0.01)
        // From outside in the south, west is to the left; from inside it is the other way.
        let b = try #require(e.box(of: s))
        #expect(abs(b.x0 - 52.5) < 1.1 && b.height == 48)
        let back = try #require(Elevation([d], main: 0, floor: 0, face: WallFace(face.wall, side: -1, slope: face.slope)))
        #expect(abs(back.box(of: s)!.x1 - (249 - b.x0)) < 0.01)
        for view in [e, back] {
            var next = d
            let to = Box(150, 40, 180, 90)
            view.put(s.id, at: to, in: &next)
            let there = view.box(of: next[s.id]!)!
            #expect(abs(there.x0 - 150) < 0.01 && abs(there.y1 - 90) < 0.01 && there.width == 30)
            #expect(Solids.fitSkylights([next], from: [d]) == [next])
        }
        #expect(!e.holds(b.moved(0, 80)) && e.holds(e.fit(b.moved(0, 80), from: b)))
        let around = Elevation.neighbors([d], main: 0, floor: 0, of: face)
        #expect(around.count == 2 && Elevation([d], main: 0, floor: 0, face: around[1])?.title == "North slope")
        let hip = house(.hip), first = try #require(Solids.slope([hip], floor: 0, at: Point(120, 180)))
        #expect(Elevation.neighbors([hip], main: 0, floor: 0, of: first).compactMap { Elevation([hip], main: 0, floor: 0, face: $0)?.title } == ["South slope", "West slope", "North slope", "East slope"])
    }

    /// Sun on the floor through a skylight, against what it should be: its opening, seen from the sun, laid out on the floor.
    @Test func realSunComesThrough() throws {
        let noon = Daylight(.midday, .summer)
        func lit(_ d: Drawing) -> Double { let r = Solids.sunOnFloors([d], light: noon)[0][0]; return r.share * r.room.area }
        for (style, at) in [(RoofStyle.gable, Point(120, 150)), (.flat, Point(120, 120)), (.aFrame, Point(120, 130))] {
            var d = house(style)
            #expect(lit(d) == 0, "\(style)")
            let s = Solids.skylight([d], floor: 0, at: at, size: Point(48, 48), grid: 1)!
            d.add([s])
            let f = RoofFrame(roof(d), plate: 96), o = f.opening(s)!, sun = noon.sun
            // Light has to clear the opening's lower edge outside and its upper edge inside, so its depth takes some away.
            let open = 48 * 48 * o.out.dot(sun) / sun.z, up = o.corners[3] - o.corners[0], slant = abs(sun.dot(up * (1 / 48))) / o.out.dot(sun)
            let expected = open * max(0, 1 - slant * roof(d).thickness / 48)
            #expect(abs(lit(d) - expected) < 0.15 * expected + 60, "\(style): \(lit(d)), expected \(expected)")
        }
        // Several, side by side, each let in as much.
        var d = house(.gable)
        d.add([Solids.skylight([d], floor: 0, at: Point(60, 150), grid: 1)!])
        let one = lit(d)
        d.add([Solids.skylight([d], floor: 0, at: Point(120, 150), grid: 1)!, Solids.skylight([d], floor: 0, at: Point(180, 150), grid: 1)!])
        #expect(one > 0 && abs(lit(d) - 3 * one) < 0.2 * 3 * one)
    }

    @Test func itShowsAsGlassWithTheRoofOn() throws {
        var d = house(.gable)
        let s = Solids.skylight([d], floor: 0, at: Point(60, 150), grid: 1)!
        let before = Solids.picture(of: [d], corner: 0, roof: .on)
        d.add([s])
        func glass(_ v: RoofView, _ corner: Int = 0) -> Double {
            Solids.picture(of: [d], corner: corner, roof: v).filter { $0.shape == s.id }.reduce(0) { sum, f in
                #expect(f.isGlass)
                return sum + abs(Room.area(f.outline))
            }
        }
        let c = RoofFrame(roof(d), plate: 96).opening(s)!.corners.map(Face.project)
        #expect(abs(glass(.on) - abs(Room.area(c))) < 0.5 && glass(.off) == 0)
        // The roof around it is that much smaller, not covered up. Its underside is out of sight.
        func top(_ f: [Face]) -> Double { f.filter { $0.shape == roof(d).id && $0.normal.z > 0.8 }.reduce(0) { $0 + abs(Room.area($1.outline)) } }
        #expect(abs(top(before) - top(Solids.picture(of: [d], corner: 0, roof: .on)) - abs(Room.area(c))) < 0.5)
    }

    @Test func notWhereAnotherRoofCovers() throws {
        var d = house(.gable)
        // A lower wing running into the south side. Its slopes go on under the main roof.
        d.add([.roof(.gable, Point(60, 96), Point(180, 340), up: .east)])
        #expect(Solids.skylight([d], floor: 0, at: Point(90, 280), grid: 1)?.up == .east)
        #expect(Solids.slope([d], floor: 0, at: Point(90, 110))?.wall == roof(d).id)
        #expect(Solids.skylight([d], floor: 0, at: Point(75, 165), grid: 1) == nil)
    }

    @Test func fromALoftTheAFrameAroundYouCounts() throws {
        let d = house(.aFrame)
        var house = [d, Drawing()]
        house[1].add(Solids.lofts(house, floor: 1))
        let s = try #require(Solids.skylight(house, floor: 1, at: Point(120, 80), grid: 1))
        house[1].add([s])
        #expect(s.host == roof(d).id && Solids.fitSkylights(house, from: house) == house)
        let e = try #require(Elevation(house, main: 0, floor: 1, face: Solids.slope(house, floor: 1, at: Point(120, 80))!))
        #expect(e.openings.map(\.id) == [s.id] && e.levels.count == 1 && abs(e.levels[0].top - 108 * 2 / 3.0.squareRoot()) < 0.1)
        // Changed to a gable, the roof is out of the loft's reach, and the skylight stays with it.
        var low = house
        low[0].update([roof(d).id]) { $0.setRoof(.gable) }
        let after = Solids.fitSkylights(low, from: house)
        #expect(light(after[1]) == nil && light(after[0])?.id == s.id)
    }
}
