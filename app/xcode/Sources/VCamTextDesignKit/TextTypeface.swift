import CoreGraphics
import CoreText
import Foundation
import VCamTextDesign
import Synchronization

/// Picks the typeface text is drawn with. Text of only Latin, Greek or Cyrillic letters is drawn whole in one
/// typeface that has every letter (filling in only the missing letters from another face switches typefaces mid-word).
enum TextTypeface {
    /// The PostScript name of the typeface that draws `string` (the text after its case was changed);
    /// nil when the device has no usable typeface
    static func fontName(for design: TextDesign, string: String) -> String? {
        let primary = [design.fontName, design.base.design.fontName].first(where: isInstalled)
        guard let letters = TextScript.europeanLetters(in: string.precomposedStringWithCanonicalMapping) else {
            return primary
        }
        let candidates = [design.latinFontName, primary, design.base.europeanFallbackFontName].compactMap(\.self)
        return candidates.first { isInstalled($0) && covers($0, letters) } ?? primary
    }

    /// The picked typeface with the glyph width and the fallbacks applied
    static func font(for design: TextDesign, string: String, size: CGFloat) -> CTFont {
        let base =
            fontName(for: design, string: string).flatMap { font(named: $0, size: size) }
            ?? CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let cascade = design.base.fallbackFontNames.map { CTFontDescriptorCreateWithNameAndSize($0 as CFString, size) }
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontCascadeListAttribute: cascade] as CFDictionary)
        var matrix = CGAffineTransform(scaleX: design.width, y: 1)
        return CTFontCreateCopyWithAttributes(base, size, &matrix, descriptor)
    }

    /// The typeface with this name (a PostScript name or a `TextSystemFont`); nil when the device doesn't have it
    static func font(named name: String, size: CGFloat) -> CTFont? {
        if let system = TextSystemFont(rawValue: name) {
            return system.font(size: size)
        }
        // A missing name still returns some other typeface, so check the name that came back
        let font = CTFontCreateWithName(name as CFString, size, nil)
        return CTFontCopyPostScriptName(font) as String == name ? font : nil
    }

    /// The names of typefaces known to be on the device, so laying text out doesn't create one to check each time.
    /// Missing names aren't remembered (a typeface can be installed later).
    private static let installedNames = Mutex<Set<String>>([])

    static func isInstalled(_ name: String) -> Bool {
        if installedNames.withLock({ $0.contains(name) }) { return true }
        guard font(named: name, size: 12) != nil else { return false }
        installedNames.withLock { _ = $0.insert(name) }
        return true
    }

    private static func covers(_ name: String, _ letters: [Unicode.Scalar]) -> Bool {
        guard let font = font(named: name, size: 12) else { return false }
        return hasGlyphs(font, for: letters)
    }

    static func hasGlyphs(_ font: CTFont, for letters: [Unicode.Scalar]) -> Bool {
        let characters = letters.flatMap { Array(String($0).utf16) }
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        return CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
    }
}

/// Looks a typeface up by name (a PostScript name or a `TextSystemFont` value) the same way drawing text does
public enum TextFontName {
    /// Whether it is usable on this device right now (downloadable system typefaces aren't until they are
    /// downloaded, and those of font apps aren't until they are enabled)
    public static func isAvailable(_ name: String) -> Bool {
        TextTypeface.isInstalled(name)
    }

    /// The typeface; nil when it isn't usable
    public static func font(named name: String, size: CGFloat) -> CTFont? {
        TextTypeface.font(named: name, size: size)
    }

    /// Whether `font` has every letter of `letters`
    public static func hasGlyphs(_ font: CTFont, for letters: [Unicode.Scalar]) -> Bool {
        TextTypeface.hasGlyphs(font, for: letters)
    }
}

extension TextDesign {
    /// The typefaces drawing would use that aren't usable on this device right now
    public var unavailableFontNames: Set<String> {
        Set([fontName, latinFontName].compactMap(\.self).filter { !TextFontName.isAvailable($0) })
    }

    /// The name of the typeface that draws `text` (a PostScript name or a `TextSystemFont` value), so a font
    /// picker can show the same typeface the image is drawn with
    public func fontName(for text: TextContent) -> String {
        TextTypeface.fontName(for: self, string: textCase.apply(to: text.string)) ?? fontName
    }
}

extension TextDesignPreset {
    /// Typefaces with every Latin, Greek and Cyrillic letter. When the typeface lacks letters of Vietnamese, Polish
    /// and the like, the whole text is drawn with one of these (filling in only the missing letters from another
    /// face switches typefaces mid-word).
    var europeanFallbackFontName: String {
        switch self {
        case .thumbnail, .meme, .captionMeme:
            "HelveticaNeue-CondensedBlack"
        case .telop, .gold:
            "Avenir-Heavy"
        case .balloon, .pop, .puffy, .label, .highlight, .vlog, .subtitle:
            "AvenirNext-Bold"
        }
    }

    /// Where to fall back when the typeface has no glyphs for the text's language, all about as heavy
    /// (without them the fallback is the thin system typeface, which drowns in a thick outline)
    var fallbackFontNames: [String] {
        let cjk =
            switch self {
            case .balloon, .pop, .puffy:
                ["HiraMaruProN-W4", "PingFangSC-Semibold", "PingFangTC-Semibold", "AppleSDGothicNeo-Bold"]
            // Added in a lighter face than the time (the Western typeface)
            case .vlog:
                ["HiraginoSans-W6", "PingFangSC-Medium", "PingFangTC-Medium", "AppleSDGothicNeo-SemiBold"]
            case .thumbnail, .telop, .gold, .label, .highlight, .meme, .captionMeme, .subtitle:
                ["HiraginoSans-W8", "PingFangSC-Semibold", "PingFangTC-Semibold", "AppleSDGothicNeo-Heavy"]
            }
        return [europeanFallbackFontName] + cjk + ["Thonburi-Bold", "GeezaPro-Bold"]
    }
}
