#if canImport(Darwin)
import Foundation

public struct VCamScene: Codable, Equatable, Identifiable, Sendable {
    public init(id: Int32, name: String, objects: [VCamScene.Object], aspectRatio: Float, lighting: Lighting? = nil, version: Int = VCamScene.currentVersion) {
        self.id = id
        self.name = name
        self.objects = objects
        self.aspectRatio = aspectRatio
        self.lighting = lighting
        self.version = version
    }

    public var id: Int32
    public var name: String
    public var objects: [Object]
    public var aspectRatio: Float?
    public var lighting: Lighting? // [Added 0.15.7] nil = the renderer's default light
    public var version: Int? // [Added 0.14.8] nil = version 1. See VCamScene.currentVersion for the format history.
}

extension VCamScene: CustomStringConvertible {
    public var description: String {
        name
    }
}

public extension VCamScene {
    struct Object: Codable, Equatable, Identifiable, Sendable {
        public init(id: Int32, name: String, type: VCamScene.ObjectType, isHidden: Bool, isLocked: Bool) {
            self.id = id
            self.name = name
            self.type = type
            self.isHidden = isHidden
            self.isLocked = isLocked
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(Int32.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            type = try container.decode(ObjectType.self, forKey: .type)
            isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
            isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        }

        public let id: Int32
        public var name: String
        public var type: ObjectType
        public var isHidden: Bool // [Added 0.9.4]
        public var isLocked: Bool // [Added 0.9.7]
    }

    enum ObjectType: Codable, Equatable, Sendable {
        case avatar(state: Solid, zoom: Float?, posture: Posture?) // zoom: [Added 0.15.5] nil = 1, posture: [Added 0.16.1] nil = the renderer's default (standing)
        case image(id: String, state: Image)
        case video(id: String, state: Video) // id includes the file extension
        case screen(id: String, state: ScreenCapture)
        case captureDevice(id: String, state: RenderTexture)
        case web(state: Web)
        case text(state: Text)
        case wind(state: Solid)
    }

    struct Vector: Codable, Equatable, Sendable {
        public init(vector: SIMD3<Float>) {
            x = vector.x
            y = vector.y
            z = vector.z
        }
        
        public var x, y, z: Float

        public static let zero = Vector(vector: .zero)

        public var simd3: SIMD3<Float> {
            .init(x: x, y: y, z: z)
        }
    }

    struct Solid: Codable, Equatable, Sendable {
        public init(position: Vector, rotation: Vector) {
            self.position = position
            self.rotation = rotation
        }

        public var position: Vector
        public var rotation: Vector

        public static let zero = Solid(position: .zero, rotation: .zero)
    }

    struct Image: Codable, Equatable, Sendable {
        public init(x: Float, y: Float, width: Float, height: Float, filter: ImageFilterConfiguration?) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.filter = filter
        }

        public var x: Float      // 0...1
        public var y: Float      // 0...1
        public var width: Float  // 0...1
        public var height: Float // 0...1
        public var filter: ImageFilterConfiguration?

        public var rect: CGRect {
            .init(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
        }
    }

    struct Video: Codable, Equatable, Sendable {
        public init(texture: RenderTexture, isLooping: Bool, isMuted: Bool) {
            self.texture = texture
            self.isLooping = isLooping
            self.isMuted = isMuted
        }

        public var texture: RenderTexture
        public var isLooping: Bool
        public var isMuted: Bool
    }

    struct Plane: Codable, Equatable, Sendable {
        public init(x: Float, y: Float, width: Float, height: Float) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public init(rect: CGRect) {
            self.x = Float(rect.origin.x)
            self.y = Float(rect.origin.y)
            self.width = Float(rect.size.width)
            self.height = Float(rect.size.height)
        }

        public var x: Float      // 0...1
        public var y: Float      // 0...1
        public var width: Float  // 0...1
        public var height: Float // 0...1

        public var rect: CGRect {
            .init(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
        }
    }

    struct RenderTexture: Codable, Equatable, Sendable {
        public init(width: Float, height: Float, region: VCamScene.Plane, crop: VCamScene.Plane, filter: ImageFilterConfiguration?) {
            self.width = width
            self.height = height
            self.region = region
            self.crop = crop
            self.filter = filter
        }

        public var width: Float  // number of horizontal pixels of the rendertexture
        public var height: Float // number of vertical pixels of the rendertexture
        public var region: Plane
        public var crop: Plane // unit rect relative to the texture; (0, 0, 1, 1) = the whole texture
        public var filter: ImageFilterConfiguration?

        public var textureSize: CGSize {
            .init(width: CGFloat(width), height: CGFloat(height))
        }
    }

    struct ScreenCapture: Codable, Equatable, Sendable {
        public init(captureType: VCamScene.ScreenCapture.CaptureType, texture: VCamScene.RenderTexture) {
            self.captureType = captureType
            self.texture = texture
        }

        public var captureType: CaptureType
        public var texture: RenderTexture

        public enum CaptureType: String, Codable, Sendable {
            case display, window
        }
    }

    struct Text: Codable, Equatable, Sendable {
        public init(region: VCamScene.Plane, configuration: TextObjectConfiguration) {
            self.region = region
            self.configuration = configuration
        }

        public var region: Plane
        public var configuration: TextObjectConfiguration
    }

    struct Web: Codable, Equatable, Sendable {
        public init(url: URL?, path: Data?, fps: Int, css: String?, js: String?, texture: VCamScene.RenderTexture) {
            self.url = url
            self.path = path
            self.fps = fps
            self.css = css
            self.js = js
            self.texture = texture
        }

        public var url: URL?
        public var path: Data?
        public var fps: Int
        public var css: String?
        public var js: String?
        public var texture: RenderTexture
    }
}

public extension VCamScene {
    /// How the avatar holds its body. Only the items the user chose are written, and each item left out reads as the
    /// renderer's default, so a later default still reaches it. The renderer names the kinds, the ways of sitting, the
    /// chairs and their colors, so a value it does not know falls back to its default
    struct Posture: Codable, Equatable, Sendable {
        public init() {}

        /// `standing` or `seated`
        public var kind: String?
        /// The way of sitting and the chair stay while standing, so sitting down again brings them back
        public var sittingStyle: String?
        /// The chair, which may be one the renderer draws as nothing
        public var seat: String?
        /// nil = the chair's first color
        public var seatColor: String?
        /// The black or white of the chair's body, which `seatColor` accents. nil = the chair's first base color
        public var seatBaseColor: String?
        public var showsCushions: Bool?
    }

    /// The light that falls on the avatars, fixed to the background so it keeps matching it: a 2D background
    /// stays in front of the camera however the camera turns around the avatar, so the light stays with the camera too.
    /// A scene without it lights the avatars with the color and intensity of the display parameters
    struct Lighting: Codable, Equatable, Sendable {
        public init(
            azimuth: Float, elevation: Float, shadow: Float, shadowColor: VCamColor, rim: Rim?,
            color: VCamColor = .white, intensity: Float = 1, castsShadows: Bool = false, showsGroundShadow: Bool = false,
            floorReflection: Float = 0
        ) {
            self.azimuth = azimuth
            self.elevation = elevation
            self.shadow = shadow
            self.shadowColor = shadowColor
            self.rim = rim
            self.color = color
            self.intensity = intensity
            self.castsShadows = castsShadows
            self.showsGroundShadow = showsGroundShadow
            self.floorReflection = floorReflection
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            azimuth = try container.decode(Float.self, forKey: .azimuth)
            elevation = try container.decode(Float.self, forKey: .elevation)
            shadow = try container.decode(Float.self, forKey: .shadow)
            shadowColor = try container.decode(VCamColor.self, forKey: .shadowColor)
            rim = try container.decodeIfPresent(Rim.self, forKey: .rim)
            color = try container.decodeIfPresent(VCamColor.self, forKey: .color) ?? .white
            intensity = try container.decodeIfPresent(Float.self, forKey: .intensity) ?? 1
            castsShadows = try container.decodeIfPresent(Bool.self, forKey: .castsShadows) ?? false
            showsGroundShadow = try container.decodeIfPresent(Bool.self, forKey: .showsGroundShadow) ?? false
            floorReflection = try container.decodeIfPresent(Float.self, forKey: .floorReflection) ?? 0
        }

        /// Degrees around the avatar as seen from the background: 0 lights it from the camera's side,
        /// negative from the left of the screen, ±180 from behind it
        public var azimuth: Float
        /// Degrees above the horizon: 90 is straight overhead
        public var elevation: Float
        /// 0...1: 0 lights the avatar evenly, 1 leaves the side away from the light unlit
        public var shadow: Float
        /// The color of the shadow at the feet. The shadows the hair, the clothes and the body cast take on its hue
        public var shadowColor: VCamColor
        public var rim: Rim?
        /// The color of the key light
        public var color: VCamColor
        /// The intensity of the key light, 1 by default
        public var intensity: Float
        /// Whether the hair, the clothes and the body cast shadows over the avatar
        public var castsShadows: Bool
        /// Whether the avatar casts a shadow on the floor at its feet
        public var showsGroundShadow: Bool
        /// 0...1: how strongly a polished floor at the feet reflects the avatar, 0 for no reflection
        public var floorReflection: Float

        /// A light from behind that outlines the avatar's silhouette
        public struct Rim: Codable, Equatable, Sendable {
            public init(color: VCamColor, intensity: Float) {
                self.color = color
                self.intensity = intensity
            }

            public var color: VCamColor
            /// Multiplies the color; values above 1 keep the outline visible on bright clothes
            public var intensity: Float
        }
    }
}
#endif
