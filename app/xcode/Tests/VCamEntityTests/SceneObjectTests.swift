import Testing
import Foundation
@testable import VCamEntity

@Suite
struct SceneObjectTests {
    private static let texture = VCamScene.RenderTexture(
        width: 640, height: 360, region: .unplaced, crop: .init(rect: .unit), filter: nil
    )

    private static let placeableTypes: [VCamScene.ObjectType] = [
        .image(id: "A", state: .unplaced(size: .init(width: 0.2, height: 0.1))),
        .video(id: "B.mp4", state: .init(texture: texture, isLooping: true, isMuted: true)),
        .screen(id: "1", state: .init(captureType: .display, texture: texture)),
        .captureDevice(id: "2", state: texture),
        .web(state: .init(url: nil, path: nil, fps: 6, css: nil, js: nil, texture: texture)),
    ]

    @Test(arguments: placeableTypes)
    func anObjectHasNoPlacementUntilItIsPlaced(type: VCamScene.ObjectType) {
        var object = SceneObject(type: type)
        #expect(object.placement == nil)

        let placement = CGRect(x: 0.25, y: -0.5, width: 0.5, height: 0.25)
        object.placement = placement

        #expect(object.placement == placement)
    }

    @Test
    func theAvatarAndTheWindTakeNoPlacement() {
        var avatar = SceneObject(id: SceneObject.avatarID, type: .avatar(state: .zero, zoom: nil, posture: nil))
        var wind = SceneObject(type: .randomWind)
        let before = (avatar, wind)

        avatar.placement = .unit
        wind.placement = .unit

        #expect(avatar == before.0)
        #expect(wind == before.1)
    }

    @Test(arguments: placeableTypes)
    func theFilterIsKeptWithTheObject(type: VCamScene.ObjectType) {
        var object = SceneObject(type: type)
        let filter = ImageFilterConfiguration(filters: [.init(type: .blur(.init(radius: 4)))])

        object.filter = filter

        #expect(object.filter == filter)
    }

    /// A source shows its frames without drawing them only while it has no filter
    @Test
    func aConfigurationWithoutFiltersMakesNoFilter() {
        #expect(ImageFilter(applying: nil) == nil)
        #expect(ImageFilter(applying: .init(filters: [])) == nil)

        let configuration = ImageFilterConfiguration(filters: [.init(type: .blur(.init(radius: 4)))])
        #expect(ImageFilter(applying: configuration)?.configuration == configuration)
    }

    @Test
    func theCameraOfTheAvatarKeepsItsPostureAndLeavesOutTheDefaultZoom() {
        var posture = VCamScene.Posture()
        posture.kind = "seated"
        var avatar = SceneObject(id: SceneObject.avatarID, type: .avatar(state: .zero, zoom: 2, posture: posture))

        avatar.setAvatarCamera(position: .init(1, 2, 3), rotation: .init(4, 5, 6), zoom: 1)

        let state = VCamScene.Solid(position: .init(vector: .init(1, 2, 3)), rotation: .init(vector: .init(4, 5, 6)))
        #expect(avatar.type == .avatar(state: state, zoom: nil, posture: posture))
    }

    @Test
    func anObjectSavedBeforeHidingAndLockingWereAddedIsShownAndUnlocked() throws {
        let json = #"{"id":6,"name":"Rain","type":{"wind":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0.5,"y":0.2,"z":-0.8}}}}}"#

        let object = try JSONDecoder().decode(SceneObject.self, from: Data(json.utf8))

        #expect(!object.isHidden)
        #expect(!object.isLocked)
    }
}
