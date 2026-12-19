import CoreGraphics
import CoreImage
import Testing
import VCamEntity
@testable import VCamUI

@MainActor
@Suite
struct RenderTextureManagerTests {
    private let id: Int32 = 1
    private let placement = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1)

    /// A text shown on screen through a manager of its own
    private func shownText(_ text: String) async -> (RenderTextureManager, TextRenderer) {
        let manager = RenderTextureManager()
        let renderer = TextRenderer(layout: layout(text))
        manager.set(renderer, id: id)
        manager.allocateTexture(id: id, size: renderer.textureSize)
        await manager.waitForStaticTextures(timeout: .seconds(5))
        return (manager, renderer)
    }

    private func layout(_ text: String, fill: TextObjectConfiguration.Fill = .solid(.white)) -> TextRenderer.Layout {
        .init(configuration: .init(text: text, fontSize: 64, fill: fill), displayScale: 1, renderScale: 1)
    }

    @Test
    func aResizedTextKeepsItsPlacementUntilTheNewTextureIsWritten() async throws {
        let (manager, renderer) = await shownText("VCam")

        renderer.layout = layout("VCam API demo")
        manager.holdPlacement(placement, id: id)
        #expect(manager.heldPlacement(id: id) == placement)

        await waitUntil { manager.heldPlacement(id: id) == nil }
        #expect(manager.content(id: id)?.texture.width == Int(renderer.textureSize.width))
    }

    /// A subtitle restyled to another size keeps something on screen until the new pixels exist
    @Test
    func aResizedTextShowsTheOldTextureUntilTheNewOneIsWritten() async throws {
        let (manager, renderer) = await shownText("VCam")
        let shown = try #require(manager.content(id: id)?.texture)

        renderer.layout = layout("VCam API demo")
        #expect(manager.content(id: id)?.texture === shown)

        await waitUntil { manager.content(id: id)?.texture !== shown }
        #expect(manager.content(id: id)?.texture.width == Int(renderer.textureSize.width))
    }

    /// A same-sized texture is written in place, so the new content is on screen at once
    @Test
    func aSameSizedChangeHoldsNothing() async {
        let (manager, renderer) = await shownText("VCam")

        renderer.layout = layout("VCam", fill: .solid(.black))
        manager.holdPlacement(placement, id: id)

        #expect(manager.heldPlacement(id: id) == nil)
    }

    @Test
    func removingTheTextureDropsTheHold() async {
        let (manager, renderer) = await shownText("VCam")

        renderer.layout = layout("VCam API demo")
        manager.holdPlacement(placement, id: id)
        manager.remove(id: id)

        #expect(manager.heldPlacement(id: id) == nil)
    }

    /// Metal aborts the app on a texture over its limit
    @Test(arguments: [
        (CGSize(width: 1280, height: 720), 1280, 720),
        (CGSize(width: 32768, height: 8192), 16384, 4096),
        (CGSize(width: 1, height: 1e12), 1, 16384),
        (CGSize(width: 0, height: 0), 1, 1),
        (CGSize(width: CGFloat.nan, height: CGFloat.infinity), 1, 1),
    ])
    func textureDimensionsStayWithinWhatMetalAllows(size: CGSize, width: Int, height: Int) {
        let dimensions = RenderTextureManager.textureDimensions(for: size)
        #expect(dimensions.width == width)
        #expect(dimensions.height == height)
    }

    @Test
    func anImageOverTheTextureLimitIsShown() async throws {
        let manager = RenderTextureManager()
        let image = CIImage(color: .red).cropped(to: .init(x: 0, y: 0, width: 20000, height: 10))
        manager.set(StaticImageRenderer(image: image), id: id)

        manager.allocateTexture(id: id, size: image.extent.size)
        await manager.waitForStaticTextures(timeout: .seconds(5))

        #expect(manager.content(id: id)?.texture.width == RenderTextureManager.maximumTextureSide)
    }
}
