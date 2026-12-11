/// A design to start from. Only typefaces installed on the device are used. The names are Apple PostScript
/// names; other platforms map each design to a typeface of their own.
public enum TextDesignPreset: String, Codable, CaseIterable, Sendable {
    /// Captions of Japanese variety shows
    case telop
    case balloon
    case pop
    /// Headlines of video thumbnails
    case thumbnail
    /// A headline given depth by a gold gradient and an inner gloss
    case gold
    /// Round letters that look inflated by an inner gloss and shadow
    case puffy
    case label
    /// A background behind each line (the text of short-video stories)
    case highlight
    /// White vlog text for the time and a few words (wide bold digits and a faint shadow)
    case vlog
    /// The image macro
    case meme
    /// Black text on a white band across the picture (captioned memes)
    case captionMeme
    case subtitle

    /// What a single color pick recolors
    enum AccentTarget {
        case fill
        case plate
        /// The outer outline (designs whose fill color carries meaning)
        case outerOutline
    }

    var accentTarget: AccentTarget {
        switch self {
        case .thumbnail, .telop, .pop, .puffy, .vlog, .meme, .subtitle:
            .fill
        case .balloon, .label, .highlight, .captionMeme:
            .plate
        case .gold:
            .outerOutline
        }
    }

    /// Recoloring also recolors the outer outline (the fill and the outer outline wrap the letters in one color)
    var pairsOuterOutlineWithFill: Bool {
        self == .telop || self == .pop
    }

    /// Recoloring turns the fill white or black to stay readable on the plate (the text sits on the plate)
    var contrastsFillWithPlate: Bool {
        self == .label || self == .highlight || self == .captionMeme
    }

    public var design: TextDesign {
        switch self {
        case .thumbnail:
            TextDesign(
                base: self,
                fontName: "HiraginoSans-W8",
                latinFontName: "HelveticaNeue-CondensedBlack",
                width: 0.88,
                tracking: -0.02,
                fill: .solid(.yellow),
                outlines: [.init(color: .black, width: 0.16)],
                shadows: [.init(color: .black, offsetX: 0.05, offsetY: 0.07, blur: 0)]
            )
        case .telop:
            TextDesign(
                base: self,
                fontName: "HiraginoSans-W8",
                latinFontName: "AvenirNext-Heavy",
                fill: .solid(.pink),
                outlines: [.init(color: .white, width: 0.16), .init(color: .pink, width: 0.08)]
            )
        case .balloon:
            TextDesign(
                base: self,
                fontName: "HiraMaruProN-W4",
                latinFontName: "ChalkboardSE-Bold",
                emboldening: 0.03,
                fill: .solid(.black),
                plate: .init(kind: .balloon, color: .white, border: .black, tail: .bottomLeading)
            )
        case .pop:
            TextDesign(
                base: self,
                fontName: "HiraMaruProN-W4",
                latinFontName: "ArialRoundedMTBold",
                emboldening: 0.04,
                fill: .solid(.sky),
                outlines: [.init(color: .white, width: 0.2), .init(color: .sky, width: 0.08)]
            )
        case .gold:
            TextDesign(
                base: self,
                fontName: "HiraginoSans-W8",
                latinFontName: "AvenirNext-Heavy",
                width: 0.92,
                fill: .gradient(
                    .init(stops: [
                        .init(location: 0, color: TextColor(hex: 0xFFF6C8)),
                        .init(location: 0.45, color: TextColor(hex: 0xF5C342)),
                        .init(location: 0.55, color: TextColor(hex: 0xB07A12)),
                        .init(location: 1, color: TextColor(hex: 0xF8D774)),
                    ])
                ),
                outlines: [.init(color: TextColor(hex: 0x4A2C00), width: 0.05), .init(color: .black, width: 0.1)],
                shadows: [
                    .init(kind: .inner, color: TextColor(hex: 0xFFFFFF, alpha: 0.9), offsetX: 0, offsetY: 0.05, blur: 0.02),
                    .init(kind: .inner, color: TextColor(hex: 0x5A3A00, alpha: 0.7), offsetX: 0, offsetY: -0.04, blur: 0.03),
                    .init(color: .black, offsetX: 0.04, offsetY: 0.06, blur: 0),
                ]
            )
        case .puffy:
            TextDesign(
                base: self,
                fontName: "HiraMaruProN-W4",
                latinFontName: "ArialRoundedMTBold",
                emboldening: 0.05,
                fill: .solid(.pink),
                outlines: [.init(color: .white, width: 0.12)],
                shadows: [
                    .init(kind: .inner, color: TextColor(hex: 0xFFFFFF, alpha: 0.85), offsetX: 0, offsetY: 0.07, blur: 0.05),
                    .init(kind: .inner, color: TextColor(hex: 0x000000, alpha: 0.25), offsetX: 0, offsetY: -0.06, blur: 0.06),
                    .init(color: TextColor(hex: 0x000000, alpha: 0.35), offsetX: 0, offsetY: 0.06, blur: 0.06),
                ]
            )
        case .label:
            TextDesign(
                base: self,
                fontName: "HiraginoSans-W7",
                latinFontName: "AvenirNext-DemiBold",
                fill: .solid(.white),
                plate: .init(kind: .band, color: .pink, cornerRadius: 0.4)
            )
        case .highlight:
            TextDesign(
                base: self,
                fontName: "HiraginoSans-W6",
                latinFontName: "AvenirNext-DemiBold",
                fill: .solid(.black),
                plate: .init(kind: .lines, color: .white, cornerRadius: 0.5, padding: 0.25)
            )
        case .vlog:
            // The typeface has no Japanese glyphs, so those are drawn with the fallback (Hiragino Sans W6)
            TextDesign(
                base: self,
                fontName: TextSystemFont.expandedBold.rawValue,
                fill: .solid(.white),
                shadows: [.init(color: TextColor(hex: 0x000000, alpha: 0.35), offsetX: 0, offsetY: 0.03, blur: 0.08)]
            )
        case .meme:
            TextDesign(
                base: self,
                fontName: "Impact",
                textCase: .uppercase,
                fill: .solid(.white),
                outlines: [.init(color: .black, width: 0.08)]
            )
        case .captionMeme:
            TextDesign(
                base: self,
                fontName: "Futura-CondensedExtraBold",
                fill: .solid(.black),
                plate: .init(kind: .band, color: .white, cornerRadius: 0, padding: 0.4, spansPicture: true)
            )
        case .subtitle:
            TextDesign(
                base: self,
                fontName: "HelveticaNeue-Bold",
                fill: .solid(.white),
                outlines: [.init(color: .black, width: 0.05)]
            )
        }
    }
}

/// System typefaces that can't be addressed by name (the PostScript name resolves to another face).
/// Designs put this value in their font name.
public enum TextSystemFont: String, CaseIterable, Sendable {
    /// The expanded bold of SF Pro
    case expandedBold = "system.expanded.bold"

    public var displayName: String {
        switch self {
        case .expandedBold:
            "SF Pro Expanded Bold"
        }
    }
}
