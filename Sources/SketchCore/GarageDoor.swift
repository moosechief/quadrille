import Foundation

// A garage door is a door that rolls up overhead instead of swinging. Bit 2 of `swing` says so, and bit 1 still says which side it opens to.
// Copies of Quadrille from before there were any show an ordinary door of the same size.

extension Shape {
    public static let usualGarage = Point(108, 84)
    /// No hinged door is this wide, so one drawn or typed this wide is taken for a garage door.
    static let widest = 84.0

    public var isGarage: Bool { kind == .door && swing & 4 != 0 }

    /// How many panels it has across and up.
    public var panels: (across: Int, up: Int) { (max(2, Int((span / 48).rounded())), max(3, Int((height / 21).rounded()))) }
}

extension Drawing {
    /// Makes a door a garage door of the usual size, or a hinged one again.
    public mutating func setGarage(_ id: UUID, _ on: Bool) {
        guard let i = shapes.firstIndex(where: { $0.id == id }), shapes[i].kind == .door, shapes[i].isGarage != on, !shapes[i].locked else { return }
        let before = self, s = shapes[i]
        if on {
            rollInside(i)
            if s.span < Shape.widest, let wall = s.host.flatMap({ self[$0] }) {
                let new = Shape.usualGarage
                let isFree = !shapes.contains { $0.host == s.host && $0.id != id && $0.isOpening && abs($0.along - s.along) < ($0.span + new.x) / 2 }
                if isFree && wall.length > new.x { shapes[i].span = new.x }
                shapes[i].height = Swift.min(new.y, Swift.max(wall.height, s.height))
            }
        } else {
            shapes[i].swing &= ~4
            if s.span >= Shape.widest { (shapes[i].span, shapes[i].height) = (32, Swift.min(s.height, 80)) }
        }
        tidy(from: before)
    }

    /// A door that has just been made too wide for hinges turns into a garage door.
    public mutating func widened(_ id: UUID, from span: Double) {
        guard let i = shapes.firstIndex(where: { $0.id == id }), shapes[i].kind == .door, !shapes[i].isGarage, span < Shape.widest, shapes[i].span >= Shape.widest else { return }
        rollInside(i)
        if shapes[i].height == 80, let wall = shapes[i].host.flatMap({ self[$0] }), wall.height >= Shape.usualGarage.y { shapes[i].height = Shape.usualGarage.y }
    }

    /// It rolls up indoors when only one side is.
    private mutating func rollInside(_ i: Int) {
        shapes[i].swing |= 4
        let s = shapes[i]
        guard s.length > 0 else { return }
        let u = (s.b - s.a) * (1 / s.length), n = Point(-u.y, u.x) * (s.thickness / 2 + 6), all = rooms
        let (left, right) = (all.contains { $0.contains(s.center + n) }, all.contains { $0.contains(s.center - n) })
        if left != right { shapes[i].swing = shapes[i].swing & ~2 | (left ? 0 : 2) }
    }
}
