import SIMDCompat

/// A point of the text arrangement (pixels)
public typealias TextPoint = SIMD2<Double>

/// A rectangle of the text arrangement. `top` is the smaller y, so the same math holds whether y points down or up.
public struct TextRect: Hashable, Sendable {
    public var left: Double
    public var top: Double
    public var width: Double
    public var height: Double

    public init(left: Double, top: Double, width: Double, height: Double) {
        self.left = left
        self.top = top
        self.width = width
        self.height = height
    }

    public var minX: Double { left }
    public var minY: Double { top }
    public var maxX: Double { left + width }
    public var maxY: Double { top + height }
    public var midX: Double { left + width / 2 }
    public var midY: Double { top + height / 2 }

    /// Moves every side inward by `dx` and `dy` (outward when negative)
    public func insetBy(dx: Double, dy: Double) -> TextRect {
        TextRect(left: left + dx, top: top + dy, width: width - dx * 2, height: height - dy * 2)
    }

    public func offsetBy(dx: Double, dy: Double) -> TextRect {
        TextRect(left: left + dx, top: top + dy, width: width, height: height)
    }

    /// The rectangle around both
    public func union(_ other: TextRect) -> TextRect {
        let (left, top) = (min(minX, other.minX), min(minY, other.minY))
        return TextRect(left: left, top: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }
}

extension KeyedDecodingContainer {
    /// Overwrites only when the value is present (the default stays otherwise), so that values can be added and
    /// files from before they existed still load (a synthesized Codable fails on a missing value even with a default)
    func decode<Value: Decodable>(_ key: Key, into value: inout Value) throws {
        if let decoded = try decodeIfPresent(Value.self, forKey: key) {
            value = decoded
        }
    }
}
