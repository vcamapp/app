#if canImport(Darwin)
import Foundation
import simd

/// An object of a scene. The app edits the very value the scene file stores, so what is on screen and what is saved
/// can't drift apart
public typealias SceneObject = VCamScene.Object

public extension VCamScene.Object {
    static let avatarID: Int32 = -123
    static let subtitleID: Int32 = -124

    init(id: Int32 = .random(in: 0..<Int32.max), type: VCamScene.ObjectType) {
        self.init(id: id, name: "", type: type, isHidden: false, isLocked: false)
    }

    /// The canvas-normalized placement: the origin is the offset of the rect's center from
    /// the canvas center, the size is relative to the canvas. nil for types without an
    /// on-canvas rect and for an object that has not been placed yet.
    var placement: CGRect? {
        get {
            let rect: CGRect? = switch type {
            case .avatar, .wind: nil
            case let .image(_, image): image.isPlaced ? image.rect : nil
            case let .text(text): text.region.rect
            case .video, .screen, .captureDevice, .web: texture?.region.rect
            }
            // `CGRect.width` is never negative, so the unplaced sentinel only shows in the size
            return rect.flatMap { $0.size.width > 0 && $0.size.height > 0 ? $0 : nil }
        }
        set {
            guard let newValue else { return }
            switch type {
            case .avatar, .wind:
                break
            case let .image(id, image):
                var image = image
                image.x = Float(newValue.origin.x)
                image.y = Float(newValue.origin.y)
                image.width = Float(newValue.width)
                image.height = Float(newValue.height)
                type = .image(id: id, state: image)
            case let .text(text):
                var text = text
                text.region = .init(rect: newValue)
                type = .text(state: text)
            case .video, .screen, .captureDevice, .web:
                texture?.region = .init(rect: newValue)
            }
        }
    }

    /// The texture of the types that show a part of what a source renders
    var texture: VCamScene.RenderTexture? {
        get {
            switch type {
            case .avatar, .image, .text, .wind: nil
            case let .video(_, state): state.texture
            case let .screen(_, state): state.texture
            case let .captureDevice(_, state): state
            case let .web(state): state.texture
            }
        }
        set {
            guard let newValue else { return }
            switch type {
            case .avatar, .image, .text, .wind:
                break
            case let .video(id, state):
                var state = state
                state.texture = newValue
                type = .video(id: id, state: state)
            case let .screen(id, state):
                var state = state
                state.texture = newValue
                type = .screen(id: id, state: state)
            case .captureDevice(let id, _):
                type = .captureDevice(id: id, state: newValue)
            case let .web(state):
                var state = state
                state.texture = newValue
                type = .web(state: state)
            }
        }
    }

    var filter: ImageFilterConfiguration? {
        get {
            if case let .image(_, image) = type { return image.filter }
            return texture?.filter
        }
        set {
            if case let .image(id, image) = type {
                var image = image
                image.filter = newValue
                type = .image(id: id, state: image)
            } else {
                texture?.filter = newValue
            }
        }
    }

    /// nil = standing. Set only by renderers that pose the avatar's body
    var posture: VCamScene.Posture? {
        get {
            guard case let .avatar(_, _, posture) = type else { return nil }
            return posture
        }
        set {
            guard case let .avatar(state, zoom, _) = type else { return }
            type = .avatar(state: state, zoom: zoom, posture: newValue)
        }
    }

    /// The camera framing of the avatar. `zoom` is the orthographic zoom of the 2D variant; the 3D variant zooms by
    /// moving the camera, so it stays at 1
    mutating func setAvatarCamera(position: SIMD3<Float>, rotation: SIMD3<Float>, zoom: Float) {
        guard case let .avatar(_, _, posture) = type else { return }
        type = .avatar(
            state: .init(position: .init(vector: position), rotation: .init(vector: rotation)),
            zoom: zoom == 1 ? nil : zoom,
            posture: posture
        )
    }
}

public extension VCamScene.ObjectType {
    static var randomWind: Self {
        let direction = normalize(SIMD3<Float>(x: .random(in: -1...1), y: .random(in: 0...1), z: .random(in: -1...1)))
        return .wind(state: .init(position: .zero, rotation: .init(vector: direction)))
    }
}

public extension VCamScene.Image {
    /// Asks the layout to pick the initial placement of an image of this size
    static func unplaced(size: CGSize, filter: ImageFilterConfiguration? = nil) -> Self {
        .init(x: -10000, y: -10000, width: Float(size.width), height: Float(size.height), filter: filter)
    }

    /// A large negative offset is the "not placed yet" sentinel
    var isPlaced: Bool { x >= -1000 }
}

public extension VCamScene.Plane {
    /// Asks the layout to pick the initial placement
    static let unplaced = VCamScene.Plane(rect: .init(origin: .zero, size: .invalid))
}
#endif
