/// How text looks: the typeface, colors, outlines, shadows and plate together. Every length is a fraction of
/// the font size, so the shape stays the same when the placed size changes.
public struct TextDesign: Hashable, Sendable {
    /// The alignment of the lines. For vertical text: top (leading), center, bottom (trailing).
    public enum Alignment: String, Codable, CaseIterable, Sendable {
        case leading
        case center
        case trailing
    }

    /// The letter case of Latin letters
    public enum TextCase: String, Codable, CaseIterable, Sendable {
        case none
        case uppercase
        case lowercase
        /// Only the first letter of each word in upper case
        case capitalized

        public func apply(to string: String) -> String {
            switch self {
            case .none:
                string
            case .uppercase:
                string.uppercased()
            case .lowercase:
                string.lowercased()
            case .capitalized:
                Self.capitalized(string)
            }
        }

        /// Upper-cases the first letter of each word (a run of letters and digits) and lower-cases the rest.
        /// No per-language rules, so every platform gives the same result.
        private static func capitalized(_ string: String) -> String {
            var result = ""
            var isInWord = false
            for character in string {
                let isWordCharacter = character.isLetter || character.isNumber
                result += isWordCharacter && !isInWord ? character.uppercased() : character.lowercased()
                isInWord = isWordCharacter
            }
            return result
        }
    }

    public enum Fill: Hashable, Codable, Sendable {
        case solid(TextColor)
        case gradient(Gradient)

        /// The color itself when solid, the first color of a gradient
        public var primary: TextColor {
            switch self {
            case .solid(let color):
                color
            case .gradient(let gradient):
                gradient.sortedStops.first?.color ?? .white
            }
        }

        /// Turning it on makes two colors flowing top to bottom from the current color; turning it off keeps the first color
        public var isGradient: Bool {
            get {
                if case .gradient = self { true } else { false }
            }
            set {
                guard newValue != isGradient else { return }
                let first = primary
                self = newValue ? .gradient(Gradient(colors: [first, first == .yellow ? .red : .yellow])) : .solid(first)
            }
        }
    }

    /// A gradient through a list of colors, applied across the whole extent of the glyphs
    public struct Gradient: Hashable, Codable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            /// Straight along `angle`
            case linear
            /// From the center outward
            case radial
        }

        public struct Stop: Hashable, Codable, Sendable {
            /// 0...1
            public var location: Double
            public var color: TextColor

            public init(location: Double, color: TextColor) {
                self.location = location
                self.color = color
            }
        }

        public var stops: [Stop]
        public var kind: Kind
        /// The direction in degrees; 0 is left to right, 90 is top to bottom (`linear` only)
        public var angle: Double

        public static let maximumStops = 4

        public init(stops: [Stop], kind: Kind = .linear, angle: Double = 90) {
            self.stops = stops
            self.kind = kind
            self.angle = angle
        }

        /// A gradient with the colors evenly spaced
        public init(colors: [TextColor], kind: Kind = .linear, angle: Double = 90) {
            let last = Double(max(colors.count - 1, 1))
            self.init(
                stops: colors.enumerated().map { Stop(location: Double($0) / last, color: $1) },
                kind: kind,
                angle: angle
            )
        }

        public var sortedStops: [Stop] {
            stops.sorted { $0.location < $1.location }
        }

        /// Adds a color: one the gradient doesn't use yet (adding the same color wouldn't change how it looks)
        public mutating func addColor() {
            let colors = sortedStops.map(\.color)
            guard colors.count < Self.maximumStops else { return }
            setColors(colors + [TextColor.palette.first { !colors.contains($0) } ?? .white])
        }

        /// Removes the last color. Two colors stay.
        public mutating func removeLastColor() {
            let colors = sortedStops.map(\.color)
            guard colors.count > 2 else { return }
            setColors(Array(colors.dropLast()))
        }

        /// Replaces the `index`th color from the start
        public mutating func setColor(_ color: TextColor, at index: Int) {
            var colors = sortedStops.map(\.color)
            guard colors.indices.contains(index) else { return }
            colors[index] = color
            setColors(colors)
        }

        /// The colors are evenly spaced again
        private mutating func setColors(_ colors: [TextColor]) {
            self = Gradient(colors: colors, kind: kind, angle: angle)
        }
    }

    /// A line around the outside of the glyphs. The first is the closest to the glyphs.
    public struct Outline: Hashable, Codable, Sendable {
        public var color: TextColor
        /// How far it reaches outward
        public var width: Double

        public init(color: TextColor, width: Double) {
            self.color = color
            self.width = width
        }
    }

    /// A shadow. An outer one is the drop shadow of the text (with its plate, if any); blurred without an offset it
    /// becomes a glow. An inner one falls on the inside edge of the glyphs; in a light color it becomes a gloss
    /// along the edge (the depth of gold or inflated lettering).
    public struct Shadow: Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case outer
            case inner
        }

        public var kind: Kind
        public var color: TextColor
        /// The offset (right and down are positive)
        public var offsetX: Double
        public var offsetY: Double
        public var blur: Double

        public init(kind: Kind = .outer, color: TextColor, offsetX: Double, offsetY: Double, blur: Double) {
            self.kind = kind
            self.color = color
            self.offsetX = offsetX
            self.offsetY = offsetY
            self.blur = blur
        }
    }

    /// The shape laid behind the text
    public struct Plate: Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            /// A band with rounded corners
            case band
            /// A rounded band per line, joined with the bands of the neighboring lines
            case lines
            /// An elliptical speech balloon
            case balloon
            /// A spiky balloon (a shout)
            case burst
        }

        public var kind: Kind
        public var color: TextColor
        /// How round the band's corners are (0 is square, 1 makes the ends semicircles)
        public var cornerRadius: Double
        /// The color of the balloon's border; nil for none
        public var border: TextColor?
        /// Which way the balloon's tail points; nil for none (bands don't get one)
        public var tail: BalloonTail?
        /// The room between the plate and the glyphs
        public var padding: Double
        /// Stretches the band across the picture (`band` only)
        public var spansPicture: Bool

        public static let paddingRange = 0.0...1.0

        /// Whether there is a border. A new one is black.
        public var hasBorder: Bool {
            get { border != nil }
            set { border = newValue ? .black : nil }
        }

        public init(
            kind: Kind,
            color: TextColor,
            cornerRadius: Double = 0.3,
            border: TextColor? = nil,
            tail: BalloonTail? = nil,
            padding: Double = 0.3,
            spansPicture: Bool = false
        ) {
            self.kind = kind
            self.color = color
            self.cornerRadius = cornerRadius
            self.border = border
            self.tail = tail
            self.padding = padding
            self.spansPicture = spansPicture
        }
    }

    /// The design this started from. It decides how a color pick recolors the design (`accent`) and which typeface
    /// stands in when the chosen one is gone from the device.
    public var base: TextDesignPreset
    /// A PostScript name
    public var fontName: String
    /// The typeface (PostScript name) for text of only Latin, Greek or Cyrillic letters; nil draws every text with `fontName`
    public var latinFontName: String?
    /// The width of the glyphs (1 is the original shape; smaller is narrower)
    public var width: Double
    /// The spacing added between glyphs
    public var tracking: Double
    /// A multiplier of the line height
    public var lineSpacing: Double
    public var alignment: Alignment
    public var textCase: TextCase
    /// Vertical text (the lines run right to left)
    public var isVertical: Bool
    /// How much a thin typeface is emboldened (grown outward in the fill color)
    public var emboldening: Double
    /// A line under each line of text, in the fill color (horizontal text only)
    public var isUnderlined: Bool
    /// A line through each line of text, in the fill color (horizontal text only)
    public var hasStrikethrough: Bool
    public var fill: Fill
    /// Up to two
    public var outlines: [Outline]
    /// The first is in front
    public var shadows: [Shadow]
    public var plate: Plate?

    public static let maximumOutlines = 2
    public static let maximumShadows = 3
    public static let widthRange = 0.6...1.4
    public static let trackingRange = -0.1...0.5
    public static let lineSpacingRange = 0.7...2.0

    public init(
        base: TextDesignPreset,
        fontName: String,
        latinFontName: String? = nil,
        width: Double = 1,
        tracking: Double = 0,
        lineSpacing: Double = 1,
        alignment: Alignment = .center,
        textCase: TextCase = .none,
        isVertical: Bool = false,
        emboldening: Double = 0,
        isUnderlined: Bool = false,
        hasStrikethrough: Bool = false,
        fill: Fill,
        outlines: [Outline] = [],
        shadows: [Shadow] = [],
        plate: Plate? = nil
    ) {
        self.base = base
        self.fontName = fontName
        self.latinFontName = latinFontName
        self.width = width
        self.tracking = tracking
        self.lineSpacing = lineSpacing
        self.alignment = alignment
        self.textCase = textCase
        self.isVertical = isVertical
        self.emboldening = emboldening
        self.isUnderlined = isUnderlined
        self.hasStrikethrough = hasStrikethrough
        self.fill = fill
        self.outlines = outlines
        self.shadows = shadows
        self.plate = plate
    }

    /// The color a single color pick replaces. Each design recolors its most prominent part (the fill, the outer
    /// outline or the plate) with one color.
    public var accent: TextColor {
        switch base.accentTarget {
        case .fill:
            fill.primary
        case .plate:
            plate?.color ?? fill.primary
        case .outerOutline:
            outlines.last?.color ?? fill.primary
        }
    }

    /// The design with `accent` replaced by `color`. Text on a plate turns white or black to stay readable on it.
    public func withAccent(_ color: TextColor) -> TextDesign {
        var design = self
        switch base.accentTarget {
        case .fill:
            design.fill = .solid(color)
            if base.pairsOuterOutlineWithFill, design.outlines.count == Self.maximumOutlines {
                design.outlines[Self.maximumOutlines - 1].color = color
            }
        case .plate:
            if design.plate == nil {
                design.fill = .solid(color)
            } else {
                design.plate?.color = color
                if base.contrastsFillWithPlate {
                    design.fill = .solid(color.contrasting)
                }
            }
        case .outerOutline:
            if design.outlines.isEmpty {
                design.fill = .solid(color)
            } else {
                design.outlines[design.outlines.count - 1].color = color
            }
        }
        return design
    }

    /// How far the emboldening and the outlines reach out from the glyph edge
    public var outlineExtent: Double {
        outlines.reduce(emboldening) { $0 + $1.width }
    }

    /// The number of outlines. An added one starts black on the inside and white on the outside.
    public var outlineCount: Int {
        get { outlines.count }
        set {
            var next = Array(outlines.prefix(max(newValue, 0)))
            while next.count < min(newValue, Self.maximumOutlines) {
                next.append(next.isEmpty ? Outline(color: .black, width: 0.12) : Outline(color: .white, width: 0.08))
            }
            outlines = next
        }
    }

    /// The shadows that get added: first a black one offset to the lower right, then glows blurred without an offset
    private static let addedShadows: [Shadow] = [
        Shadow(color: .black, offsetX: 0.05, offsetY: 0.07, blur: 0),
        Shadow(color: .white, offsetX: 0, offsetY: 0, blur: 0.2),
        Shadow(color: .yellow, offsetX: 0, offsetY: 0, blur: 0.3),
    ]

    /// Adds a shadow (up to `maximumShadows`)
    public mutating func addShadow() {
        guard shadows.count < Self.maximumShadows else { return }
        shadows.append(Self.addedShadows[shadows.count % Self.addedShadows.count])
    }

    public mutating func removeShadow(at index: Int) {
        guard shadows.indices.contains(index) else { return }
        shadows.remove(at: index)
    }

    /// The kind of the plate. Changing it keeps the color. A plate added where there was none takes a color the
    /// text reads on (white or black against the fill). Only a band spans the picture, only balloons have a
    /// border and a tail, and a balloon gets a tail.
    public var plateKind: Plate.Kind? {
        get { plate?.kind }
        set {
            guard let newValue else {
                plate = nil
                return
            }
            var next = plate ?? Plate(kind: newValue, color: fill.primary.contrasting, border: .black)
            next.kind = newValue
            if newValue != .band {
                next.spansPicture = false
            }
            switch newValue {
            case .band, .lines:
                next.border = nil
                next.tail = nil
            case .balloon, .burst:
                if next.tail == nil { next.tail = .bottomLeading }
            }
            plate = next
        }
    }
}

extension TextDesign.Shadow: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, color, offsetX, offsetY, blur
    }

    /// Without a kind it is read as an outer shadow
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            color: try container.decode(TextColor.self, forKey: .color),
            offsetX: try container.decode(Double.self, forKey: .offsetX),
            offsetY: try container.decode(Double.self, forKey: .offsetY),
            blur: try container.decode(Double.self, forKey: .blur)
        )
        try container.decode(.kind, into: &kind)
    }
}

extension TextDesign.Plate: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, color, cornerRadius, border, tail, padding, spansPicture
    }

    /// Missing values are read as their defaults
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try container.decode(Kind.self, forKey: .kind),
            color: try container.decode(TextColor.self, forKey: .color)
        )
        try container.decode(.cornerRadius, into: &cornerRadius)
        border = try container.decodeIfPresent(TextColor.self, forKey: .border)
        tail = try container.decodeIfPresent(BalloonTail.self, forKey: .tail)
        try container.decode(.padding, into: &padding)
        try container.decode(.spansPicture, into: &spansPicture)
    }
}

extension TextDesign: Codable {
    private enum CodingKeys: String, CodingKey {
        case base, fontName, latinFontName, width, tracking, lineSpacing, alignment, textCase, isVertical, emboldening,
            isUnderlined, hasStrikethrough, fill, outlines, shadows, plate
    }

    /// Missing values are read from the design this started from (so a saved design still loads after values are
    /// added). Values that can be nil are read as nil when missing (nil isn't written, so reading the starting
    /// design's value would make nil impossible to restore).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let base = try container.decodeIfPresent(TextDesignPreset.self, forKey: .base) ?? .thumbnail
        self = base.design
        try container.decode(.fontName, into: &fontName)
        latinFontName = try container.decodeIfPresent(String.self, forKey: .latinFontName)
        try container.decode(.width, into: &width)
        try container.decode(.tracking, into: &tracking)
        try container.decode(.lineSpacing, into: &lineSpacing)
        try container.decode(.alignment, into: &alignment)
        try container.decode(.textCase, into: &textCase)
        try container.decode(.isVertical, into: &isVertical)
        try container.decode(.emboldening, into: &emboldening)
        try container.decode(.isUnderlined, into: &isUnderlined)
        try container.decode(.hasStrikethrough, into: &hasStrikethrough)
        try container.decode(.fill, into: &fill)
        try container.decode(.outlines, into: &outlines)
        try container.decode(.shadows, into: &shadows)
        plate = try container.decodeIfPresent(Plate.self, forKey: .plate)
    }

    /// The decorations of the lines are written only when set, so a design saved before they were added is
    /// written back with the same keys
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(base, forKey: .base)
        try container.encode(fontName, forKey: .fontName)
        try container.encodeIfPresent(latinFontName, forKey: .latinFontName)
        try container.encode(width, forKey: .width)
        try container.encode(tracking, forKey: .tracking)
        try container.encode(lineSpacing, forKey: .lineSpacing)
        try container.encode(alignment, forKey: .alignment)
        try container.encode(textCase, forKey: .textCase)
        try container.encode(isVertical, forKey: .isVertical)
        try container.encode(emboldening, forKey: .emboldening)
        if isUnderlined {
            try container.encode(isUnderlined, forKey: .isUnderlined)
        }
        if hasStrikethrough {
            try container.encode(hasStrikethrough, forKey: .hasStrikethrough)
        }
        try container.encode(fill, forKey: .fill)
        try container.encode(outlines, forKey: .outlines)
        try container.encode(shadows, forKey: .shadows)
        try container.encodeIfPresent(plate, forKey: .plate)
    }
}
