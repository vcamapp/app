import Testing
import CoreGraphics
@testable import VCamUI

@MainActor
@Suite
struct TextObjectPlacementTests {
    private let canvasSize = CGSize(width: 1920, height: 1080)
    private let layoutSize = CGSize(width: 400, height: 200)

    @Test
    func scaleRejectsInvalidDimensions() {
        #expect(TextObjectPlacement.scale(
            region: .init(x: 0, y: 0, width: 0, height: 0.2),
            layoutSize: layoutSize,
            canvasSize: canvasSize
        ) == nil)
        #expect(TextObjectPlacement.scale(
            region: .init(x: 0, y: 0, width: 0.2, height: 0.2),
            layoutSize: .zero,
            canvasSize: canvasSize
        ) == nil)
        #expect(TextObjectPlacement.scale(
            region: .init(x: 0, y: 0, width: .infinity, height: 0.2),
            layoutSize: layoutSize,
            canvasSize: canvasSize
        ) == nil)
    }

    @Test
    func scaleFitsWithoutStretching() {
        let scale = TextObjectPlacement.scale(
            region: .init(x: 0, y: 0, width: 0.5, height: 0.5),
            layoutSize: layoutSize,
            canvasSize: canvasSize
        )

        #expect(scale == 2.4)
    }

    /// Setting up an object again must not move it, or it creeps toward the center with every scene load
    @Test
    func settingUpAStoredPlacementAgainKeepsIt() {
        let canvasSize = CGSize(width: 1280, height: 720)
        for pixel in 1..<640 {
            let stored = CGRect(
                x: CGFloat(Float(Double(pixel) / 1280)), y: CGFloat(Float(Double(-pixel) / 720)),
                width: CGFloat(Float(Double(pixel) / 1280)), height: 0.5
            )
            let rect = SceneObjectManager.textureRect(
                region: stored, crop: .unit, textureSize: .init(width: pixel, height: pixel), canvasSize: canvasSize
            )
            #expect(rect == CGRect(x: pixel, y: -pixel, width: pixel, height: pixel))
        }
    }
}
