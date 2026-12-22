import Foundation
import Observation
import VCamControl
import VCamEntity

/// Sets a global hook while `body` runs, and puts back the one set before afterwards
@MainActor
func replacing<Root, Value, Result>(
    _ keyPath: ReferenceWritableKeyPath<Root, Value>, of root: Root, with value: Value, during body: () async throws -> Result
) async rethrows -> Result {
    let original = root[keyPath: keyPath]
    root[keyPath: keyPath] = value
    defer {
        root[keyPath: keyPath] = original
    }
    return try await body()
}

@MainActor
@Observable
final class MockTrackingProvider: TrackingControlling {
    var sources: [TrackingControl.Source]

    init(sources: [TrackingControl.Source]) {
        self.sources = sources
    }
}

@MainActor
@Observable
final class MockShortcutProvider: ShortcutControlling {
    var shortcuts: [VCamShortcut]
    var runningShortcutIDs: Set<UUID> = []
    var error: (any Error)?
    private(set) var performedIDs: [UUID] = []

    init(shortcuts: [VCamShortcut]) {
        self.shortcuts = shortcuts
    }

    func perform(_ shortcut: VCamShortcut) async throws {
        if let error {
            throw error
        }
        performedIDs.append(shortcut.id)
    }
}

@MainActor
final class MockAccessoryProvider: AccessoryControlling {
    private(set) var accessories: [WearableAccessory]
    var error: AccessoryControlError?

    init(accessories: [WearableAccessory]) {
        self.accessories = accessories
    }

    func setWorn(_ isWorn: Bool, id: String) async throws {
        if let error {
            throw error
        }
        accessories = accessories.map { $0.id == id ? .init(id: id, name: $0.name, isWorn: isWorn) : $0 }
    }
}

@MainActor
@Observable
final class MockRecordingProvider: RecordingControlling {
    var state = RecordingControl.State.idle
    var startError: (any Error)?
    private(set) var stopCount = 0

    func start() async throws {
        if let startError {
            throw startError
        }
        state = .recording(startedAt: .now.addingTimeInterval(-3))
    }

    func stop() async {
        stopCount += 1
        state = .idle
    }
}

@MainActor
@Observable
final class MockSceneObjectProvider: SceneObjectControlling {
    var objects: [SceneObjectControl.Object] = [
        .init(id: SceneObject.avatarID, kind: .avatar, name: "", isHidden: false, isLocked: false, placement: nil),
        .init(id: 1, kind: .text, name: "Title", isHidden: true, isLocked: false, placement: CGRect(x: 0.1, y: -0.2, width: 0.5, height: 0.25)),
    ]
    var changes: [(id: Int32, change: SceneObjectControl.Change)] = []
    var animations: [(id: Int32, placement: SceneObjectControl.PlacementChange, animation: ControlAnimation)] = []
    var addedTexts: [TextObjectConfiguration] = []
    var updatedTexts: [TextObjectConfiguration] = []
    var addedImageWasReadable: Bool?
    var addedWebs: [(url: URL, size: CGSize, fps: Int)] = []
    var subtitleStyle = SceneObjectControl.SubtitleStyle(configuration: .init(fontName: "Base"), x: 0, bottomY: -0.47, size: 1)
    var defaultTextConfiguration: TextObjectConfiguration { .init(fontName: "Default", fontSize: 100) }
    var textPresets: [SceneObjectControl.TextPreset] { [.init(id: "bold", name: "Bold")] }
    var fontNames: [String] { ["Base", "Default", "Preset", "Chosen"] }

    func update(id: Int32, change: SceneObjectControl.Change) throws {
        guard id != 99 else { throw SceneObjectControlError.notFound }
        guard id != 98 || change.isAllowedWhileLocked else { throw SceneObjectControlError.locked }
        changes.append((id, change))
    }

    func animatePlacement(id: Int32, placement: SceneObjectControl.PlacementChange, animation: ControlAnimation) async throws {
        guard id != 98 else { throw SceneObjectControlError.locked }
        animations.append((id, placement, animation))
    }

    var fades: [(id: Int32, isHidden: Bool, animation: ControlAnimation)] = []
    var animatedSubtitleStyles: [(style: SceneObjectControl.SubtitleStyle, animation: ControlAnimation)] = []

    func animateVisibility(id: Int32, isHidden: Bool, animation: ControlAnimation) async throws {
        fades.append((id, isHidden, animation))
    }

    func animateSubtitleStyle(_ style: SceneObjectControl.SubtitleStyle, animation: ControlAnimation) async {
        animatedSubtitleStyles.append((style, animation))
    }

    func move(id: Int32, toIndex index: Int) throws {}

    func duplicate(id: Int32) async throws -> Int32 {
        guard id != SceneObject.avatarID else { throw SceneObjectControlError.notDuplicable }
        return 2
    }

    func remove(id: Int32) throws {
        guard id != SceneObject.avatarID else { throw SceneObjectControlError.notRemovable }
    }

    func applyingTextPreset(id: String, to configuration: TextObjectConfiguration) throws -> TextObjectConfiguration {
        guard id == "bold" else { throw SceneObjectControlError.presetNotFound }
        var configuration = configuration
        configuration.fontName = "Preset"
        return configuration
    }

    func addText(_ configuration: TextObjectConfiguration) -> Int32 {
        addedTexts.append(configuration)
        return 5
    }

    func textConfiguration(id: Int32) throws -> TextObjectConfiguration {
        guard id != SceneObject.avatarID else { throw SceneObjectControlError.typeMismatch }
        return .init(text: "Hello", fontName: "Base", fontSize: 100)
    }

    func updateText(id: Int32, configuration: TextObjectConfiguration) throws {
        updatedTexts.append(configuration)
    }

    func setSubtitleStyle(_ style: SceneObjectControl.SubtitleStyle) {
        subtitleStyle = style
    }

    func addImage(fileURL: URL) throws -> Int32 {
        addedImageWasReadable = FileManager.default.contents(atPath: fileURL.path(percentEncoded: false)) == Data("image".utf8)
        return 6
    }

    func addWeb(url: URL, size: CGSize, fps: Int) -> Int32 {
        addedWebs.append((url, size, fps))
        return 7
    }

    func updateWeb(id: Int32, url: URL?, size: CGSize?, fps: Int?) throws {}

    var addedVideos: [(fileExtension: String, isLooping: Bool, isMuted: Bool)] = []
    var videoChanges: [(id: Int32, change: SceneObjectControl.VideoChange)] = []
    var acceptsVideos = true
    var videoError: SceneObjectControlError?

    func addVideo(fileURL: URL, isLooping: Bool, isMuted: Bool) async throws -> Int32 {
        guard acceptsVideos else { throw SceneObjectControlError.invalidVideo }
        addedVideos.append((fileURL.pathExtension, isLooping, isMuted))
        return 8
    }

    func videoState(id: Int32) async throws -> SceneObjectControl.VideoState {
        if let videoError { throw videoError }
        return .init(duration: 2.5, time: 0, isPlaying: true, isLooping: true, isMuted: true)
    }

    func updateVideo(id: Int32, change: SceneObjectControl.VideoChange) throws {
        videoChanges.append((id, change))
    }
}
