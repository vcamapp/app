#if canImport(Darwin)
import Foundation

public extension CGRect {
    /// The whole of whatever a rect in fractions is relative to
    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
}
#endif
