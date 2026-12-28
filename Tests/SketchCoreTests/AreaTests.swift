import Foundation
import Testing
@testable import SketchCore

@Suite struct AreaTests {
    private func words(_ s: String, _ x: Double, _ y: Double) -> SketchCore.Shape { Shape(text: s, at: Point(x - 20, y - 5), textSize: 10, size: Point(40, 10)) }
    private func area(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ style: LineStyle, _ kind: SketchCore.Shape.Kind = .rectangle) -> SketchCore.Shape {
        var s = Shape(kind, Point(x0, y0), Point(x1, y1))
        (s.style, s.height) = (style, 30)
        return s
    }
    /// A 20' x 16' room with a dining corner, a porch to the south and a garden all around.
    private func house() throws -> Drawing {
        var d = Drawing()
        try d.addRoom(at: Point(0, 0), width: 240, depth: 192, thickness: 4.5)
        d.add([words("Living", 60, 50), area(140, 100, 240, 192, .dashed), words("Dining", 190, 150), area(60, 196.5, 180, 270, .dashed), words("Porch", 120, 235),
               area(-200, -200, 440, 440, .dotted), words("Garden", -100, 0)])
        return d
    }

    @Test func wordsNameTheSmallestSpaceAroundThem() throws {
        let d = try house()
        #expect(d.rooms.map(\.name) == ["Living"])
        #expect(d.areas(beside: d.rooms).map(\.name) == ["Dining", "Porch", "Garden"])
        // An outline traced along the walls of a room doesn't take its name away.
        var e = Drawing()
        try e.addRoom(at: Point(0, 0), width: 100, depth: 100, thickness: 4.5)
        e.add([area(0, 0, 100, 100, .dashed), words("Den", 50, 50)])
        #expect(e.rooms.map(\.name) == ["Den"] && e.areas(beside: e.rooms).map(\.name) == ["Den"])
        // Solid shapes and lines never name anything.
        e.shapes[4].style = .solid
        #expect(e.areas(beside: e.rooms).isEmpty)
        #expect(abs(area(0, 0, 100, 50, .dotted, .ellipse).size - .pi * 1250) < 1e-6)
    }

    @Test func areasLieUnderEverythingWhenPicked() throws {
        let d = try house()
        func hit(_ x: Double, _ y: Double) -> SketchCore.Shape? { d.hit(Point(x, y), slop: 2, areas: true) }
        #expect(hit(200, 120)?.id == d.shapes[5].id && hit(100, 220)?.id == d.shapes[7].id)
        #expect(hit(-150, 300)?.style == .dotted && hit(100, 120) == nil && hit(-200, 10)?.style == .dotted)
        #expect(hit(-2, 100)?.kind == .wall && hit(190, 150)?.kind == .text)
        // Elsewhere a broken outline is only a look.
        #expect(d.hit(Point(100, 120), slop: 2)?.style == .dotted)
    }

    @Test func areasAreFlat() throws {
        let d = try house(), dining = d.shapes[5].id, porch = d.shapes[7].id, garden = d.shapes[9].id
        for corner in 0..<4 {
            let s = Solids.standing([d], corner: corner)
            let ground = try #require(s.faces.first { $0.isGround }).points[0].z
            for (id, z) in [(dining, 0), (porch, 0), (garden, ground)] {
                let mine = s.faces.filter { $0.shape == id }
                #expect(!mine.isEmpty && mine.allSatisfy { $0.mark != nil && $0.points.allSatisfy { abs($0.z - z) < 1e-9 } })
            }
            // The porch has a floor of its own; the dining corner is on the room's, and the garden has none.
            let tops = s.faces.filter { $0.mark == nil && !$0.isGround && $0.isLevelGround && abs($0.points[0].z) < 1e-9 }
            #expect(Set(tops.map(\.shape)).count == 2)
            // Without areas they stand up as shapes, as on any other kind of paper.
            let plain = Solids.standing([d], corner: corner, areas: false)
            #expect(plain.faces.contains { $0.shape == dining && $0.points.contains { $0.z == 30 } } && !plain.faces.contains { $0.mark != nil })
        }
        // Landscape by itself still has ground to lie on.
        var yard = Drawing()
        yard.add([area(0, 0, 300, 200, .dotted)])
        #expect(Solids.picture(of: [yard], corner: 1).contains { $0.isGround })
        // Upstairs, it still lies on the ground.
        let two = Solids.standing([d, yard], corner: 0), low = two.faces.first { $0.isGround }!.points[0].z
        #expect(two.faces.filter { $0.shape == yard.shapes[0].id }.flatMap(\.points).allSatisfy { $0.z == low })
    }

    @Test func namesLieWhereTheyAreWritten() throws {
        let d = try house()
        for corner in 0..<4 {
            let faces = Solids.scene(of: [d], corner: corner).faces, ground = try #require(faces.first { $0.isGround }).points[0].z
            #expect(Set(faces.compactMap(\.name?.text)) == ["Living", "Dining", "Porch", "Garden"])
            for f in faces {
                guard let n = f.name else { continue }
                // They read left to right, never backward, on their own floor.
                let r = Face.project(n.right), v = Face.project(n.down)
                #expect(r.x > 0 && r.cross(v) > 0)
                #expect(f.points.allSatisfy { abs($0.z - (n.text == "Garden" ? ground : 0)) < 1e-9 })
                // In the middle of where the words were written.
                let c = n.corner + n.right * 20 + n.down * 5, w = d.shapes.first { $0.text == n.text }!.center
                let turned = [w, Point(w.y, -w.x), Point(-w.x, -w.y), Point(-w.y, w.x)][corner]
                #expect(Point(c.x, c.y).isNear(turned, 1e-6))
            }
        }
        #expect(!Solids.scene(of: [d], corner: 0, names: false).faces.contains { $0.name != nil })
        // Walls in front are drawn after the words, so they cover them.
        let faces = Solids.scene(of: [d], corner: 0).faces, dining = try #require(faces.lastIndex { $0.name?.text == "Dining" })
        let c = Face.project(Point3(190, 150, 0))
        #expect(faces[dining...].contains { !$0.isInk && Shape(polygon: $0.outline).contains(c, slop: 0) })
    }
}
