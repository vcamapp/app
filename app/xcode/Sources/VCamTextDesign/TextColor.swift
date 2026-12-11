import SIMDCompat

/// A color text is drawn with (sRGB, each component 0...1)
public struct TextColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 0xRRGGBB
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// The color of text that stays readable on top of this color (white or black).
    /// The lightness is measured on the linearized sRGB values.
    public var contrasting: TextColor {
        func linear(_ encoded: Double) -> Double {
            encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        // The Rec. 709 luminance weights
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        // Where the contrast ratio against white and against black cross over
        return luminance > 0.179 ? .black : .white
    }

    public static let white = TextColor(hex: 0xFFFFFF)
    public static let black = TextColor(hex: 0x000000)
    /// The yellow that video thumbnail headlines usually use
    public static let yellow = TextColor(hex: 0xFFE100)
    public static let red = TextColor(hex: 0xE8231F)
    /// A pink dark enough to read as text
    public static let pink = TextColor(hex: 0xFF5C9D)
    public static let sky = TextColor(hex: 0x4FC3FF)
    public static let green = TextColor(hex: 0x3BD16F)

    /// The colors offered to pick from
    public static let palette: [TextColor] = [.white, .black, .yellow, .red, .pink, .sky, .green]
}
