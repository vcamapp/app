import AppKit
import CoreText
import NaturalLanguage
import VCamEntity
import VCamTextDesignKit

/// How a text object is drawn: the configuration stays the persisted data and the form the VCam API
/// exchanges, and its lengths in points become the font-size fractions the shared text drawing takes.
extension TextObjectConfiguration {
    /// The wrap limit in layout points; a fullwidth character is one em wide
    var wrapPoints: Double? {
        wrapCharacters.map { $0 * fontSize }
    }

    /// - Parameter lineSpacing: The line spacing of the shared design that puts the lines at the object's line height
    @MainActor
    fileprivate func design(lineSpacing: Double) -> TextDesign {
        let isRightToLeft = Self.writingDirection(for: text) == .rightToLeft
        // Justified lines start from the leading edge, and wrapping stretches them
        let lineAlignment: TextDesign.Alignment = switch alignment {
        case .leading, .justified: isRightToLeft ? .trailing : .leading
        case .center: .center
        case .trailing: isRightToLeft ? .leading : .trailing
        }
        let textCase: TextDesign.TextCase = switch textTransform {
        case .none: .none
        case .uppercase: .uppercase
        case .lowercase: .lowercase
        case .capitalized: .capitalized
        }
        return TextDesign(
            // Only decides what a design falls back to, and the typeface is given to the drawing as it is
            base: .subtitle,
            fontName: fontName,
            tracking: letterSpacing / fontSize,
            lineSpacing: lineSpacing,
            alignment: lineAlignment,
            textCase: textCase,
            isVertical: isVertical,
            isUnderlined: isUnderlined,
            hasStrikethrough: hasStrikethrough,
            fill: fill.textDesignFill,
            outlines: stackedOutlines,
            shadows: effects.compactMap { $0.kind.textDesignShadow(fontSize: fontSize) }
        )
    }

    /// Each outline of a text object reaches out from the glyph edge and the first one is on top, so a later
    /// outline shows only where it is wider than those before it; the shared drawing stacks each outline
    /// outside the previous one.
    fileprivate var stackedOutlines: [TextDesign.Outline] {
        var reach = 0.0
        return outlines.compactMap { outline in
            guard outline.width > reach else { return nil }
            defer { reach = outline.width }
            return .init(color: .init(outline.color), width: (outline.width - reach) / fontSize)
        }
    }

    /// The room text of only whitespace takes, so that an object keeps a size while it has nothing to show
    func blankSize(font: CTFont) -> CGSize {
        var attributes: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font]
        if letterSpacing != 0 {
            attributes[.init(kCTKernAttributeName as String)] = letterSpacing
        }
        let string = NSAttributedString(string: text.isEmpty ? " " : text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(string)
        let length = CTLineGetTypographicBounds(line, nil, nil, nil)
        let thickness = TextObjectLines.lineBox(of: font)
        return isVertical ? .init(width: thickness, height: length) : .init(width: length, height: thickness)
    }

    /// Language detection is the costly part of laying text out, and the answer only depends
    /// on the text: measuring and then rendering the same string must not pay for it twice.
    @MainActor private static var lastWritingDirection: (text: String, direction: NSWritingDirection)?

    @MainActor
    private static func writingDirection(for text: String) -> NSWritingDirection {
        if let lastWritingDirection, lastWritingDirection.text == text {
            return lastWritingDirection.direction
        }
        let language = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
        let direction = NSParagraphStyle.defaultWritingDirection(forLanguage: language)
        lastWritingDirection = (text, direction)
        return direction
    }
}

private extension TextObjectConfiguration.Fill {
    var textDesignFill: TextDesign.Fill {
        switch self {
        case let .solid(color):
            return .solid(.init(color))
        case let .gradient(gradient):
            // A single stop is a solid color
            guard gradient.stops.count >= 2 else { return .solid(.init(primaryColor)) }
            return .gradient(.init(
                stops: gradient.stops.map { .init(location: min(max($0.location, 0), 1), color: .init($0.color)) },
                kind: gradient.kind == .linear ? .linear : .radial,
                angle: gradient.direction
            ))
        }
    }
}

private extension TextObjectConfiguration.Effect.Kind {
    /// nil for a blur, which is applied to the drawn image afterwards
    func textDesignShadow(fontSize: Double) -> TextDesign.Shadow? {
        guard let shadow else { return nil }
        return .init(
            kind: style == .innerShadow ? .inner : .outer,
            color: .init(shadow.color),
            offsetX: shadow.x / fontSize,
            offsetY: shadow.y / fontSize,
            blur: shadow.blur / fontSize
        )
    }
}

private extension TextColor {
    init(_ color: VCamColor) {
        self.init(red: Double(color.red), green: Double(color.green), blue: Double(color.blue), alpha: Double(color.alpha))
    }
}

/// Where the lines of a text object go. A scene keeps only the region its text was shown in, and the size
/// of the glyphs comes from fitting the drawn text into it, so the room a text takes and the distance
/// between its lines stay what AppKit's text layout gave them when the scenes were made.
@MainActor
struct TextObjectLines {
    let configuration: TextObjectConfiguration
    let font: CTFont

    /// AppKit lays a line out on whole pixels above and below its baseline
    nonisolated static func lineBox(of font: CTFont) -> Double {
        CTFontGetAscent(font).rounded() + CTFontGetDescent(font).rounded()
    }

    /// The distance between baselines. Vertical text also keeps the typeface's leading between its columns.
    private var pitch: Double {
        let natural = configuration.isVertical
            ? CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
            : Self.lineBox(of: font)
        return natural * configuration.lineHeight
    }

    /// The reach of the outlines, which the shared drawing adds to the distance between lines
    private var outlineExtent: Double {
        configuration.outlines.map(\.width).max() ?? 0
    }

    func layout() -> TextLayout? {
        let lineBox = CTFontGetAscent(font) + CTFontGetDescent(font)
        let first = layout(lineSpacing: lineSpacing(lineBox: lineBox))
        // The thickness of a column is only known once it is laid out
        guard configuration.isVertical, let first, first.lineCount > 1 else { return first }
        let gaps = Double(first.lineCount - 1)
        let columnBox = (first.textSize.width - outlineExtent * gaps) / (1 + lineSpacing(lineBox: lineBox) * gaps)
        return layout(lineSpacing: lineSpacing(lineBox: columnBox))
    }

    /// The line spacing of the shared design that puts lines as thick as `lineBox` at `pitch`
    private func lineSpacing(lineBox: Double) -> Double {
        lineBox > 0 ? (pitch - outlineExtent) / lineBox : 1
    }

    private func layout(lineSpacing: Double) -> TextLayout? {
        TextLayout(
            text: TextContent(configuration.text),
            design: configuration.design(lineSpacing: lineSpacing),
            fontSize: configuration.fontSize,
            typeface: font,
            wrap: configuration.wrapPoints.map { .init(length: $0, justifies: configuration.alignment == .justified) }
        )
    }

    /// A line height other than 1 adds its room above the first line, and one below 1 keeps the
    /// ascender of the first line from being cut off
    func roomSize(of layout: TextLayout) -> CGSize {
        guard !configuration.isVertical else { return layout.textSize }
        let defaultLineHeight = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        let overhang = max(0, CTFontGetAscent(font) - defaultLineHeight * configuration.lineHeight)
        return .init(width: layout.textSize.width, height: Double(layout.lineCount) * pitch + overhang)
    }

    /// Where the center of the laid-out text goes in the room once it is grown to whole pixels: against the
    /// edge the lines are aligned to, with the baselines a whole pixel below the top, where AppKit drew them
    func center(of layout: TextLayout) -> CGPoint {
        let size = layout.textSize
        guard !configuration.isVertical else { return .init(x: ceil(size.width) / 2, y: ceil(size.height) / 2) }
        let slack = ceil(size.width) - size.width
        let centerX = switch layout.alignment {
        case .leading: size.width / 2
        case .center: size.width / 2 + slack / 2
        case .trailing: size.width / 2 + slack
        }
        let room = roomSize(of: layout).height
        let descent = CTFontGetDescent(font)
        return .init(x: centerX, y: ceil(room) - room + descent.rounded() - descent + size.height / 2)
    }
}
