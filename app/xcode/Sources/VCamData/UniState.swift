import Foundation
import struct SwiftUI.Color
import AppKit
import VCamEntity
import VCamBridge
import VCamDefaults
import VCamTrackingCore

public struct AppliedExpression: Equatable, Sendable {
    public let name: String
    public let weight: Double

    public init(name: String, weight: Double) {
        self.name = name
        self.weight = weight
    }
}

@MainActor
@Observable
public final class UniState {
    public static let shared = UniState()

    public init() {}

    public var isEnabled = false

    public func value<T: UserDefaultsValue>(for key: UserDefaults.Key<T>) -> T {
        isEnabled ? UserDefaults.standard.value(for: key) : key.defaultValue
    }

#if FEATURE_3
    @ObservationIgnored public private(set) lazy var displayParameters = DisplayParameterController(state: self)
#endif

#if DEBUG
    public static func preview(
        motions: [Avatar.Motion] = [],
        isMotionPlaying: [String: Bool] = [:],
        expressions: [Avatar.Expression] = [],
        currentExpressionName: String? = nil,
        avatarBlendShapeNames: [String] = [],
        usePostEffect: Bool = false,
        useCombineMesh: Bool = false,
        useAddToMacOSMenuBar: Bool = false,
        useVSync: Bool = false,
        lipSyncWebCam: Bool = false,
        hasPerfectSyncBlendShape: Bool = false,
        fps: CGFloat = 60,
        qualityLevel: Int32 = 0,
        subtitle: String = "",
        screenResolution: ScreenResolution = .resolution1080p,
        objectSelected: Int32 = -1,
        lipSyncMicIntensity: CGFloat = 1.0,
        shoulderRotationWeight: CGFloat = 0.5,
        swivelOffset: CGFloat = 0,
        lensFlare: Int32 = 0,
        backgroundColor: Color = .white,
        environmentLightColor: Color = .white,
        colorFilter: Color = .white,
        bloomColor: Color = .white,
        vignetteColor: Color = .black
    ) -> UniState {
        let state = UniState()
        state.motions = motions
        state.isMotionPlaying = isMotionPlaying
        state.expressions = expressions
        state.currentExpressionName = currentExpressionName
        state.avatarBlendShapeNames = avatarBlendShapeNames
#if FEATURE_3
        state.__usePostEffect = usePostEffect
        state.__useCombineMesh = useCombineMesh
#endif
        state.__useAddToMacOSMenuBar = useAddToMacOSMenuBar
        state.__useVSync = useVSync
        state.__lipSyncWebCam = lipSyncWebCam
        state.hasPerfectSyncBlendShape = hasPerfectSyncBlendShape
        state.__fps = fps
        state.__qualityLevel = qualityLevel
        state.__subtitle = subtitle
        state._screenResolution = screenResolution
        state.objectSelected = objectSelected
        state.__lipSyncMicIntensity = lipSyncMicIntensity
#if FEATURE_3
        state.__shoulderRotationWeight = shoulderRotationWeight
        state.__swivelOffset = swivelOffset
        state.__lensFlare = lensFlare
#endif
        state.__backgroundColor = backgroundColor
#if FEATURE_3
        state.__environmentLightColor = environmentLightColor
        state.__colorFilter = colorFilter
        state.__bloomColor = bloomColor
        state.__vignetteColor = vignetteColor
#endif
        return state
    }
#endif

    // MARK: - Original Properties

    public var motions: [Avatar.Motion] = []
    /// Playback states keyed by motion ID
    public var isMotionPlaying: [String: Bool] = [:]
    public var playingMotionIds: [String] {
        isMotionPlaying.filter(\.value).keys.sorted()
    }
    public var expressions: [Avatar.Expression] = []
    /// What is applied now. Owned here rather than echoed back by the engine
    public var currentExpressions: [AppliedExpression] = []
    /// The strongest expression, or nil while none is applied. Setting one wears it in full.
    public var currentExpressionName: String? {
        get { currentExpressions.max { $0.weight < $1.weight }?.name }
        set { currentExpressions = newValue.map { [AppliedExpression(name: $0, weight: 1)] } ?? [] }
    }
    /// Output keys the loaded avatar exposes, as the engine reports them
    /// (3D: expression names / 2D: Live2D parameter names)
    public var avatarBlendShapeNames: [String] = []

    /// Keys a tracking mapping can write to: the abstract input channels plus the avatar's own
    public var blendShapeNames: [String] {
        TrackingMappingEntry.availableInputKeys(for: .blendShape).map(\.key) + avatarBlendShapeNames
    }

    // MARK: - Bool Properties

#if FEATURE_3
    private var __usePostEffect = UserDefaults.standard.value(for: .usePostEffect)
    @ObservationIgnored @UniStateValue(\.__usePostEffect, onSet: { state, newValue in
        UserDefaults.standard.set(newValue, for: .usePostEffect)
        AvatarBackends.current.apply(.usePostEffect(newValue))
        state.displayParameters.syncState()
    })
    public var usePostEffect: Bool

    private var __useCombineMesh = UserDefaults.standard.value(for: .useCombineMesh)
    @ObservationIgnored @UniStateValue(\.__useCombineMesh, persist: .useCombineMesh, setting: AvatarSetting.useCombineMesh)
    public var useCombineMesh: Bool
#endif

    private var __useAddToMacOSMenuBar = UserDefaults.standard.value(for: .useAddToMacOSMenuBar)
    @ObservationIgnored @UniStateValue(\.__useAddToMacOSMenuBar, persist: .useAddToMacOSMenuBar, setting: AvatarSetting.useAddToMacOSMenuBar)
    public var useAddToMacOSMenuBar: Bool

    private var __useVSync = UserDefaults.standard.value(for: .vSyncCount) != 0
    @ObservationIgnored @UniStateValue(\.__useVSync, persistAsInt: .vSyncCount, setting: AvatarSetting.useVSync)
    public var useVSync: Bool

    private var __lipSyncWebCam = UserDefaults.standard.value(for: .lipSyncType) == 1
    @ObservationIgnored @UniStateValue(\.__lipSyncWebCam, persistAsInt: .lipSyncType, setting: AvatarSetting.lipSyncWebCam)
    public var lipSyncWebCam: Bool

    public private(set) var hasPerfectSyncBlendShape = false

    // MARK: - Float Properties

    private var __fps = CGFloat(UserDefaults.standard.value(for: .fps))
    @ObservationIgnored @UniStateValue(\.__fps, persist: .fps, setting: AvatarSetting.fps)
    public var fps: CGFloat

    private var __lipSyncMicIntensity = CGFloat(UserDefaults.standard.value(for: .lipSyncMicIntensity))
    @ObservationIgnored @UniStateValue(\.__lipSyncMicIntensity, persist: .lipSyncMicIntensity, setting: AvatarSetting.lipSyncMicIntensity)
    public var lipSyncMicIntensity: CGFloat

    var __trackingSmoothing = CGFloat(UserDefaults.standard.value(for: .trackingSmoothing))
    @ObservationIgnored @UniStateValue(\.__trackingSmoothing, persist: .trackingSmoothing, setting: AvatarSetting.trackingSmoothing)
    public var trackingSmoothing: CGFloat

#if FEATURE_3
    private var __shoulderRotationWeight = CGFloat(UserDefaults.standard.value(for: .shoulderRotationWeight))
    @ObservationIgnored @UniStateValue(\.__shoulderRotationWeight, persist: .shoulderRotationWeight, setting: AvatarSetting.shoulderRotationWeight)
    public var shoulderRotationWeight: CGFloat

    private var __swivelOffset = CGFloat(UserDefaults.standard.value(for: .swivelOffset))
    @ObservationIgnored @UniStateValue(\.__swivelOffset, persist: .swivelOffset, setting: AvatarSetting.swivelOffset)
    public var swivelOffset: CGFloat

    private var __bodyFollowWeight = CGFloat(UserDefaults.standard.value(for: .bodyFollowWeight))
    @ObservationIgnored @UniStateValue(\.__bodyFollowWeight, persist: .bodyFollowWeight, setting: AvatarSetting.bodyFollowWeight)
    public var bodyFollowWeight: CGFloat

    private var __light: CGFloat = 1
    @ObservationIgnored @UniStateValue(\.__light, setting: AvatarSetting.light)
    public var light: CGFloat

    private var __postExposure: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__postExposure, setting: AvatarSetting.postExposure)
    public var postExposure: CGFloat

    private var __whiteBalanceTemperature: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__whiteBalanceTemperature, setting: AvatarSetting.whiteBalanceTemperature)
    public var whiteBalanceTemperature: CGFloat

    private var __whiteBalanceTint: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__whiteBalanceTint, setting: AvatarSetting.whiteBalanceTint)
    public var whiteBalanceTint: CGFloat

    private var __saturation: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__saturation, setting: AvatarSetting.saturation)
    public var saturation: CGFloat

    private var __hueShift: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__hueShift, setting: AvatarSetting.hueShift)
    public var hueShift: CGFloat

    private var __contrast: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__contrast, setting: AvatarSetting.contrast)
    public var contrast: CGFloat

    private var __bloomIntensity: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__bloomIntensity, setting: AvatarSetting.bloomIntensity)
    public var bloomIntensity: CGFloat

    private var __bloomThreshold: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__bloomThreshold, setting: AvatarSetting.bloomThreshold)
    public var bloomThreshold: CGFloat

    private var __bloomSoftKnee: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__bloomSoftKnee, setting: AvatarSetting.bloomSoftKnee)
    public var bloomSoftKnee: CGFloat

    private var __bloomDiffusion: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__bloomDiffusion, setting: AvatarSetting.bloomDiffusion)
    public var bloomDiffusion: CGFloat

    private var __bloomAnamorphicRatio: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__bloomAnamorphicRatio, setting: AvatarSetting.bloomAnamorphicRatio)
    public var bloomAnamorphicRatio: CGFloat

    private var __bloomLensFlareIntensity: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__bloomLensFlareIntensity, setting: AvatarSetting.bloomLensFlareIntensity)
    public var bloomLensFlareIntensity: CGFloat

    private var __vignetteIntensity: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__vignetteIntensity, setting: AvatarSetting.vignetteIntensity)
    public var vignetteIntensity: CGFloat

    private var __vignetteSmoothness: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__vignetteSmoothness, setting: AvatarSetting.vignetteSmoothness)
    public var vignetteSmoothness: CGFloat

    private var __vignetteRoundness: CGFloat = 0
    @ObservationIgnored @UniStateValue(\.__vignetteRoundness, setting: AvatarSetting.vignetteRoundness)
    public var vignetteRoundness: CGFloat
#endif

    // MARK: - Int Properties

    private var __qualityLevel = Int32(UserDefaults.standard.value(for: .renderingQuality))
    @ObservationIgnored @UniStateValue(\.__qualityLevel, persist: .renderingQuality, setting: AvatarSetting.qualityLevel)
    public var qualityLevel: Int32

    /// The id of the object selected on the canvas, or -1. Selection is decided in the app, so it is never sent to the engine
    public var objectSelected: Int32 = -1

#if FEATURE_3
    private var __lensFlare: Int32 = 0
    @ObservationIgnored @UniStateValue(\.__lensFlare, setting: { .lensFlare(.initOrNone($0)) })
    public var lensFlare: Int32
#endif

    // MARK: - String Properties

    // The subtitle is drawn by SubtitleTextObject through the text-object pipeline,
    // not by the engine, so it only persists and notifies
    private var __subtitle = UserDefaults.standard.value(for: .subtitle)
    @ObservationIgnored @UniStateValue(\.__subtitle, onSet: { _, newValue in
        UserDefaults.standard.set(newValue, for: .subtitle)
        NotificationCenter.default.post(name: .subtitleDidChange, object: nil)
    })
    public var subtitle: String

    // MARK: - Color Properties

    private var __backgroundColor: Color = {
        let hexString = UserDefaults.standard.value(for: .backgroundColor)
        return Color(hexRGBA: hexString) ?? Color(red: 0.77647059, green: 0.90588235, blue: 1.0)
    }()

    @ObservationIgnored @UniStateValue(\.__backgroundColor, persist: .backgroundColor)
    public var backgroundColor: Color

#if FEATURE_3
    private var __environmentLightColor: Color = .white
    @ObservationIgnored @UniStateValue(\.__environmentLightColor, setting: AvatarSetting.environmentLightColor)
    public var environmentLightColor: Color

    private var __colorFilter: Color = .white
    @ObservationIgnored @UniStateValue(\.__colorFilter, setting: AvatarSetting.colorFilter)
    public var colorFilter: Color

    private var __bloomColor: Color = .white
    @ObservationIgnored @UniStateValue(\.__bloomColor, setting: AvatarSetting.bloomColor)
    public var bloomColor: Color

    private var __vignetteColor: Color = .black
    @ObservationIgnored @UniStateValue(\.__vignetteColor, setting: AvatarSetting.vignetteColor)
    public var vignetteColor: Color
#endif

    // MARK: - Screen Resolution

    // Objects are configured before the first frame exists, so the output size has to follow the
    // resolution rather than the frame. didSet doesn't run for the initial value, hence both.
    private var _screenResolution: ScreenResolution = {
        let width = UserDefaults.standard.value(for: .screenResolutionWidth)
        let height = UserDefaults.standard.value(for: .screenResolutionHeight)
        let resolution = ScreenResolution(width: width, height: height)
        MainTexture.shared.setSize(resolution.cgSize)
        return resolution
    }() {
        didSet { MainTexture.shared.setSize(_screenResolution.cgSize) }
    }

    public var screenResolution: ScreenResolution {
        get { _screenResolution }
        set {
            // Read the orientation before assigning: the output size follows _screenResolution
            let wasLandscape = _screenResolution.isLandscape
            _screenResolution = newValue
            UserDefaults.standard.set(newValue.size.width, for: .screenResolutionWidth)
            UserDefaults.standard.set(newValue.size.height, for: .screenResolutionHeight)
            AvatarBackends.current.setScreenResolution(width: Int32(newValue.size.width), height: Int32(newValue.size.height))
            if wasLandscape != newValue.isLandscape {
                NotificationCenter.default.post(name: .aspectRatioDidChange, object: nil)
            } else {
                // The other branch reloads the scene, which rebuilds it for the new size anyway
                NotificationCenter.default.post(name: .screenResolutionDidChange, object: nil)
            }
        }
    }

    public var currentLipSync: LipSyncType {
        get { lipSyncWebCam ? .faceTracking : .mic }
        set { lipSyncWebCam = newValue == .faceTracking }
    }

    // MARK: - Engine Initialization

    public func initializeToEngine() {
        let backend = AvatarBackends.current
#if FEATURE_3
        backend.apply(.usePostEffect(__usePostEffect))
        backend.apply(.useCombineMesh(__useCombineMesh))
#endif
        backend.apply(.useAddToMacOSMenuBar(__useAddToMacOSMenuBar))
        backend.apply(.useVSync(__useVSync))
        backend.apply(.lipSyncWebCam(__lipSyncWebCam))
        backend.setTrackingChannel(.eye, isEnabled: UserDefaults.standard.value(for: .useEyeTracking))
        backend.setTrackingMirrored(UserDefaults.standard.value(for: .mirrorTracking))
        backend.apply(.fps(Float(__fps)))
        backend.apply(.lipSyncMicIntensity(Float(__lipSyncMicIntensity)))
        backend.apply(.trackingSmoothing(Float(__trackingSmoothing)))
#if FEATURE_3
        backend.apply(.shoulderRotationWeight(Float(__shoulderRotationWeight)))
        backend.apply(.swivelOffset(Float(__swivelOffset)))
        backend.apply(.bodyFollowWeight(Float(__bodyFollowWeight)))
#endif
        backend.apply(.qualityLevel(__qualityLevel))
        backend.setScreenResolution(width: Int32(_screenResolution.size.width), height: Int32(_screenResolution.size.height))
#if FEATURE_3
        displayParameters.syncState()
#endif
    }

    /// Read values from the engine that are not managed by Swift storage
    public func initializeFromEngine() {
        hasPerfectSyncBlendShape = AvatarBackends.current.hasPerfectSyncBlendShape
    }
}
