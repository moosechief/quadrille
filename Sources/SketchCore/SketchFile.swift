import Foundation

public struct Floor: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var name: String
    public var drawing = Drawing()
    public init(name: String) { self.name = name }
}

/// What a .quadrille file holds: readable JSON, every length in inches.
public struct SketchFile: Codable, Equatable {
    public static let currentVersion = 1
    public var version = currentVersion
    public var setup: Setup
    /// Lowest floor first.
    public var floors: [Floor]

    public init(setup: Setup, floors: [Floor]) { (self.setup, self.floors) = (setup, floors) }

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
