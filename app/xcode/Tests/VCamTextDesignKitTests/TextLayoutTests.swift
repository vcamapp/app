import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import VCamTextDesignKit

@Suite
struct TextLayoutTests {
    private let design = TextDesignPreset.subtitle.design

    @Test
    func blankTextHasNoLayout() {
        #expect(TextLayout(text: TextContent(" \n "), design: design, fontSize: 40) == nil)
    }

    @Test
    func breaksOnlyAtTypedNewlines() throws {
        let one = try #require(TextLayout(text: TextContent("Hello"), design: design, fontSize: 40))
        let two = try #require(TextLayout(text: TextContent("Hello\nWorld"), design: design, fontSize: 40))
        let trailing = try #require(TextLayout(text: TextContent("Hello\n"), design: design, fontSize: 40))
        #expect(two.contentSize.height > one.contentSize.height * 1.8)
        #expect(trailing.contentSize.height == two.contentSize.height)
    }

    @Test(arguments: TextDesignPreset.allCases)
    func imageContainsContent(preset: TextDesignPreset) throws {
        let layout = try #require(TextLayout(text: TextContent("サムネ"), design: preset.design, fontSize: 40))
        #expect(layout.imageSize.width >= layout.contentSize.width)
        #expect(layout.imageSize.height >= layout.contentSize.height)
    }

    @Test
    func verticalTextGrowsDownAndColumnsGrowSideways() throws {
        var design = TextDesignPreset.subtitle.design
        design.isVertical = true
        let one = try #require(TextLayout(text: TextContent("縦書き"), design: design, fontSize: 40))
        let two = try #require(TextLayout(text: TextContent("縦書き\nです"), design: design, fontSize: 40))
        #expect(one.contentSize.height > one.contentSize.width * 2)
        #expect(two.contentSize.width > one.contentSize.width * 1.8)
        #expect(two.contentSize.height == one.contentSize.height)
    }

    @Test
    func shadowScalesWithTheDrawingScale() throws {
        var design = TextDesignPreset.subtitle.design
        design.outlines = []
        design.shadows = [.init(color: .black, offsetX: 0.5, offsetY: 0, blur: 0)]
        let layout = try #require(TextLayout(text: TextContent("■"), design: design, fontSize: 20))
        let one = try #require(layout.makeImage(scale: 1))
        let three = try #require(layout.makeImage(scale: 3))
        #expect(three.width == one.width * 3)
        #expect(try Pixels(three).alpha(at: CGPoint(x: three.width / 2 + 45, y: three.height / 2)) > 0.9)
    }

    @Test
    func innerShadowStaysInsideTheGlyphs() throws {
        var design = TextDesignPreset.subtitle.design
        design.outlines = []
        design.fill = .solid(.white)
        design.shadows = [.init(kind: .inner, color: .black, offsetX: 0, offsetY: 0.2, blur: 0)]
        let layout = try #require(TextLayout(text: TextContent("■"), design: design, fontSize: 40))
        let image = try #require(layout.makeImage(scale: 2))
        let pixels = try Pixels(image)
        #expect(pixels.alpha(at: CGPoint(x: 1, y: 1)) == 0)
        #expect(pixels.color(at: CGPoint(x: image.width / 2, y: image.height / 2)).green > 0.9)
    }

    @Test
    func lineBandsFollowEachLine() throws {
        let layout = try #require(
            TextLayout(text: TextContent("MMMMMMMM\nM"), design: TextDesignPreset.highlight.design, fontSize: 40)
        )
        let pixels = try Pixels(#require(layout.makeImage()))
        let left = CGFloat(pixels.width) * 0.1
        #expect(pixels.alpha(at: CGPoint(x: left, y: CGFloat(pixels.height) * 0.25)) > 0.9)
        #expect(pixels.alpha(at: CGPoint(x: left, y: CGFloat(pixels.height) * 0.75)) == 0)
        #expect(pixels.alpha(at: CGPoint(x: CGFloat(pixels.width) / 2, y: CGFloat(pixels.height) / 2)) > 0.9)
    }

    @Test
    func wrapsLinesLongerThanTheWrapLength() throws {
        let text = TextContent("one two three four five six")
        let whole = try #require(TextLayout(text: text, design: plain, fontSize: 40))
        let limit = whole.textSize.width / 3
        let wrapped = try #require(TextLayout(text: text, design: plain, fontSize: 40, wrap: .init(length: limit)))
        #expect(whole.lineCount == 1)
        #expect(wrapped.lineCount >= 3)
        #expect(wrapped.textSize.width <= limit)
    }

    @Test
    func typedBreaksStayWhenWrapping() throws {
        let wrap = TextLayout.Wrap(length: 10_000)
        let layout = try #require(TextLayout(text: TextContent("one\ntwo"), design: plain, fontSize: 40, wrap: wrap))
        #expect(layout.lineCount == 2)
    }

    @Test
    func justifyingStretchesWrappedLinesToTheLongest() throws {
        let text = TextContent("aaaa aa aaaaaaa a aaa")
        let whole = try #require(TextLayout(text: text, design: plain, fontSize: 40))
        let wrap = TextLayout.Wrap(length: whole.textSize.width / 2, justifies: true)
        let ragged = try #require(
            TextLayout(text: text, design: plain, fontSize: 40, wrap: .init(length: wrap.length))?.makeImage()
        )
        let justified = try #require(TextLayout(text: text, design: plain, fontSize: 40, wrap: wrap)?.makeImage())
        #expect(justified.width == ragged.width)
        #expect(try endOfFirstLine(in: justified) > endOfFirstLine(in: ragged) + 10)
    }

    @Test
    func underlineRunsUnderTheSpaces() throws {
        var underlined = plain
        underlined.isUnderlined = true
        let text = TextContent("a a")
        let without = try #require(TextLayout(text: text, design: plain, fontSize: 80)?.makeImage())
        let with = try #require(TextLayout(text: text, design: underlined, fontSize: 80)?.makeImage())
        #expect(try inkedRows(of: without, column: 0.5) == 0)
        #expect(try inkedRows(of: with, column: 0.5) > 0)
    }

    @Test
    func verticalTextHasNoUnderline() throws {
        var design = plain
        design.isVertical = true
        var underlined = design
        underlined.isUnderlined = true
        let text = TextContent("a a")
        let without = try #require(TextLayout(text: text, design: design, fontSize: 80)?.makeImage())
        let with = try #require(TextLayout(text: text, design: underlined, fontSize: 80)?.makeImage())
        #expect(try inkedColumns(of: with, row: 0.5) == inkedColumns(of: without, row: 0.5))
    }

    private let plain = TextDesign(base: .subtitle, fontName: "HelveticaNeue-Bold", alignment: .leading, fill: .solid(.white))

    private func inkedRows(of image: CGImage, column: CGFloat) throws -> Int {
        let pixels = try Pixels(image)
        return (0..<pixels.height).count {
            pixels.alpha(at: CGPoint(x: CGFloat(pixels.width) * column, y: CGFloat($0))) > 0.5
        }
    }

    /// The last column with ink in the top quarter of the image, where the first of three or more lines is
    private func endOfFirstLine(in image: CGImage) throws -> Int {
        let pixels = try Pixels(image)
        return (0..<pixels.height / 4).compactMap { row in
            (0..<pixels.width).last { pixels.alpha(at: CGPoint(x: $0, y: row)) > 0.5 }
        }
        .max() ?? 0
    }

    private func inkedColumns(of image: CGImage, row: CGFloat) throws -> Int {
        let pixels = try Pixels(image)
        return (0..<pixels.width).count {
            pixels.alpha(at: CGPoint(x: CGFloat($0), y: CGFloat(pixels.height) * row)) > 0.5
        }
    }
}

@Suite
struct TextTypefaceTests {
    @Test
    func latinOnlyTextUsesLatinFont() {
        let design = TextDesignPreset.thumbnail.design
        #expect(design.fontName(for: TextContent("Epic WIN! 100%")) == "HelveticaNeue-CondensedBlack")
        #expect(design.fontName(for: TextContent("神回 WIN")) == "HiraginoSans-W8")
        #expect(design.fontName(for: TextContent("ＷＩＮ")) == "HiraginoSans-W8")
        #expect(design.fontName(for: TextContent("123!")) == "HiraginoSans-W8")
    }

    @Test(arguments: TextDesignPreset.allCases)
    func vietnameseIsDrawnInOneFont(preset: TextDesignPreset) throws {
        let string = "Tiếng Việt Zażółć İstanbul"
        #expect(try Set(fontNames(drawing: string, in: preset.design)).count == 1)
    }

    @Test
    func vlogDrawsDigitsInExpandedSystemFont() throws {
        let design = TextDesignPreset.vlog.design
        #expect(design.fontName(for: TextContent("15:00")) == TextSystemFont.expandedBold.rawValue)
        let names = try fontNames(drawing: "15:00 中華街", in: design)
        #expect(names.first?.contains("Expanded") == true)
        #expect(names.last == "HiraginoSans-W6")
    }

    @Test
    func pickedFontIsUsedForLatinText() {
        var design = TextDesignPreset.thumbnail.design
        design.fontName = "Georgia-Bold"
        design.latinFontName = "Georgia-Bold"
        #expect(design.fontName(for: TextContent("WIN")) == "Georgia-Bold")
        #expect(design.fontName(for: TextContent("神回")) == "Georgia-Bold")
    }

    @Test
    func missingFontFallsBackToBaseDesignFont() {
        var design = TextDesignPreset.thumbnail.design
        design.fontName = "NoSuchFont-Black"
        #expect(design.fontName(for: TextContent("サムネ")) == "HiraginoSans-W8")
    }

    /// The fonts Core Text draws the runs of `string` in, fallbacks included
    private func fontNames(drawing string: String, in design: TextDesign) throws -> [String] {
        let font = TextTypeface.font(for: design, string: string, size: 40)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: string, attributes: [.init(kCTFontAttributeName as String): font])
        )
        let runs = try #require(CTLineGetGlyphRuns(line) as? [CTRun])
        return runs.compactMap { run -> String? in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else {
                return nil
            }
            return CTFontCopyPostScriptName(unsafeDowncast(value as AnyObject, to: CTFont.self)) as String
        }
    }
}

/// The pixels of an image, drawn once so that reading many of them stays cheap
private struct Pixels {
    struct Color {
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double
    }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: TextBitmap.colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try #require(context.data)
        bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }

    /// - Parameter point: Measured from the top left corner
    func alpha(at point: CGPoint) -> Double {
        color(at: point).alpha
    }

    func color(at point: CGPoint) -> Color {
        let offset = (Int(point.y) * width + Int(point.x)) * 4
        let alpha = Double(bytes[offset + 3]) / 255
        guard alpha > 0 else { return Color(red: 0, green: 0, blue: 0, alpha: 0) }
        return Color(
            red: Double(bytes[offset]) / 255 / alpha,
            green: Double(bytes[offset + 1]) / 255 / alpha,
            blue: Double(bytes[offset + 2]) / 255 / alpha,
            alpha: alpha
        )
    }
}
