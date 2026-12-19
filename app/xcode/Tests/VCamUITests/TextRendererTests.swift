import CoreGraphics
import Testing
import VCamEntity
@testable import VCamUI

@MainActor
@Suite
struct TextRendererTests {
    private let configuration = TextObjectConfiguration(text: "VCam", fontSize: 64)

    private func renderer(displayScale: Double, renderScale: Double) -> TextRenderer {
        TextRenderer(layout: .init(configuration: configuration, displayScale: displayScale, renderScale: renderScale))
    }

    @Test
    func renderScaleOnlyChangesTheBitmap() {
        let canvasSized = renderer(displayScale: 1, renderScale: 1)
        let outputSized = renderer(displayScale: 1, renderScale: 3)

        #expect(outputSized.textureSize.width > canvasSized.textureSize.width * 2.9)
        #expect(abs(outputSized.size.width - canvasSized.size.width) < 1)
        #expect(abs(outputSized.layoutSize.width - canvasSized.layoutSize.width) < 1)
    }

    @Test
    func aResolutionChangeRerasterizes() {
        let renderer = renderer(displayScale: 1, renderScale: 1)
        let canvasSize = renderer.size

        renderer.setScale(display: 1, render: 2)

        #expect(renderer.textureSize.width > canvasSize.width * 1.9)
        #expect(abs(renderer.size.width - canvasSize.width) < 1)
    }

    /// A scale that round-trips back with float noise must not rasterize again
    @Test
    func aSubPixelScaleChangeIsIgnored() {
        let renderer = renderer(displayScale: 2, renderScale: 1.5)
        let textureSize = renderer.textureSize

        renderer.setScale(display: 2.0001, render: 1.5)

        #expect(renderer.textureSize == textureSize)
    }

    @Test
    func anInvalidScaleIsIgnored() {
        let renderer = renderer(displayScale: 1, renderScale: 1)
        let textureSize = renderer.textureSize

        renderer.setScale(display: 2, render: 0)
        renderer.setScale(display: .nan, render: 2)

        #expect(renderer.textureSize == textureSize)
    }

    /// A scene keeps only the region its text was shown in, so the room a text takes must not change
    @Test
    func outlinesGrowTheBitmapWithoutMovingTheLinesApart() {
        let plain = TextObjectConfiguration(text: "A\nB", fontSize: 64)
        var outlined = plain
        outlined.outlines = [.init(width: 10)]

        let (plainSize, outlinedSize) = (TextRenderer.measure(plain), TextRenderer.measure(outlined))

        #expect(outlinedSize.width == plainSize.width + 20)
        #expect(outlinedSize.height == plainSize.height + 20)
    }

    @Test
    func textWrapsAtTheCharacterLimit() {
        let whole = TextObjectConfiguration(text: "あいうえおかきくけこ", fontName: "HiraginoSans-W6", fontSize: 64)
        var wrapped = whole
        wrapped.wrapCharacters = 5

        #expect(TextRenderer.measure(whole) == CGSize(width: 640, height: 64))
        #expect(TextRenderer.measure(wrapped) == CGSize(width: 320, height: 128))
    }

    @Test
    func aLineHeightAddsItsRoomAboveTheFirstLine() {
        var configuration = TextObjectConfiguration(text: "あ\nい", fontName: "HiraginoSans-W6", fontSize: 64)
        configuration.lineHeight = 1.5

        #expect(TextRenderer.measure(configuration) == CGSize(width: 64, height: 192))
    }

    @Test
    func textOfOnlyWhitespaceKeepsTheHeightOfALine() {
        let empty = TextObjectConfiguration(text: "", fontName: "HiraginoSans-W6", fontSize: 64)

        #expect(TextRenderer.measure(empty).height == 64)
        #expect(TextRenderer.renderImage(empty).extent.height == 64)
    }

    /// A text too large for a texture is drawn with fewer pixels, without taking less room on the canvas
    @Test
    func aTextOverTheTextureLimitKeepsItsSize() {
        let long = TextObjectConfiguration(text: String(repeating: "VCam\n", count: 1000), fontSize: 64)
        let renderer = TextRenderer(layout: .init(configuration: long, displayScale: 1, renderScale: 1))

        #expect(renderer.size == TextRenderer.measure(long))
        #expect(renderer.size.height > CGFloat(RenderTextureManager.maximumTextureSide))
        #expect(renderer.textureSize.height <= CGFloat(RenderTextureManager.maximumTextureSide) + 1)
    }
}
