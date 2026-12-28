import Foundation

public struct Floor: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var name: String
    public var drawing = Drawing()
    /// Added under the main floor, so in the ground.
    public var below = false
    public init(name: String, below: Bool = false) { (self.name, self.below) = (name, below) }

    /// By hand, so older files still open. Those say which floors are basements only by name.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        drawing = try c.decode(Drawing.self, forKey: .drawing)
        below = try c.decodeIfPresent(Bool.self, forKey: .below) ?? (name == "Basement" || name.hasPrefix("Lower "))
    }
}

/// What a .quadrille file holds: readable JSON, every length in inches.
public struct SketchFile: Codable, Equatable {
    /// Version 2 added stairs, version 3 roofs, version 4 ground marks, version 5 skylights, version 6 windows that aren't rectangles, and version 7 level places in the ground. A drawing without them is still written as version 1, so older copies can open it.
    public static let currentVersion = 7
    public var version = 1
    public var setup: Setup
    /// Lowest floor first.
    public var floors: [Floor]

    public init(setup: Setup, floors: [Floor]) {
        (self.setup, self.floors) = (setup, floors)
        if floors.contains(where: { $0.drawing.shapes.contains { $0.kind == .stairs } }) { version = 2 }
        if floors.contains(where: { $0.drawing.shapes.contains { $0.kind == .roof || $0.kind == .loft } }) { version = 3 }
        if floors.contains(where: { $0.drawing.hasGround }) { version = 4 }
        if floors.contains(where: { $0.drawing.shapes.contains { $0.kind == .skylight } }) { version = 5 }
        if floors.contains(where: { $0.drawing.shapes.contains(where: \.isOdd) }) { version = 6 }
        if floors.contains(where: { !$0.drawing.pads.isEmpty }) { version = 7 }
    }

    public enum Problem: LocalizedError {
        case newerVersion, damaged
        /// macOS shows this after "The document could not be opened."
        public var failureReason: String? {
            switch self {
            case .newerVersion: "This drawing was saved by a newer version of Quadrille."
            case .damaged: "This file is damaged or isn't a Quadrille drawing."
            }
        }
    }

    public func data() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    public init(data: Data) throws {
        struct Header: Decodable { var version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Problem.damaged }
        guard header.version <= Self.currentVersion else { throw Problem.newerVersion }
        guard let file = try? JSONDecoder().decode(SketchFile.self, from: data), !file.floors.isEmpty else { throw Problem.damaged }
        self = file
    }
}
