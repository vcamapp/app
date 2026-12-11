import Testing
import VCamTextDesign

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@Suite
struct TextDesignTests {
    @Test(arguments: TextDesignPreset.allCases)
    func roundTripsThroughJSON(preset: TextDesignPreset) throws {
        var design = preset.design
        design.fill = .gradient(.init(colors: [.yellow, .red, .pink], kind: .radial, angle: 45))
        design.shadows.append(.init(color: .white, offsetX: 0, offsetY: 0, blur: 0.2))
        design.isVertical = true
        design.textCase = .capitalized
        design.tracking = 0.1
        let data = try JSONEncoder().encode(design)
        #expect(try JSONDecoder().decode(TextDesign.self, from: data) == design)
    }

    @Test
    func readsMissingKeysFromBase() throws {
        let json = #"{"base":"telop","width":0.7}"#
        let design = try JSONDecoder().decode(TextDesign.self, from: Data(json.utf8))
        var expected = TextDesignPreset.telop.design
        expected.width = 0.7
        expected.latinFontName = nil
        #expect(design == expected)
    }

    @Test
    func lineDecorationsAreWrittenOnlyWhenSet() throws {
        var design = TextDesignPreset.subtitle.design
        let plain = try #require(String(data: JSONEncoder().encode(design), encoding: .utf8))
        #expect(!plain.contains("isUnderlined"))
        #expect(!plain.contains("hasStrikethrough"))

        design.isUnderlined = true
        design.hasStrikethrough = true
        let data = try JSONEncoder().encode(design)
        #expect(try JSONDecoder().decode(TextDesign.self, from: data) == design)
    }

    @Test
    func roundTripsWithoutLatinFont() throws {
        var design = TextDesignPreset.thumbnail.design
        design.latinFontName = nil
        let data = try JSONEncoder().encode(design)
        #expect(try JSONDecoder().decode(TextDesign.self, from: data).latinFontName == nil)
    }

    @Test
    func telopAccentRecolorsFillAndOuterOutline() {
        let design = TextDesignPreset.telop.design.withAccent(.green)
        #expect(design.fill == .solid(.green))
        #expect(design.outlines.map(\.color) == [.white, .green])
        #expect(design.accent == .green)
    }

    @Test(arguments: [TextDesignPreset.label, .highlight, .captionMeme])
    func plateAccentRecolorsPlateWithReadableText(preset: TextDesignPreset) {
        let design = preset.design.withAccent(.yellow)
        #expect(design.plate?.color == .yellow)
        #expect(design.fill == .solid(.black))
        #expect(preset.design.withAccent(.black).fill == .solid(.white))
    }

    @Test
    func textCaseTransformsLatinLetters() {
        #expect(TextDesign.TextCase.uppercase.apply(to: "abc あ") == "ABC あ")
        #expect(TextDesign.TextCase.lowercase.apply(to: "ABC") == "abc")
        #expect(TextDesign.TextCase.capitalized.apply(to: "hello world") == "Hello World")
    }

    @Test
    func shadowWithoutKindReadsAsOuter() throws {
        let json = #"{"color":{"red":0,"green":0,"blue":0,"alpha":1},"offsetX":0.1,"offsetY":0.1,"blur":0}"#
        let shadow = try JSONDecoder().decode(TextDesign.Shadow.self, from: Data(json.utf8))
        #expect(shadow.kind == .outer)
    }

    @Test
    func plateWithoutSpanReadsAsHugging() throws {
        let json = #"{"kind":"band","color":{"red":1,"green":1,"blue":1,"alpha":1}}"#
        let plate = try JSONDecoder().decode(TextDesign.Plate.self, from: Data(json.utf8))
        #expect(!plate.spansPicture)
        #expect(plate.padding == 0.3)
    }
}
