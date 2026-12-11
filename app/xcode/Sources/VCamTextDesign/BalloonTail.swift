/// Which way the tail of a speech balloon points
public enum BalloonTail: String, Codable, CaseIterable, Sendable {
    case bottomLeading
    case bottom
    case bottomTrailing
    case leading
    case trailing
    case topLeading
    case top
    case topTrailing

    /// The direction as a unit vector (right and down are positive)
    public var direction: TextPoint {
        let diagonal = 0.5.squareRoot()
        return switch self {
        case .bottomLeading:
            TextPoint(-diagonal, diagonal)
        case .bottom:
            TextPoint(0, 1)
        case .bottomTrailing:
            TextPoint(diagonal, diagonal)
        case .leading:
            TextPoint(-1, 0)
        case .trailing:
            TextPoint(1, 0)
        case .topLeading:
            TextPoint(-diagonal, -diagonal)
        case .top:
            TextPoint(0, -1)
        case .topTrailing:
            TextPoint(diagonal, -diagonal)
        }
    }
}
