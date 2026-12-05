import Foundation
import VCamBridge
import VCamEntity
import VCamTrackingCore

/// Stands in for the renderer: records what the app asks of the avatar, and keeps a camera that
/// takes every view sent to it
@MainActor
public final class RecordingAvatarBackend: AvatarBackend {
    public enum Call: Equatable {
        case loadModel(path: String, source: VRMLoadSource)
        case setAvatarHidden(Bool)
        case applyAccessoryPlacements([AccessoryPlacement])
        case playMotion(id: String, isLoop: Bool)
        case stopMotion(id: String)
        case registerImportedMotion(ImportedMotionRegistration)
        case updateImportedMotionAxes(id: String, axes: TranslationAxisMask)
        case removeImportedMotion(id: String)
        case applyExpression(name: String)
        case applyExpressions(names: [String], weights: [Float], duration: Float, easing: TransitionEasing)
        case setGaze(GazeTarget, movesHead: Bool)
        case addTrackingMapping(AvatarTrackingMapping)
        case clearTrackingMappings(mode: TrackingMode)
        case setTrackingChannel(TrackingChannel, isEnabled: Bool)
        case setTrackingMirrored(Bool)
        case setCameraView(CameraView)
        case controlCamera(CameraControlIntent, dx: Float, dy: Float)
        case resetCamera
        case addWind(id: Int32, direction: SIMD3<Float>)
        case removeWind(id: Int32)
        case removeAllWinds
        case setScreenResolution(width: Int32, height: Int32)
        case apply(AvatarSetting)
        case pause
        case resume
        case quit
    }

    /// What the tracking delivered, one entry per kind of value
    public enum TrackingDelivery: Equatable {
        case face([Float], mode: TrackingMode)
        case handPositions([Float])
        case fingers([Float])
        case handPacket(Data)
        case handPose
        case facialExpression(FacialExpression)
    }

    /// Calls that arrive every frame are left out
    public private(set) var calls: [Call] = []
    public private(set) var deliveries: [TrackingDelivery] = []
    /// What a request throws, or nil to finish it
    public var failure: (any Error)?
    public var hasPerfectSyncBlendShape: Bool
    public var cameraView: CameraView
    /// Where a reset puts the camera
    public var initialCameraView: CameraView

    public init(
        hasPerfectSyncBlendShape: Bool = false,
        cameraView: CameraView = CameraView(position: .zero, rotation: .zero, zoom: 1)
    ) {
        self.hasPerfectSyncBlendShape = hasPerfectSyncBlendShape
        self.cameraView = cameraView
        initialCameraView = cameraView
    }

    /// Attaches this backend while `body` runs, and the one attached before afterwards
    public func attached<Result>(during body: () throws -> Result) rethrows -> Result {
        let previous = AvatarBackends.current
        AvatarBackends.current = self
        defer {
            AvatarBackends.current = previous
        }
        return try body()
    }

    public func attached<Result>(during body: () async throws -> Result) async rethrows -> Result {
        let previous = AvatarBackends.current
        AvatarBackends.current = self
        defer {
            AvatarBackends.current = previous
        }
        return try await body()
    }

    private func request(_ call: Call) throws {
        calls.append(call)
        if let failure {
            throw failure
        }
    }

    public func loadModel(path: String, source: VRMLoadSource) async throws {
        try request(.loadModel(path: path, source: source))
    }

    public func setAvatarHidden(_ isHidden: Bool) {
        calls.append(.setAvatarHidden(isHidden))
    }

    public func applyAccessoryPlacements(_ placements: [AccessoryPlacement]) async throws {
        try request(.applyAccessoryPlacements(placements))
    }

    public func playMotion(id: String, isLoop: Bool) {
        calls.append(.playMotion(id: id, isLoop: isLoop))
    }

    public func stopMotion(id: String) {
        calls.append(.stopMotion(id: id))
    }

    public func registerImportedMotion(_ motion: ImportedMotionRegistration) async throws {
        try request(.registerImportedMotion(motion))
    }

    public func updateImportedMotionAxes(id: String, axes: TranslationAxisMask) {
        calls.append(.updateImportedMotionAxes(id: id, axes: axes))
    }

    public func removeImportedMotion(id: String) {
        calls.append(.removeImportedMotion(id: id))
    }

    public func applyExpression(name: String) {
        calls.append(.applyExpression(name: name))
    }

    public func applyExpressions(_ expressions: [(name: String, weight: Float)], duration: Float, easing: TransitionEasing) {
        calls.append(.applyExpressions(names: expressions.map(\.name), weights: expressions.map(\.weight), duration: duration, easing: easing))
    }

    public func setGaze(_ target: GazeTarget, movesHead: Bool) {
        calls.append(.setGaze(target, movesHead: movesHead))
    }


    public func receive(_ frame: TrackingFrame) {
        if let face = frame.face {
            deliveries.append(.face(face.values, mode: face.mode))
        }
        switch frame.hands {
        case .landmarks(let positions, let fingers):
            if let positions {
                deliveries.append(.handPositions(positions))
            }
            if let fingers {
                deliveries.append(.fingers(fingers))
            }
        case .packet(let packet):
            deliveries.append(.handPacket(packet))
        case .pose:
            deliveries.append(.handPose)
        case nil:
            break
        }
        if let expression = frame.facialExpression {
            deliveries.append(.facialExpression(expression))
        }
    }
    public func receiveMicAudioLevel(_ level: Float) {}

    public func addTrackingMapping(_ mapping: AvatarTrackingMapping) {
        calls.append(.addTrackingMapping(mapping))
    }

    public func clearTrackingMappings(mode: TrackingMode) {
        calls.append(.clearTrackingMappings(mode: mode))
    }

    public func setTrackingChannel(_ channel: TrackingChannel, isEnabled: Bool) {
        calls.append(.setTrackingChannel(channel, isEnabled: isEnabled))
    }

    public func setTrackingMirrored(_ isMirrored: Bool) {
        calls.append(.setTrackingMirrored(isMirrored))
    }

    public func setCameraView(_ view: CameraView) {
        calls.append(.setCameraView(view))
        cameraView = view
    }

    public func controlCamera(_ intent: CameraControlIntent, dx: Float, dy: Float) {
        calls.append(.controlCamera(intent, dx: dx, dy: dy))
    }

    public func resetCamera() {
        calls.append(.resetCamera)
        cameraView = initialCameraView
    }

    public func addWind(id: Int32, direction: SIMD3<Float>) {
        calls.append(.addWind(id: id, direction: direction))
    }

    public func removeWind(id: Int32) {
        calls.append(.removeWind(id: id))
    }

    public func removeAllWinds() {
        calls.append(.removeAllWinds)
    }

    public func setScreenResolution(width: Int32, height: Int32) {
        calls.append(.setScreenResolution(width: width, height: height))
    }

    public func apply(_ setting: AvatarSetting) {
        calls.append(.apply(setting))
    }

    public func pause() {
        calls.append(.pause)
    }

    public func resume() {
        calls.append(.resume)
    }

    public func quit() {
        calls.append(.quit)
    }
}
