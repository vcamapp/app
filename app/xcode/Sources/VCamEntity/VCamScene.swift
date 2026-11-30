#if canImport(Darwin)
import Foundation

public struct VCamScene: Codable, Identifiable, Sendable {
    public init(id: Int32, name: String, objects: [VCamScene.Object], aspectRatio: Float, lighting: Lighting? = nil, version: Int = VCamScene.currentVersion) {
        self.id = id
        self.name = name
        self.aspectRatio = aspectRatio
        self.version = version
        self.objects = objects
        self.lighting = lighting
    }

    public var id: Int32
    public var name: String
    public var aspectRatio: Float?
    public var version: Int? // [Added 0.14.8] nil = version 1. See VCamScene.currentVersion for the format history.
    /// A newer version wrote the scene in a form this one would misread if it wrote it, so it is shown as far as it
    /// can be read and never written (``SetupFileHeader``)
    public private(set) var isWrittenByNewerVersion = false
    /// Objects this version cannot read, such as of a kind a newer version added, stay where they were
    private var objectItems = SetupArray<SetupPreserved<Object>>()
    private var lightingItem: SetupPreserved<Lighting>?
    /// A light this version cannot read, which is written back as it was until the user chooses another
    private var unreadableLighting: SetupJSON?
    private var extras: [String: SetupJSON] = [:]

    public var objects: [Object] {
        get { objectItems.elements.map(\.value) }
        set {
            // An object keeps the items of a newer version while it is edited
            var items = Dictionary(objectItems.elements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            objectItems.elements = newValue.map { object in
                var item = items.removeValue(forKey: object.id) ?? SetupPreserved(object)
                item.value = object
                return item
            }
        }
    }

    public var lighting: Lighting? { // [Added 0.15.7] nil = the renderer's default light
        get { lightingItem?.value }
        set {
            unreadableLighting = nil
            guard let newValue else {
                lightingItem = nil
                return
            }
            var item = lightingItem ?? SetupPreserved(newValue)
            item.value = newValue
            lightingItem = item
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, objects, aspectRatio, lighting, version
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int32.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        objectItems = try container.decode(SetupArray<SetupPreserved<Object>>.self, forKey: .objects)
        aspectRatio = try container.decodeIfPresent(Float.self, forKey: .aspectRatio)
        if container.contains(.lighting) {
            do {
                lightingItem = try container.decodeIfPresent(SetupPreserved<Lighting>.self, forKey: .lighting)
            } catch {
                unreadableLighting = try container.decode(SetupJSON.self, forKey: .lighting)
            }
        }
        version = try container.decodeIfPresent(Int.self, forKey: .version)
        isWrittenByNewerVersion = try SetupFileHeader(from: decoder).error(currentVersion: Self.currentVersion) != nil
        extras = try SetupExtras.decode(from: decoder, known: CodingKeys.allCases.map(\.stringValue), checksRequirements: false, isFile: true)
    }

    public func encode(to encoder: any Encoder) throws {
        try SetupExtras.encode(extras, to: encoder)
        try SetupGenerator.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(objectItems, forKey: .objects)
        try container.encodeIfPresent(aspectRatio, forKey: .aspectRatio)
        if let unreadableLighting {
            try container.encode(unreadableLighting, forKey: .lighting)
        } else {
            try container.encodeIfPresent(lightingItem, forKey: .lighting)
        }
        try container.encodeIfPresent(version, forKey: .version)
    }
}

extension VCamScene: CustomStringConvertible {
    public var description: String {
        name
    }
}

public extension VCamScene {
    struct Object: Codable, Identifiable, Sendable {
        public init(id: Int32, name: String, type: VCamScene.ObjectType, isHidden: Bool, isLocked: Bool) {
            self.id = id
            self.name = name
            self.type = type
            self.isHidden = isHidden
            self.isLocked = isLocked
        }

        public let id: Int32
        public var name: String
        public var type: ObjectType
        public var isHidden: Bool? // [Added 0.9.4]
        public var isLocked: Bool? // [Added 0.9.7]
    }

    enum ObjectType: Codable, Sendable {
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

    struct Image: Codable, Sendable {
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

    struct Video: Codable, Sendable {
        public init(texture: RenderTexture, isLooping: Bool, isMuted: Bool) {
            self.texture = texture
            self.isLooping = isLooping
            self.isMuted = isMuted
        }

        public var texture: RenderTexture
        public var isLooping: Bool
        public var isMuted: Bool
    }

    struct Plane: Codable, Sendable {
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

    struct RenderTexture: Codable, Sendable {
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

    struct ScreenCapture: Codable, Sendable {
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

    struct Text: Codable, Sendable {
        public init(region: VCamScene.Plane, configuration: TextObjectConfiguration) {
            self.region = region
            self.configuration = configuration
        }

        public var region: Plane
        public var configuration: TextObjectConfiguration
    }

    struct Web: Codable, Sendable {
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
        private var values = Values()
        /// A posture this version cannot read, such as one needing a newer feature, is taken for standing and written
        /// back as it was until the user chooses another
        private var unreadable: SetupJSON?

        public init() {}

        /// `standing` or `seated`
        public var kind: String? {
            get { values.kind }
            set { update { $0.kind = newValue } }
        }

        /// The way of sitting and the chair stay while standing, so sitting down again brings them back
        public var sittingStyle: String? {
            get { values.sittingStyle }
            set { update { $0.sittingStyle = newValue } }
        }

        /// The chair, which may be one the renderer draws as nothing
        public var seat: String? {
            get { values.seat }
            set { update { $0.seat = newValue } }
        }

        /// nil = the chair's first color
        public var seatColor: String? {
            get { values.seatColor }
            set { update { $0.seatColor = newValue } }
        }

        public var showsCushions: Bool? {
            get { values.showsCushions }
            set { update { $0.showsCushions = newValue } }
        }

        private mutating func update(_ change: (inout Values) -> Void) {
            if unreadable != nil {
                values = Values()
                unreadable = nil
            }
            change(&values)
        }

        public init(from decoder: any Decoder) throws {
            do {
                values = try Values(from: decoder)
            } catch {
                unreadable = try SetupJSON(from: decoder)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            if let unreadable {
                try unreadable.encode(to: encoder)
            } else {
                try values.encode(to: encoder)
            }
        }

        private struct Values: SetupObject, Equatable, Sendable {
            var kind: String?
            var sittingStyle: String?
            var seat: String?
            var seatColor: String?
            var showsCushions: Bool?
            var extras: [String: SetupJSON] = [:]

            static var fields: [SetupField<Values>] {
                [.init("kind", \.kind), .init("sittingStyle", \.sittingStyle), .init("seat", \.seat),
                 .init("seatColor", \.seatColor), .init("showsCushions", \.showsCushions)]
            }
        }
    }

    /// The light that falls on the avatars, fixed to the background so it keeps matching it: a 2D background
    /// stays in front of the camera however the camera turns around the avatar, so the light stays with the camera too.
    /// The light's color and intensity belong to the display parameters instead
    struct Lighting: Codable, Equatable, Sendable {
        public init(azimuth: Float, elevation: Float, shadow: Float, shadowColor: VCamColor, rim: Rim?) {
            self.azimuth = azimuth
            self.elevation = elevation
            self.shadow = shadow
            self.shadowColor = shadowColor
            self.rim = rim
        }

        /// Degrees around the avatar as seen from the background: 0 lights it from the camera's side,
        /// negative from the left of the screen, ±180 from behind it
        public var azimuth: Float
        /// Degrees above the horizon: 90 is straight overhead
        public var elevation: Float
        /// 0...1: 0 lights the avatar evenly, 1 leaves the side away from the light unlit
        public var shadow: Float
        public var shadowColor: VCamColor
        public var rim: Rim?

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
