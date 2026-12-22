import AppKit
import VCamBridge
import VCamControl
import VCamData
import VCamEntity
import struct SwiftUI.Image

extension AnyVCamActionConfiguration {
    static let scriptName = "script.applescript"

    /// The actions the running app can perform
    @MainActor static var templates: [Self] {
        allTemplates.filter {
            if case .accessory = $0 { AccessoryControl.provider != nil } else { true }
        }
    }

    private static let allTemplates: [Self] = [
        .emoji(configuration: .default),
        .message(configuration: .default),
        .motion(configuration: .default),
        .blendShape(configuration: .default),
        .wait(configuration: .default),
        .resetCamera(configuration: .default),
        .loadScene(configuration: .default),
        .accessory(configuration: .default),
        .appleScript(configuration: .default),
    ]

    var name: String {
        switch self {
        case .emoji: String(localized: .emoji)
        case .message: String(localized: .subtitle)
        case .motion: String(localized: .motion)
        case .blendShape: String(localized: .facialExpression)
        case .wait: String(localized: .wait)
        case .resetCamera: String(localized: .resetModelPosition)
        case .loadScene: String(localized: .loadScene)
        case .accessory: String(localized: .accessories)
        case .appleScript: "AppleScript"
        }
    }

    var icon: Image {
        switch self {
        case .emoji: Image(systemName: "smiley")
        case .message: Image(systemName: "text.bubble")
        case .motion: Image(systemName: "figure.wave")
        case .blendShape: Image(systemName: "face.smiling")
        case .wait: Image(systemName: "timer")
        case .resetCamera: Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
        case .loadScene: Image(systemName: "square.3.stack.3d.top.fill")
        case .accessory: Image(systemName: "eyeglasses")
        case .appleScript: Image(systemName: "applescript")
        }
    }

    @MainActor
    func run(in shortcut: VCamShortcut) async throws {
        switch self {
        case .emoji(let configuration):
            guard !configuration.emoji.isEmpty else {
                throw VCamActionError(String(localized: .isNotSetYet(String(localized: .emoji))))
            }
            try EmojiControl.show(configuration.emoji)
        case .message(let configuration):
            UniState.shared.subtitle = configuration.text
        case .motion(let configuration):
            MotionControl.toggle(id: configuration.motionID, trigger: .shortcut)
        case .blendShape(let configuration):
            guard !configuration.blendShape.isEmpty else {
                throw VCamActionError(String(localized: .isNotSetYet(String(localized: .facialExpression))))
            }
            ExpressionControl.toggle(name: configuration.blendShape)
        case .wait(let configuration):
            try await Task.sleep(for: .seconds(configuration.duration))
        case .resetCamera:
            await CameraControl.resetCameraByUser()
        case .loadScene(let configuration):
            try await SceneControl.loadScene(id: configuration.sceneId, animation: nil, on: SceneManager.shared)
        case .accessory(let configuration):
            guard !configuration.accessoryID.isEmpty else {
                throw VCamActionError(String(localized: .isNotSetYet(String(localized: .accessories))))
            }
            do {
                try await AccessoryControl.perform(configuration.operation, id: configuration.accessoryID)
            } catch let error as AccessoryControlError {
                throw VCamActionError(String(localized: error.message))
            }
        case .appleScript(let configuration):
            do {
                try await NSAppleScript.execute(contentsOf: .shortcutResource(id: shortcut.id, actionId: configuration.id, name: Self.scriptName))
            } catch {
                throw VCamActionError(error.localizedDescription)
            }
        }
    }

    func deleteResources(in shortcut: VCamShortcut) {
        try? FileManager.default.removeItem(at: .shortcutResourceActionDirectory(id: shortcut.id, actionId: id))
    }
}

private extension AccessoryControlError {
    var message: LocalizedStringResource {
        switch self {
        case .notFound: .accessoryNotFound
        case .avatarNotLoaded: .avatarNotLoaded
        case .notWearable: .accessoryNotWearable
        }
    }
}
