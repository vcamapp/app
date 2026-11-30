import Foundation
import Combine
import VCamEntity
import VCamData
import VCamBridge
import VCamLogger
import VCamTrackingCore

@Observable
@MainActor
public final class Tracking {
    public static let shared = Tracking(mappingsDirectory: .applicationSupportDirectoryWithBundleID)

    public private(set) var faceTrackingMethod = TrackingMethod.Face.default
    public private(set) var blinkSource = BlinkSource.both
    public private(set) var handTrackingMethod: TrackingMethod.Hand = AppVariant.current.tracksBody ? .default : .disabled
    public private(set) var fingerTrackingMethod: TrackingMethod.Finger = AppVariant.current.tracksBody ? .default : .disabled

    @ObservationIgnored public private(set) var useEyeTracking = false
    @ObservationIgnored public private(set) var useVowelEstimation = false
    @ObservationIgnored public private(set) var mirrorsTracking = true
    @ObservationIgnored private var usesMocopi = false

    public var usesAlternativeHandTracking: Bool { webCamera.usesAlternativeHandTracking }
    public var usesAlternativeFaceTracking: Bool { webCamera.usesAlternativeFaceTracking }

    public private(set) var mappings: TrackingMappings
    @ObservationIgnored private var mappingChanges: TrackingMappingChanges {
        didSet { updateInputCalibration() }
    }
    /// The input settings of the app's default rows, which the rows an avatar carries work with
    public private(set) var inputCalibration = TrackingInputCalibration()
    /// Lets the renderer that applies the avatar's rows follow ``inputCalibration``
    @ObservationIgnored public var onInputCalibrationChange: (TrackingInputCalibration) -> Void = { _ in }
    /// Where the changes are saved, or nil while they are not. A file that could not be read is kept as it is
    @ObservationIgnored private let mappingsDirectory: URL?
    /// The saved changes could not be read, such as ones a newer version wrote, so the edits of this run are not saved
    public let isMappingsFileUnreadable: Bool
    /// A slider changes the mappings on each move, so the file is written once the edits settle
    @ObservationIgnored private var saveMappingsTask: Task<Void, Never>?
    private static let saveMappingsDelay = Duration.milliseconds(500)

    public let webCamera = AvatarWebCamera()
    public let iFacialMocapReceiver: FacialMocapReceiver
    public let vcamMotionReceiver = VCamMotionReceiver()
    public let vmcProtocolReceiver: VMCProtocolReceiver

    private let vcamMotionTracking: VCamMotionTracking
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []

    public init(mappingsDirectory: URL? = nil) {
        var mappingChanges = TrackingMappingChanges()
        var isMappingsFileUnreadable = false
        if let mappingsDirectory {
            do {
                mappingChanges = try TrackingMappingChanges.read(in: mappingsDirectory) ?? mappingChanges
            } catch {
                Logger.error(error)
                isMappingsFileUnreadable = true
            }
        }
        self.mappingChanges = mappingChanges
        self.isMappingsFileUnreadable = isMappingsFileUnreadable
        self.mappingsDirectory = isMappingsFileUnreadable ? nil : mappingsDirectory
        mappings = TrackingMappings(blendShape: mappingChanges.mappings(for: .blendShape))
        inputCalibration = Self.inputCalibration(of: mappingChanges)

        let smoothing = TrackingSmoothing(value: UserDefaults.standard.value(for: .mocapNetworkInterpolation))
        iFacialMocapReceiver = FacialMocapReceiver(smoothing: smoothing)
        vcamMotionTracking = VCamMotionTracking(smoothing: smoothing)
        vmcProtocolReceiver = VMCProtocolReceiver(smoothing: smoothing)

        UserDefaults.standard.publisher(for: .useEyeTracking)
            .sink { [unowned self] in
                useEyeTracking = $0
                UniBridge.setTrackingChannelEnabled(.eye, isEnabled: $0)
            }
            .store(in: &cancellables)
        UserDefaults.standard.publisher(for: .useVowelEstimation)
            .sink { [unowned self] in useVowelEstimation = $0 }
            .store(in: &cancellables)
        UserDefaults.standard.publisher(for: .mirrorTracking)
            .sink { [unowned self] in
                mirrorsTracking = $0
                UniBridge.setTrackingMirror(isMirrored: $0)
            }
            .store(in: &cancellables)
        UserDefaults.standard.publisher(for: .integrationMocopi)
            .sink { [unowned self] in usesMocopi = $0 }
            .store(in: &cancellables)
        UserDefaults.standard.publisher(for: .mocapNetworkInterpolation)
            .removeDuplicates()
            .sink { [unowned self] value in
                let smoothing = TrackingSmoothing(value: value)
                vcamMotionTracking.updateSmoothing(smoothing)
                iFacialMocapReceiver.updateSmoothing(smoothing)
                vmcProtocolReceiver.updateSmoothing(smoothing)
            }
            .store(in: &cancellables)
    }

    public func syncPerfectSyncAvailability() {
        // The model may finish loading after the system starts, so the UI's copy has to follow each load
        UniState.shared.initializeFromEngine()
        stopFaceResamplers()
        reconcileLipSyncState()
        if supportsPerfectSyncMapping {
            if mappings.perfectSync.isEmpty {
                mappings.perfectSync = mappingChanges.mappings(for: .perfectSync)
            }
        } else {
            mappings.perfectSync = []
        }
        applyFaceMappingsToEngine()
    }

    public func configure() {
        TrackingDiagnostics.shared.startIfRequestedAtLaunch()
        blinkSource = UserDefaults.standard.value(for: .blinkSource)
        setFaceTrackingMethod(UserDefaults.standard.value(for: .trackingMethodFace))
#if FEATURE_3
        var hand: TrackingMethod.Hand = UserDefaults.standard.value(for: .trackingMethodHand)
        var finger: TrackingMethod.Finger = UserDefaults.standard.value(for: .trackingMethodFinger)
        // Normalize a stored state where only one side is .vcamMocap.
        if (hand == .vcamMocap) != (finger == .vcamMocap) {
            hand = .vcamMocap
            finger = .vcamMocap
        }
        setHandAndFingerTrackingMethods(hand: hand, finger: finger)
#else
        setHandAndFingerTrackingMethods(hand: .disabled, finger: .disabled)
#endif

        if UserDefaults.standard.value(for: .integrationVCamMocap) {
            do {
                try startVCamMotionReceiver()
            } catch {
                // Roll the setting back so the UI doesn't claim the receiver is running
                Logger.error(error)
                UserDefaults.standard.set(false, for: .integrationVCamMocap)
            }
        }
        if UserDefaults.standard.value(for: .integrationVMCProtocol), RenderingFeature.supported.contains(.vmcProtocol) {
            do {
                try startVMCProtocolReceiver()
            } catch {
                Logger.error(error)
                UserDefaults.standard.set(false, for: .integrationVMCProtocol)
            }
        }
    }

    public func addMapping(_ mapping: TrackingMapping, for mode: TrackingMode) {
        setMappings(mappings[mode] + [mapping], for: mode)
    }

    public func setMappings(_ rows: [TrackingMapping], for mode: TrackingMode) {
        guard rows != mappings[mode] else { return }
        let previousRows = mappings[mode]
        mappings[mode] = rows
        mappingChanges.update(rows, for: mode)
        saveMappings()
        applyMappingsToEngine(for: mode)
        // A row without a mode is listed in the table of each mode it works in, so the other table takes the edit too
        for other in [TrackingMode.blendShape, .perfectSync] where other != mode && !mappings[other].isEmpty
            && (previousRows + rows).contains(where: { $0.applies(in: other) }) {
            mappings[other] = mappingChanges.mappings(for: other)
            applyMappingsToEngine(for: other)
        }
    }

    /// Gives the rows that share an ID with `ids` another one, as the mapping editor tells the rows apart by it
    public func separateIDs(from ids: Set<UUID>) {
        for mode in [TrackingMode.blendShape, .perfectSync] where mappings[mode].contains(where: { ids.contains($0.id) }) {
            setMappings(mappings[mode].map { ids.contains($0.id) ? $0.duplicate() : $0 }, for: mode)
        }
    }

    public func deleteMappings(at indices: IndexSet, for mode: TrackingMode) {
        var updatedMappings = mappings[mode]
        let targets = indices.filter(updatedMappings.indices.contains)
        guard !targets.isEmpty else { return }
        for index in targets.reversed() {
            updatedMappings.remove(at: index)
        }
        setMappings(updatedMappings, for: mode)
    }

    public func resetMappings(for mode: TrackingMode) {
        if mode == .perfectSync, !supportsPerfectSyncMapping {
            return
        }
        setMappings(mappingChanges.defaultMappings(for: mode), for: mode)
    }

    private func updateInputCalibration() {
        let calibration = Self.inputCalibration(of: mappingChanges)
        guard calibration != inputCalibration else { return }
        inputCalibration = calibration
        onInputCalibrationChange(calibration)
    }

    /// Taken from the changes rather than the rows listed, as the Perfect Sync rows are listed only while the avatar has
    /// the shapes
    private static func inputCalibration(of changes: TrackingMappingChanges) -> TrackingInputCalibration {
        var calibration = TrackingInputCalibration()
        for mode in [TrackingMode.blendShape, .perfectSync] {
            calibration.update(changes.mappings(for: mode), for: mode)
        }
        return calibration
    }

    private func saveMappings() {
        guard mappingsDirectory != nil else { return }
        saveMappingsTask?.cancel()
        saveMappingsTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveMappingsDelay)
            guard !Task.isCancelled else { return }
            self?.flushMappings()
        }
    }

    /// Writes the changes still waiting to be saved, such as before the app quits
    public func flushMappings() {
        guard let task = saveMappingsTask, let mappingsDirectory else { return }
        task.cancel()
        saveMappingsTask = nil
        do {
            try mappingChanges.write(to: mappingsDirectory)
        } catch {
            Logger.error(error)
        }
    }

    private func applyMappingsToEngine(for mode: TrackingMode) {
        TrackingTraceRecorder.shared.recordEvent("tracking.mappings", ["mode": String(describing: mode), "count": "\(mappings[mode].count)"])
        UniBridge.clearTrackingMapping(mode: mode)
        var entries = mappings.entries(for: mode).filter(\.isEnabled)
        if mode == .blendShape {
            entries.append(.vowelPassthrough)
        }
        for mapping in entries {
            UniBridge.addTrackingMapping(
                mode: mode,
                inputKey: mapping.input.key,
                outputKey: mapping.outputKey.key,
                inputRangeMin: mapping.input.rangeMin,
                inputRangeMax: mapping.input.rangeMax,
                outputRangeMin: mapping.outputKey.rangeMin,
                outputRangeMax: mapping.outputKey.rangeMax,
                filter: mapping.filter
            )
        }
    }

    public func stop() {
        webCamera.setRunning(false)
    }

    public func resetCalibration() {
        webCamera.resetCalibration()
        vcamMotionTracking.calibrateHeadPosition()
        iFacialMocapReceiver.calibrateHeadPosition()
    }

    /// Without a face source the avatar always blinks on its own; with one, only when the
    /// blink setting asks for it, in which case `sendFaceValues` keeps the tracked pair open.
    public var isBlinkerUsed: Bool {
        switch faceTrackingMethod {
        case .disabled:
            return true
        case .default, .iFacialMocap, .vcamMocap:
            return blinkSource == .auto
        }
    }

    public func setBlinkSource(_ source: BlinkSource) {
        blinkSource = source
        UserDefaults.standard.set(source, for: .blinkSource)
        UniBridge.shared.useBlinker(isBlinkerUsed)
    }

    /// Every face source goes through here so the blink setting applies regardless of the source and mode
    public func sendFaceValues(_ values: [Float], mode: TrackingMode) {
        let values = BlinkSourceValues.applying(blinkSource, to: values, mode: mode, mirrored: mirrorsTracking)
        switch mode {
        case .blendShape:
            UniBridge.shared.receiveVCamBlendShape(values)
        case .perfectSync:
            UniBridge.shared.receivePerfectSync(values)
        }
    }

    /// The VCamMocap integration is not checked because it only starts the receiver; its packets
    /// are dropped unless a method is `.vcamMocap`. Lip sync and eye tracking don't move the body.
    public var isIdleMotionUsed: Bool {
        faceTrackingMethod == .disabled
            && handTrackingMethod == .disabled
            && fingerTrackingMethod == .disabled
            && !usesMocopi
    }

    /// Applies the camera usage and syncs the blinker state, which depends on
    /// the tracking method owned here rather than by the camera
    private func applyWebCamUsage(_ usage: AvatarWebCamera.Usage) {
        webCamera.usage = usage
        UniBridge.shared.useBlinker(isBlinkerUsed)
    }

    public func setFaceTrackingMethod(_ method: TrackingMethod.Face) {
        if faceTrackingMethod != method {
            TrackingTraceRecorder.shared.recordEvent("tracking.faceMethod", ["method": String(describing: method)])
            stopFaceResamplers()
        }
        faceTrackingMethod = method
        UserDefaults.standard.set(method, for: .trackingMethodFace)

        var usage = webCamera.usage

        switch method {
        case .disabled, .iFacialMocap, .vcamMocap:
            usage.remove(.faceTracking)
        case .default:
            usage.insert(.faceTracking)
        }
        applyWebCamUsage(usage)

        reconcileLipSyncState()

        applyFaceMappingsToEngine()
    }

    /// Both sets are applied because the mode receiving face data is decided per packet: a Perfect Sync
    /// capable method falls back to the blend shape mode for a model without those blend shapes.
    private func applyFaceMappingsToEngine() {
        applyMappingsToEngine(for: .blendShape)
        applyMappingsToEngine(for: .perfectSync)
    }

    /// Checks both methods to guard against a partially applied state
    public var usesVCamMocapHandTracking: Bool {
        handTrackingMethod == .vcamMocap && fingerTrackingMethod == .vcamMocap
    }

    // VCamMocap tracks wrist and fingers as one unit, so hand and finger are both .vcamMocap or neither is
    public func setHandTrackingMethod(_ method: TrackingMethod.Hand) {
        if method == .vcamMocap {
            setHandAndFingerTrackingMethods(hand: .vcamMocap, finger: .vcamMocap)
        } else if fingerTrackingMethod == .vcamMocap || handTrackingMethod == .disabled {
            // The finger method was not the user's own choice here, so it follows the camera only when the hand does
            setHandAndFingerTrackingMethods(hand: method, finger: method == .default ? .default : .disabled)
        } else {
            setHandAndFingerTrackingMethods(hand: method, finger: fingerTrackingMethod)
        }
    }

    public func setAlternativeHandTrackingEnabled(_ isEnabled: Bool) {
        webCamera.setAlternativeHandTrackingEnabled(isEnabled)
    }

    /// Swaps the Mac camera face backend for the injected full-blend-shape one,
    /// which drives Perfect Sync like a Perfect Sync tracking method
    public func setAlternativeFaceTrackingEnabled(_ isEnabled: Bool) {
        webCamera.setAlternativeFaceTrackingEnabled(isEnabled)
        reconcileLipSyncState()
        applyFaceMappingsToEngine()
    }

    public func setFingerTrackingMethod(_ method: TrackingMethod.Finger) {
        if method == .vcamMocap {
            setHandAndFingerTrackingMethods(hand: .vcamMocap, finger: .vcamMocap)
        } else if handTrackingMethod == .vcamMocap {
            setHandAndFingerTrackingMethods(hand: .disabled, finger: .disabled)
        } else {
            setHandAndFingerTrackingMethods(hand: handTrackingMethod, finger: method)
        }
    }

    private func setHandAndFingerTrackingMethods(hand: TrackingMethod.Hand, finger: TrackingMethod.Finger) {
        var finger = finger
        if hand == .disabled {
            finger = .disabled
        }

        if handTrackingMethod != hand {
            vcamMotionTracking.stopHandResampling()
        }
        if fingerTrackingMethod != finger {
            vcamMotionTracking.stopFingerResampling()
        }
        if handTrackingMethod != hand || fingerTrackingMethod != finger {
            TrackingTraceRecorder.shared.recordEvent("tracking.handMethod", ["hand": String(describing: hand), "finger": String(describing: finger)])
        }
        handTrackingMethod = hand
        fingerTrackingMethod = finger
#if FEATURE_3
        UserDefaults.standard.set(hand, for: .trackingMethodHand)
        UserDefaults.standard.set(finger, for: .trackingMethodFinger)
#endif

        var usage = webCamera.usage
        if handTrackingMethod == .default {
            usage.insert(.handTracking)
        } else {
            usage.remove(.handTracking)
        }
        if fingerTrackingMethod == .default {
            usage.insert(.fingerTracking)
        } else {
            usage.remove(.fingerTracking)
        }
        applyWebCamUsage(usage)
    }

    /// The camera lip sync reuses the values of the camera face tracking, so it never
    /// starts the camera by itself. Only the mic lip sync owns a resource to manage here.
    public var lipSyncType: LipSyncType {
        get { UniState.shared.currentLipSync }
        set {
            UniState.shared.currentLipSync = newValue
            reconcileLipSyncState()
        }
    }

    public var faceTrackingSupportsPerfectSync: Bool {
        faceTrackingMethod.supportsPerfectSync || (faceTrackingMethod == .default && usesAlternativeFaceTracking)
    }

    public var micLipSyncDisabled: Bool {
        faceTrackingSupportsPerfectSync && UniBridge.shared.hasPerfectSyncBlendShape
            && !RenderingFeature.supported.contains(.micLipSyncWithPerfectSync)
    }

    public var activeLipSyncType: LipSyncType {
        micLipSyncDisabled ? .faceTracking : lipSyncType
    }

    /// The other sources always estimate the vowel, and Perfect Sync sends no vowel.
    /// Takes the model's Perfect Sync support as an argument so an observable state can drive it.
    public func usesVowelEstimationSetting(hasPerfectSyncBlendShape: Bool) -> Bool {
        guard activeFaceMappingMode(hasPerfectSyncBlendShape: hasPerfectSyncBlendShape) == .blendShape else { return false }
        switch faceTrackingMethod {
        case .default: return !usesAlternativeFaceTracking
        case .vcamMocap: return true
        case .disabled, .iFacialMocap: return false
        }
    }

    /// The mapping mode every face tracking source routes data to, or nil while no face tracking runs.
    public var activeFaceMappingMode: TrackingMode? {
        activeFaceMappingMode(hasPerfectSyncBlendShape: UniBridge.shared.hasPerfectSyncBlendShape)
    }

    /// Takes the model's Perfect Sync support as an argument so an observable state can drive it.
    public func activeFaceMappingMode(hasPerfectSyncBlendShape: Bool) -> TrackingMode? {
        guard faceTrackingMethod != .disabled else { return nil }
        return faceTrackingSupportsPerfectSync && hasPerfectSyncBlendShape ? .perfectSync : .blendShape
    }

    private var supportsPerfectSyncMapping: Bool {
        UniBridge.shared.hasPerfectSyncBlendShape
    }

    /// Where the renderer can't combine the two, Perfect Sync drives the mouth on its own, so the mic is suppressed
    /// while it is active without touching the user's choice, which takes effect again once Perfect Sync stops.
    private func reconcileLipSyncState() {
        if UniState.shared.currentLipSync == .mic, !micLipSyncDisabled {
            AvatarAudioManager.shared.start(usage: .lipSync)
        } else {
            AvatarAudioManager.shared.stop(usage: .lipSync)
        }
    }

    public func startVCamMotionReceiver() throws {
        try vcamMotionReceiver.start(with: vcamMotionTracking) { [unowned self] in
            VCamMotionTrackingSettings(
                isFaceTrackingEnabled: faceTrackingMethod == .vcamMocap,
                isHandTrackingEnabled: usesVCamMocapHandTracking,
                useEyeTracking: useEyeTracking,
                useVowelEstimation: useVowelEstimation,
                mirrorsTracking: mirrorsTracking,
                handConfiguration: webCamera.handTracking.configuration
            )
        }
    }

    public func startVMCProtocolReceiver() throws {
        vmcProtocolReceiver.receivesExpressions = UserDefaults.standard.value(for: .integrationVMCProtocolExpressions)
        try vmcProtocolReceiver.start(port: UserDefaults.standard.value(for: .integrationVMCProtocolPort))
    }

    private func stopFaceResamplers() {
        vcamMotionTracking.stopFaceResampling()
        iFacialMocapReceiver.stopResamplers()
    }
}
