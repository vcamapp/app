/// The script text is written in. Typeface suggestions look at which language the placed text is in.
public enum TextScript: String, CaseIterable, Sendable {
    case latin
    case cyrillic
    case greek
    case japanese
    case korean
    case simplifiedChinese
    case traditionalChinese
    case thai
    case arabic
    case hebrew
    case devanagari

    /// The most frequent script in `string`; nil without letters. Text of only Han characters can't be told apart
    /// as Japanese or Chinese from the characters, so it takes whichever comes first in `preferredLanguages`
    /// (the device's language order, BCP 47).
    public static func dominant(in string: String, preferredLanguages: [String]) -> TextScript? {
        var counts: [Kind: Int] = [:]
        for kind in string.unicodeScalars.compactMap(Kind.init) {
            counts[kind, default: 0] += 1
        }
        // A single kana makes it Japanese and Hangul makes it Korean (both mix Han characters in)
        if counts[.kana] != nil {
            return .japanese
        }
        if counts[.hangul] != nil {
            return .korean
        }
        let top = counts.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
        return top == .han ? hanScript(preferredLanguages: preferredLanguages) : top?.script
    }

    /// The letters (`isAlphabetic`) of `string` when all of them are Latin, Greek or Cyrillic; nil without letters
    /// or with any other letter. Such text is drawn whole in one Western typeface that has every letter
    /// (filling in only the missing letters from another face switches typefaces mid-word). Fullwidth Latin
    /// letters are drawn with the Japanese typeface, so they don't count.
    public static func europeanLetters(in string: String) -> [Unicode.Scalar]? {
        let letters = string.unicodeScalars.filter(\.properties.isAlphabetic)
        guard !letters.isEmpty, letters.allSatisfy(isEuropean) else { return nil }
        return Array(letters)
    }

    private static let europeanBlocks: [ClosedRange<UInt32>] = [
        0x0041...0x024F,
        0x0370...0x052F,
        0x1C80...0x1C8F,
        0x1E00...0x1FFF,
        0x2C60...0x2C7F,
        0x2DE0...0x2DFF,
        0xA640...0xA69F,
        0xA720...0xA7FF,
        0xAB30...0xAB6F,
    ]

    private static func isEuropean(_ scalar: Unicode.Scalar) -> Bool {
        europeanBlocks.contains { $0.contains(scalar.value) }
    }

    /// The script of the Han-character language that comes first in the device's language order; Japanese when none does
    static func hanScript(preferredLanguages: [String]) -> TextScript {
        for language in preferredLanguages.map({ $0.lowercased() }) {
            if language.hasPrefix("ja") {
                return .japanese
            }
            if language.hasPrefix("ko") {
                return .korean
            }
            if language.hasPrefix("zh") {
                let regions = ["-tw", "-hk", "-mo"]
                let isTraditional = language.contains("hant") || regions.contains { language.hasSuffix($0) }
                return isTraditional ? .traditionalChinese : .simplifiedChinese
            }
        }
        return .japanese
    }

    /// The kind of a letter (the unit that is counted)
    private enum Kind: Int {
        case latin
        case cyrillic
        case greek
        case kana
        case hangul
        case han
        case thai
        case arabic
        case hebrew
        case devanagari

        init?(_ scalar: Unicode.Scalar) {
            guard scalar.properties.isAlphabetic || scalar.properties.isIdeographic,
                let block = Self.blocks.first(where: { $0.range.contains(scalar.value) })
            else { return nil }
            self = block.kind
        }

        /// Kana, Hangul and Han characters don't pin down one language, so they are decided separately
        var script: TextScript? {
            switch self {
            case .latin:
                .latin
            case .cyrillic:
                .cyrillic
            case .greek:
                .greek
            case .thai:
                .thai
            case .arabic:
                .arabic
            case .hebrew:
                .hebrew
            case .devanagari:
                .devanagari
            case .kana, .hangul, .han:
                nil
            }
        }

        private struct Block {
            let range: ClosedRange<UInt32>
            let kind: Kind
        }

        /// Fullwidth Latin letters count as Latin and halfwidth katakana as kana
        private static let blocks: [Block] = [
            Block(range: 0x0041...0x024F, kind: .latin),
            Block(range: 0x1E00...0x1EFF, kind: .latin),
            Block(range: 0xFF21...0xFF5A, kind: .latin),
            Block(range: 0x0370...0x03FF, kind: .greek),
            Block(range: 0x1F00...0x1FFF, kind: .greek),
            Block(range: 0x0400...0x052F, kind: .cyrillic),
            Block(range: 0x1C80...0x1C8F, kind: .cyrillic),
            Block(range: 0x2DE0...0x2DFF, kind: .cyrillic),
            Block(range: 0xA640...0xA69F, kind: .cyrillic),
            Block(range: 0x3040...0x30FF, kind: .kana),
            Block(range: 0x31F0...0x31FF, kind: .kana),
            Block(range: 0xFF66...0xFF9F, kind: .kana),
            Block(range: 0x1100...0x11FF, kind: .hangul),
            Block(range: 0x3130...0x318F, kind: .hangul),
            Block(range: 0xAC00...0xD7AF, kind: .hangul),
            Block(range: 0x3400...0x4DBF, kind: .han),
            Block(range: 0x4E00...0x9FFF, kind: .han),
            Block(range: 0xF900...0xFAFF, kind: .han),
            Block(range: 0x20000...0x3134F, kind: .han),
            Block(range: 0x0E00...0x0E7F, kind: .thai),
            Block(range: 0x0600...0x06FF, kind: .arabic),
            Block(range: 0x0750...0x077F, kind: .arabic),
            Block(range: 0x08A0...0x08FF, kind: .arabic),
            Block(range: 0xFB50...0xFDFF, kind: .arabic),
            Block(range: 0xFE70...0xFEFF, kind: .arabic),
            Block(range: 0x0590...0x05FF, kind: .hebrew),
            Block(range: 0xFB1D...0xFB4F, kind: .hebrew),
            Block(range: 0x0900...0x097F, kind: .devanagari),
        ]
    }
}
