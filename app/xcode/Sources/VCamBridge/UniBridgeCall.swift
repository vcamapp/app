import Foundation
import VCamTrackingCore

/// A method call with its payload decoded. Everything is copied out of the payload,
/// so a call stays valid after `UniBridge.methodCallback` returns.
public enum UniBridgeCall {
    case playMotion(id: String, isLoop: Bool)
    case stopMotion(id: String)
    case applyExpression(name: String)
    case sendHandPacketV1(Data)
    case applyExpressionTransition(weights: [String: Float], duration: Float, easing: TransitionEasing)
    case setGaze(mode: GazeMode, yaw: Float, pitch: Float, movesHead: Bool)
    case addTrackingMapping(TrackingMapping)
    case clearTrackingMapping(mode: TrackingMode)
    case setScreenResolution(width: Int32, height: Int32)
    case registerImportedMotion(id: String, path: String, axisMask: UInt8, loadImmediately: Bool, isPose: Bool, requestID: UUID)
    case updateImportedMotionAxes(id: String, axisMask: UInt8)
    case removeImportedMotion(id: String)
    case setTrackingChannelEnabled(TrackingChannel, isEnabled: Bool)
    case setTrackingMirror(isMirrored: Bool)
    /// `requestID` is nil when the caller does not wait for a completion notification
    case loadVRM(path: String, source: VRMLoadSource, requestID: UUID?)
    case applyAccessoryPlacements(json: String, requestID: UUID)
    case cameraControl(CameraControlIntent, dx: Float, dy: Float)

    public struct TrackingMapping {
        public var mode: TrackingMode
        public var inputKey: String
        public var outputKey: String
        public var inputRangeMin: Float
        public var inputRangeMax: Float
        public var outputRangeMin: Float
        public var outputRangeMax: Float
        public var filterType: Int32
        public var filterParam0: Float
        public var filterParam1: Float
    }

    /// Fails for a payload the method cannot be carried out with, such as a missing string
    /// or a request identifier that is not a UUID.
    public init?(method: UniBridgeMethodId, payload: UnsafeMutableRawPointer?) {
        switch method {
        case .playMotion:
            guard let call = Self.load(PlayMotionPayload.self, from: payload),
                  let id = Self.string(call.stringPtr) else { return nil }
            self = .playMotion(id: id, isLoop: call.isLoop != 0)
        case .stopMotion:
            guard let id = Self.loneString(payload) else { return nil }
            self = .stopMotion(id: id)
        case .applyExpression:
            guard let name = Self.loneString(payload) else { return nil }
            self = .applyExpression(name: name)
        case .sendHandPacketV1:
            guard let call = Self.load(HandPacketV1Payload.self, from: payload),
                  let bytes = call.bytes, call.byteCount > 0 else { return nil }
            self = .sendHandPacketV1(Data(bytes: bytes, count: Int(call.byteCount)))
        case .applyExpressionTransition:
            guard let call = Self.load(ExpressionTransitionPayload.self, from: payload) else { return nil }
            var weights: [String: Float] = [:]
            if let names = call.names, let values = call.weights {
                weights = Dictionary((0..<Int(call.count)).map { (String(cString: names[$0]), values[$0]) }) { first, _ in first }
            }
            self = .applyExpressionTransition(
                weights: weights, duration: call.duration,
                easing: TransitionEasing(rawValue: call.easing) ?? .easeInOut
            )
        case .setGaze:
            guard let call = Self.load(GazePayload.self, from: payload) else { return nil }
            self = .setGaze(
                mode: GazeMode(rawValue: call.mode) ?? .auto,
                yaw: call.yaw, pitch: call.pitch, movesHead: call.movesHead != 0
            )
        case .addTrackingMapping:
            guard let call = Self.load(TrackingMappingPayload.self, from: payload),
                  let mode = TrackingMode(rawValue: call.mode),
                  let inputKey = Self.string(call.inputKeyPtr),
                  let outputKey = Self.string(call.outputKeyPtr) else { return nil }
            self = .addTrackingMapping(TrackingMapping(
                mode: mode, inputKey: inputKey, outputKey: outputKey,
                inputRangeMin: call.inputRangeMin, inputRangeMax: call.inputRangeMax,
                outputRangeMin: call.outputRangeMin, outputRangeMax: call.outputRangeMax,
                filterType: call.filterType, filterParam0: call.filterParam0, filterParam1: call.filterParam1
            ))
        case .clearTrackingMapping:
            // The mode travels as the pointer's bit pattern, so a nil pointer is mode 0
            guard let mode = TrackingMode(rawValue: Int32(Int(bitPattern: payload))) else { return nil }
            self = .clearTrackingMapping(mode: mode)
        case .setScreenResolution:
            guard let call = Self.load(ScreenResolutionPayload.self, from: payload) else { return nil }
            self = .setScreenResolution(width: call.width, height: call.height)
        case .registerImportedMotion:
            guard let call = Self.load(RegisterImportedMotionPayload.self, from: payload),
                  let id = Self.string(call.motionIDPtr),
                  let path = Self.string(call.pathPtr),
                  let requestID = Self.requestID(call.requestIDPtr) else { return nil }
            self = .registerImportedMotion(
                id: id, path: path, axisMask: call.axisMask,
                loadImmediately: call.loadImmediately != 0, isPose: call.isPose != 0, requestID: requestID
            )
        case .updateImportedMotionAxes:
            guard let call = Self.load(ImportedMotionAxesPayload.self, from: payload),
                  let id = Self.string(call.motionIDPtr) else { return nil }
            self = .updateImportedMotionAxes(id: id, axisMask: call.axisMask)
        case .removeImportedMotion:
            guard let id = Self.loneString(payload) else { return nil }
            self = .removeImportedMotion(id: id)
        case .setTrackingChannelEnabled:
            guard let call = Self.load(TrackingChannelEnabledPayload.self, from: payload),
                  let channel = TrackingChannel(rawValue: call.channel) else { return nil }
            self = .setTrackingChannelEnabled(channel, isEnabled: call.isEnabled != 0)
        case .setTrackingMirror:
            guard let call = Self.load(TrackingMirrorPayload.self, from: payload) else { return nil }
            self = .setTrackingMirror(isMirrored: call.isMirrored != 0)
        case .loadVRM:
            guard let call = Self.load(LoadVRMPayload.self, from: payload) else { return nil }
            self = .loadVRM(
                path: Self.string(call.pathPtr) ?? "",
                source: VRMLoadSource(rawValue: call.source) ?? .file,
                requestID: Self.requestID(call.requestIDPtr)
            )
        case .applyAccessoryPlacements:
            guard let call = Self.load(ApplyAccessoryPlacementsPayload.self, from: payload),
                  let json = Self.string(call.jsonPtr),
                  let requestID = Self.requestID(call.requestIDPtr) else { return nil }
            self = .applyAccessoryPlacements(json: json, requestID: requestID)
        case .cameraControl:
            guard let call = Self.load(CameraControlPayload.self, from: payload) else { return nil }
            self = .cameraControl(CameraControlIntent(rawValue: call.intent) ?? .commit, dx: call.dx, dy: call.dy)
        }
    }

    private static func load<Payload>(_ type: Payload.Type, from payload: UnsafeMutableRawPointer?) -> Payload? {
        payload?.assumingMemoryBound(to: type).pointee
    }

    private static func string(_ pointer: UnsafePointer<CChar>?) -> String? {
        pointer.map { String(cString: $0) }
    }

    /// A method without a payload struct passes its string as the payload itself.
    private static func loneString(_ payload: UnsafeMutableRawPointer?) -> String? {
        payload.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) }
    }

    private static func requestID(_ pointer: UnsafePointer<CChar>?) -> UUID? {
        string(pointer).flatMap(UUID.init(uuidString:))
    }
}
