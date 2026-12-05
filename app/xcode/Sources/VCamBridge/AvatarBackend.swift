import AppKit
import VCamEntity
import VCamTrackingCore

/// What draws and moves the avatar. The app talks to the avatar only through this, so that it does
/// not depend on which renderer the product ships with
@MainActor
public protocol AvatarBackend: AnyObject {
    /// Finishes when the avatar is in place, so that what is asked next reads the new one
    func loadModel(path: String, source: VRMLoadSource) async throws
    /// Read from the loaded model
    var hasPerfectSyncBlendShape: Bool { get }
    func setAvatarHidden(_ isHidden: Bool)
    /// The list is the full set: accessories the avatar wears that the list does not reference are removed
    func applyAccessoryPlacements(_ placements: [AccessoryPlacement]) async throws

    func playMotion(id: String, isLoop: Bool)
    func stopMotion(id: String)
    /// Finishes when the motion file has been validated
    func registerImportedMotion(_ motion: ImportedMotionRegistration) async throws
    func updateImportedMotionAxes(id: String, axes: TranslationAxisMask)
    /// Stops the motion if it is playing
    func removeImportedMotion(id: String)

    /// An empty name clears the expression
    func applyExpression(name: String)
    /// Sets the whole face, fading for `duration` seconds. The first of the same name wins
    func applyExpressions(_ expressions: [(name: String, weight: Float)], duration: Float, easing: TransitionEasing)
    func setGaze(_ target: GazeTarget, movesHead: Bool)
    func receiveFacialExpression(_ expression: FacialExpression)

    func receiveFace(_ values: [Float], mode: TrackingMode)
    func receiveHands(_ values: [Float])
    func receiveFingers(_ values: [Float])
    /// A packet in the VCamMotion hand format, version 1
    func receiveHandPacket(_ packet: Data)
    func receiveMicAudioLevel(_ level: Float)
    func addTrackingMapping(_ mapping: AvatarTrackingMapping)
    func clearTrackingMappings(mode: TrackingMode)
    func setTrackingChannel(_ channel: TrackingChannel, isEnabled: Bool)
    func setTrackingMirrored(_ isMirrored: Bool)

    /// The camera on screen, which a reset or a drag may have moved since the scene was saved
    var cameraView: CameraView { get }
    func setCameraView(_ view: CameraView)
    /// Amounts are relative to where the camera is. `.commit` ends a series of moves and saves the camera in the scene
    func controlCamera(_ intent: CameraControlIntent, dx: Float, dy: Float)
    /// Does not save the camera in the scene, as a scene load resets it too
    func resetCamera()

    func addWind(id: Int32, direction: SIMD3<Float>)
    func removeWind(id: Int32)
    func removeAllWinds()

    func setScreenResolution(width: Int32, height: Int32)
    func apply(_ setting: AvatarSetting)
    /// Nothing watches the output, so the avatar need not be drawn
    func pause()
    func resume()
    func quit()
}

/// The backend the app talks to. Until a renderer attaches, calls go nowhere
@MainActor
public enum AvatarBackends {
    public static var current: any AvatarBackend = DetachedAvatarBackend()

    public static func detach() {
        current = DetachedAvatarBackend()
    }
}

public struct ImportedMotionRegistration: Sendable, Equatable {
    public var id: String
    public var path: String
    public var axes: TranslationAxisMask
    /// Whether to read the file now rather than on the first play
    public var loadsImmediately: Bool
    public var isPose: Bool

    public init(id: String, path: String, axes: TranslationAxisMask, loadsImmediately: Bool, isPose: Bool) {
        self.id = id
        self.path = path
        self.axes = axes
        self.loadsImmediately = loadsImmediately
        self.isPose = isPose
    }
}

public struct AvatarTrackingMapping: Sendable, Equatable {
    public var mode: TrackingMode
    public var inputKey: String
    public var outputKey: String
    public var inputRangeMin: Float
    public var inputRangeMax: Float
    public var outputRangeMin: Float
    public var outputRangeMax: Float
    public var filter: TrackingFilter

    public init(
        mode: TrackingMode, inputKey: String, outputKey: String,
        inputRangeMin: Float, inputRangeMax: Float, outputRangeMin: Float, outputRangeMax: Float,
        filter: TrackingFilter
    ) {
        self.mode = mode
        self.inputKey = inputKey
        self.outputKey = outputKey
        self.inputRangeMin = inputRangeMin
        self.inputRangeMax = inputRangeMax
        self.outputRangeMin = outputRangeMin
        self.outputRangeMax = outputRangeMax
        self.filter = filter
    }
}

public enum TransitionEasing: Int32, Sendable {
    case linear = 0
    case easeIn = 1
    case easeOut = 2
    case easeInOut = 3
}

public enum GazeTarget: Sendable, Equatable {
    /// Face tracking, or looking ahead without it
    case auto
    case camera
    /// Degrees from straight ahead. Positive yaw looks to the right of the screen, positive pitch up
    case direction(yaw: Float, pitch: Float)
}

/// A setting the app keeps and the backend follows. Colors are sRGB components
public enum AvatarSetting: Sendable, Equatable {
    case fps(Float)
    case useVSync(Bool)
    case qualityLevel(Int32)
    case useAddToMacOSMenuBar(Bool)
    case useBlinker(Bool)
    case lipSyncWebCam(Bool)
    case lipSyncMicIntensity(Float)
    case trackingSmoothing(Float)
    case shoulderRotationWeight(Float)
    case swivelOffset(Float)
    case bodyFollowWeight(Float)
    case useFullTracking(Bool)
    case useShadow(Bool)
    case usePostEffect(Bool)
    case useCombineMesh(Bool)
    case light(Float)
    case environmentLightColor(SIMD4<Float>)
    case postExposure(Float)
    case whiteBalanceTemperature(Float)
    case whiteBalanceTint(Float)
    case colorFilter(SIMD4<Float>)
    case saturation(Float)
    case hueShift(Float)
    case contrast(Float)
    case bloomIntensity(Float)
    case bloomThreshold(Float)
    case bloomSoftKnee(Float)
    case bloomDiffusion(Float)
    case bloomAnamorphicRatio(Float)
    case bloomColor(SIMD4<Float>)
    case bloomLensFlareIntensity(Float)
    case lensFlare(LensFlare)
    case vignetteIntensity(Float)
    case vignetteSmoothness(Float)
    case vignetteRoundness(Float)
    case vignetteColor(SIMD4<Float>)
}

/// Stands in while no renderer is attached: requests finish at once and nothing is drawn
@MainActor
public final class DetachedAvatarBackend: AvatarBackend {
    public let hasPerfectSyncBlendShape: Bool

    public init(hasPerfectSyncBlendShape: Bool = false) {
        self.hasPerfectSyncBlendShape = hasPerfectSyncBlendShape
    }

    public func loadModel(path: String, source: VRMLoadSource) async throws {}
    public func setAvatarHidden(_ isHidden: Bool) {}
    public func applyAccessoryPlacements(_ placements: [AccessoryPlacement]) async throws {}
    public func playMotion(id: String, isLoop: Bool) {}
    public func stopMotion(id: String) {}
    public func registerImportedMotion(_ motion: ImportedMotionRegistration) async throws {}
    public func updateImportedMotionAxes(id: String, axes: TranslationAxisMask) {}
    public func removeImportedMotion(id: String) {}
    public func applyExpression(name: String) {}
    public func applyExpressions(_ expressions: [(name: String, weight: Float)], duration: Float, easing: TransitionEasing) {}
    public func setGaze(_ target: GazeTarget, movesHead: Bool) {}
    public func receiveFacialExpression(_ expression: FacialExpression) {}
    public func receiveFace(_ values: [Float], mode: TrackingMode) {}
    public func receiveHands(_ values: [Float]) {}
    public func receiveFingers(_ values: [Float]) {}
    public func receiveHandPacket(_ packet: Data) {}
    public func receiveMicAudioLevel(_ level: Float) {}
    public func addTrackingMapping(_ mapping: AvatarTrackingMapping) {}
    public func clearTrackingMappings(mode: TrackingMode) {}
    public func setTrackingChannel(_ channel: TrackingChannel, isEnabled: Bool) {}
    public func setTrackingMirrored(_ isMirrored: Bool) {}
    public var cameraView: CameraView { CameraView(position: .zero, rotation: .zero, zoom: 1) }
    public func setCameraView(_ view: CameraView) {}
    public func controlCamera(_ intent: CameraControlIntent, dx: Float, dy: Float) {}
    public func resetCamera() {}
    public func addWind(id: Int32, direction: SIMD3<Float>) {}
    public func removeWind(id: Int32) {}
    public func removeAllWinds() {}
    public func setScreenResolution(width: Int32, height: Int32) {}
    public func apply(_ setting: AvatarSetting) {}
    public func pause() {}
    public func resume() {}

    public func quit() {
        NSApp.terminate(nil)
    }
}
