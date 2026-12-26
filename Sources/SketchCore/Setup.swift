import Foundation

// The case names below are written into files, so don't rename them. `title` is free to change.

public enum Paper: String, Codable, CaseIterable {
    case square, dot, isometric
    public var title: String { rawValue.capitalized }
}

/// Whether unsettled shapes look hand-drawn.
public enum Look: String, Codable, CaseIterable {
    case asMarked, rough, clean
    public var title: String {
        switch self {
        case .asMarked: "Rough until settled"
        case .rough: "All hand-drawn"
        case .clean: "All clean"
        }
    }
}

/// The settings a new drawing starts with. Each project type is a bundle of defaults;
/// any of them can be changed before starting, and units and paper at any time after.
public struct Setup: Codable, Equatable {
    public enum Project: String, Codable, CaseIterable { case house, circuit, parts, blank }

    public var project: Project
    public var units: UnitSystem
    public var paper: Paper
    public var wallThickness = 4.5
    public var look = Look.asMarked
    /// Shows every shape's sizes, not only the ones marked.
    public var showSizes = false
    /// For real sunlight in the 3/4 view: degrees north of the equator, and how far true north is turned clockwise from the top of the page.
    public var latitude = 40.0
    public var north = 0.0

    public init(_ project: Project) {
        self.project = project
        units = project == .circuit ? .decimal : .imperial
        paper = project == .circuit ? .dot : .square
    }

    /// By hand, so files saved before a setting existed still open.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Project.self, forKey: .project))
        units = try c.decode(UnitSystem.self, forKey: .units)
        paper = try c.decode(Paper.self, forKey: .paper)
        wallThickness = try c.decodeIfPresent(Double.self, forKey: .wallThickness) ?? 4.5
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? .asMarked
        showSizes = try c.decodeIfPresent(Bool.self, forKey: .showSizes) ?? false
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude) ?? 40
        north = try c.decodeIfPresent(Double.self, forKey: .north) ?? 0
    }

    public var hasWalls: Bool { project == .house }

    /// The size one square starts at, in inches.
    public var square: Double {
        switch (project, units) {
        case (.circuit, .metric): 1 / 25.4
        case (.circuit, .imperial): 1.0 / 8
        case (.circuit, .decimal): 0.1
        case (.parts, .metric): 5 / 25.4
        case (.parts, .imperial): 1.0 / 4
        case (.parts, .decimal): 0.1
        case (_, .metric): 100 / 25.4
        case (_, .imperial): 6
        case (_, .decimal): 10
        }
    }
}
