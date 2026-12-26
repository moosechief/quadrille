import Foundation

/// Every length in a drawing is stored in inches. Units only affect reading and display.
public enum UnitSystem: String, Codable, CaseIterable {
    case imperial, metric, decimal

    public var name: String {
        switch self {
        case .imperial: "Feet and inches"
        case .metric: "Metric"
        case .decimal: "Decimal inches"
        }
    }

    /// Reads "12' 6\"", "3 5/16", "5/16", "12.5 ft", "40 cm". A bare number is inches, or cm in metric.
    /// Rounds to 1/16", 1 mm, or 0.001" in decimal inches. Returns nil for anything unreadable or not above zero.
    public func parse(_ input: String) -> Double? {
        var s = input.lowercased().trimmingCharacters(in: .whitespaces)
        for (from, to) in [("’", "'"), ("‘", "'"), ("′", "'"), ("”", "\""), ("“", "\""), ("″", "\""), ("''", "\""),
                           ("feet", "'"), ("foot", "'"), ("ft", "'"),
                           ("inches", "\""), ("inch", "\""), ("in", "\"")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        if let m = s.wholeMatch(of: /(\d+\.?\d*|\.\d+)\s*(mm|cm|m)/) {
            return Self.metricInches(Double(m.1)! * (m.2 == "mm" ? 1 : m.2 == "cm" ? 10 : 1000))
        }
        if self == .metric, let cm = s.wholeMatch(of: /\d+\.?\d*|\.\d+/) {
            return Self.metricInches(Double(cm.0)! * 10)
        }
        guard !s.isEmpty,
              let m = s.wholeMatch(of: /(?:(\d+\.?\d*|\.\d+)\s*')?\s*(?:(?:(\d+)[\s-]+)?(\d+)\/(\d+)\s*"?|(\d+\.?\d*|\.\d+)\s*"?)?/)
        else { return nil }
        var inches = (m.1.flatMap { Double($0) } ?? 0) * 12
        if let n = m.3, let d = m.4 {
            guard let bottom = Double(d), bottom > 0 else { return nil }
            inches += (m.2.flatMap { Double($0) } ?? 0) + Double(n)! / bottom
        } else if let plain = m.5 {
            inches += Double(plain)!
        }
        let parts = self == .decimal ? 1000.0 : 16.0
        let rounded = (inches * parts).rounded() / parts
        return rounded > 0 && rounded.isFinite ? rounded : nil
    }

    private static func metricInches(_ mm: Double) -> Double? {
        let r = mm.rounded()
        return r > 0 && r.isFinite ? r / 25.4 : nil
    }

    public func format(_ inches: Double) -> String {
        func trim(_ v: Double, _ places: Int) -> String {
            var t = String(format: "%.\(places)f", v)
            while t.hasSuffix("0") { t.removeLast() }
            if t.hasSuffix(".") { t.removeLast() }
            return t
        }
        switch self {
        case .decimal:
            return trim(inches, 3) + "\""
        case .metric:
            let mm = (inches * 25.4).rounded()
            return mm >= 1000 ? trim(mm / 1000, 3) + " m" : mm >= 10 ? trim(mm / 10, 1) + " cm" : trim(mm, 1) + " mm"
        case .imperial:
            let total = Int((inches * 16).rounded())
            let feet = total / 192, whole = total % 192 / 16
            var n = total % 16, d = 16
            while n > 0 && n % 2 == 0 { n /= 2; d /= 2 }
            var parts: [String] = []
            if feet > 0 { parts.append("\(feet)'") }
            if n > 0 {
                parts.append(whole > 0 || feet > 0 ? "\(whole) \(n)/\(d)\"" : "\(n)/\(d)\"")
            } else if whole > 0 || feet == 0 {
                parts.append("\(whole)\"")
            }
            return parts.joined(separator: " ")
        }
    }
}

/// Which graph-paper squares to show at a given zoom, and what the pointer snaps to.
public struct Grid: Equatable {
    public let step: Double   // one square, in inches
    public let major: Double  // heavier line spacing
    public let snap: Double

    public init(pointsPerInch: Double, units: UnitSystem, minimumSquare: Double = 12) {
        let unit = units == .metric ? 1 / 25.4 : 1.0
        let imperial: [(Double, Double)] = [
            (0.0625, 0.25), (0.125, 1), (0.25, 1), (0.5, 1), (1, 12), (3, 12), (6, 12),
            (12, 60), (60, 300), (120, 600), (600, 6000), (6000, 60000),
        ]
        let metric: [(Double, Double)] = [
            (1, 10), (5, 10), (10, 100), (50, 100), (100, 1000), (500, 1000),
            (1000, 5000), (5000, 10000), (10000, 100000), (100000, 1000000),
        ]
        let decimal: [(Double, Double)] = [
            (0.01, 0.1), (0.05, 0.1), (0.1, 1), (0.5, 1), (1, 10), (5, 10),
            (10, 100), (100, 1000), (1000, 10000), (10000, 100000),
        ]
        let ladder = units == .imperial ? imperial : units == .metric ? metric : decimal
        let pick = ladder.first { $0.0 * unit * pointsPerInch >= minimumSquare } ?? ladder.last!
        step = pick.0 * unit
        major = pick.1 * unit
        // However far out you zoom, snapping is never coarser than 1', 10 cm or 1".
        snap = min(step, units == .imperial ? 12 : units == .metric ? 100 / 25.4 : 1)
    }
}
