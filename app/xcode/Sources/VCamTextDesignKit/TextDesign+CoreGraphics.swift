import CoreGraphics
import CoreText
import Foundation
@_exported import VCamTextDesign

extension TextColor {
    public var cgColor: CGColor {
        CGColor(
            colorSpace: TextBitmap.colorSpace,
            components: [red, green, blue, alpha].map { CGFloat($0) }
        ) ?? CGColor(gray: 0, alpha: 1)
    }
}

extension TextContent.ColorRun {
    var range: NSRange { NSRange(location: location, length: length) }
}

extension TextSystemFont {
    public func font(size: CGFloat) -> CTFont {
        let traits: [CFString: Any] =
            switch self {
            case .expandedBold:
                // The values of the bold weight and the expanded width
                [kCTFontWeightTrait: 0.4, kCTFontWidthTrait: 0.2]
            }
        let system =
            CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            CTFontCopyFontDescriptor(system),
            [kCTFontTraitsAttribute: traits] as CFDictionary
        )
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }
}

extension TextRect {
    var cgRect: CGRect { CGRect(x: left, y: top, width: width, height: height) }
}
