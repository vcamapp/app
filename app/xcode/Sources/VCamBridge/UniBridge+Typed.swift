import Foundation
import VCamTrackingCore

// MARK: - VRM Load Source Enum
/// Where a VRM load request originates. The engine decides the avatar metadata
/// and whether to persist the file for restart restoration based on this.
public enum VRMLoadSource: Int32, Sendable {
    case file = 0
    case vroidHub = 1
}

public enum CameraControlIntent: Int32, Sendable {
    case pan = 0
    case orbit = 1
    case zoom = 2
    case commit = 3
    /// `dx` is a magnification relative to now: 2 shows the avatar twice as large
    case magnify = 4
}

// MARK: - Payload Value Enums
public enum TransitionEasing: Int32, Sendable {
    case linear = 0
    case easeIn = 1
    case easeOut = 2
    case easeInOut = 3
}

public enum GazeMode: Int32, Sendable {
    case auto = 0
    case camera = 1
    case direction = 2
}

// MARK: - Bridge Callback
public extension UniBridge {
    @MainActor static var methodCallback: (UniBridgeMethodId, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = { _, _, _ in }
}

// MARK: - Bridge Implementation

public extension UniBridge {
    /// The pointer handed to the engine is only valid while `methodCallback` runs synchronously,
    /// so the receiver must copy anything it needs to keep.
    private static func send<Payload>(_ method: UniBridgeMethodId, payload: inout Payload) {
        withUnsafeMutablePointer(to: &payload) { payloadPtr in
            methodCallback(method, payloadPtr, nil)
        }
    }

    /// Sends a lone string as the whole payload, with the same lifetime rule as ``send(_:payload:)``.
    private static func send(_ method: UniBridgeMethodId, string: String) {
        string.withCString { stringPtr in
            methodCallback(method, UnsafeMutableRawPointer(mutating: stringPtr), nil)
        }
    }

    static func playMotion(id: String, isLoop: Bool) {
        id.withCString { idPtr in
            var payload = PlayMotionPayload(stringPtr: idPtr, isLoop: isLoop ? 1 : 0)
            send(.playMotion, payload: &payload)
        }
    }

    static func stopMotion(id: String) {
        send(.stopMotion, string: id)
    }

    static func registerImportedMotion(id: String, path: String, axisMask: UInt8, loadImmediately: Bool, isPose: Bool, requestID: UUID) {
        id.withCString { idPtr in
            path.withCString { pathPtr in
                requestID.uuidString.withCString { requestIDPtr in
                    var payload = RegisterImportedMotionPayload(
                        motionIDPtr: idPtr,
                        pathPtr: pathPtr,
                        requestIDPtr: requestIDPtr,
                        axisMask: axisMask,
                        loadImmediately: loadImmediately ? 1 : 0,
                        isPose: isPose ? 1 : 0
                    )
                    send(.registerImportedMotion, payload: &payload)
                }
            }
        }
    }

    static func updateImportedMotionAxes(id: String, axisMask: UInt8) {
        id.withCString { idPtr in
            var payload = ImportedMotionAxesPayload(motionIDPtr: idPtr, axisMask: axisMask)
            send(.updateImportedMotionAxes, payload: &payload)
        }
    }

    static func removeImportedMotion(id: String) {
        send(.removeImportedMotion, string: id)
    }

    static func setTrackingChannelEnabled(_ channel: TrackingChannel, isEnabled: Bool) {
        var payload = TrackingChannelEnabledPayload(channel: channel.rawValue, isEnabled: isEnabled ? 1 : 0)
        send(.setTrackingChannelEnabled, payload: &payload)
    }

    static func setTrackingMirror(isMirrored: Bool) {
        var payload = TrackingMirrorPayload(isMirrored: isMirrored ? 1 : 0)
        send(.setTrackingMirror, payload: &payload)
    }

    static func cameraControl(_ intent: CameraControlIntent, dx: Float = 0, dy: Float = 0) {
        var payload = CameraControlPayload(intent: intent.rawValue, dx: dx, dy: dy)
        send(.cameraControl, payload: &payload)
    }

    static func applyExpression(name: String) {
        send(.applyExpression, string: name)
    }

    static func applyExpressionTransition(expressions: [(name: String, weight: Float)], duration: Float, easing: TransitionEasing) {
        let names = expressions.map { UnsafePointer<CChar>(strdup($0.name)!) }
        defer {
            for name in names {
                free(UnsafeMutablePointer(mutating: name))
            }
        }
        names.withUnsafeBufferPointer { names in
            expressions.map(\.weight).withUnsafeBufferPointer { weights in
                var payload = ExpressionTransitionPayload(
                    names: names.baseAddress, weights: weights.baseAddress, count: Int32(names.count),
                    duration: duration, easing: easing.rawValue
                )
                send(.applyExpressionTransition, payload: &payload)
            }
        }
    }

    static func setGaze(mode: GazeMode, yaw: Float, pitch: Float, movesHead: Bool) {
        var payload = GazePayload(mode: mode.rawValue, yaw: yaw, pitch: pitch, movesHead: movesHead ? 1 : 0)
        send(.setGaze, payload: &payload)
    }

    static func addTrackingMapping(mode: TrackingMode, inputKey: String, outputKey: String, inputRangeMin: Float, inputRangeMax: Float, outputRangeMin: Float, outputRangeMax: Float, filter: TrackingFilter = .none) {
        inputKey.withCString { inputKeyPtr in
            outputKey.withCString { outputKeyPtr in
                var payload = TrackingMappingPayload(
                    mode: mode.rawValue,
                    inputKeyPtr: inputKeyPtr,
                    outputKeyPtr: outputKeyPtr,
                    inputRangeMin: inputRangeMin,
                    inputRangeMax: inputRangeMax,
                    outputRangeMin: outputRangeMin,
                    outputRangeMax: outputRangeMax,
                    filterType: filter.typeId,
                    filterParam0: filter.parameters.count > 0 ? filter.parameters[0] : 0,
                    filterParam1: filter.parameters.count > 1 ? filter.parameters[1] : 0
                )
                send(.addTrackingMapping, payload: &payload)
            }
        }
    }

    static func clearTrackingMapping(mode: TrackingMode) {
        let modePtr = UnsafeMutableRawPointer(bitPattern: Int(mode.rawValue))
        methodCallback(.clearTrackingMapping, modePtr, nil)
    }

    static func setScreenResolution(width: Int32, height: Int32) {
        var payload = ScreenResolutionPayload(width: width, height: height)
        send(.setScreenResolution, payload: &payload)
    }

    static func loadVRM(path: String, source: VRMLoadSource = .file, requestID: UUID? = nil) {
        path.withCString { pathPtr in
            (requestID?.uuidString ?? "").withCString { requestIDPtr in
                var payload = LoadVRMPayload(pathPtr: pathPtr, requestIDPtr: requestIDPtr, source: source.rawValue)
                send(.loadVRM, payload: &payload)
            }
        }
    }

    static func applyAccessoryPlacements(json: String, requestID: UUID) {
        json.withCString { jsonPtr in
            requestID.uuidString.withCString { requestIDPtr in
                var payload = ApplyAccessoryPlacementsPayload(jsonPtr: jsonPtr, requestIDPtr: requestIDPtr)
                send(.applyAccessoryPlacements, payload: &payload)
            }
        }
    }

    static func sendHandPacketV1(_ data: Data) {
        data.withUnsafeBytes { raw in
            guard
                let byteCount = Int32(exactly: raw.count),
                byteCount > 0,
                let bytes = raw.baseAddress?.assumingMemoryBound(to: UInt8.self)
            else {
                return
            }

            var payload = HandPacketV1Payload(bytes: bytes, byteCount: byteCount)
            send(.sendHandPacketV1, payload: &payload)
        }
    }
}

public extension UniBridge {
    /// `addWind` carries its direction as `Int32`, so both ends shift the digits by
    /// this factor. Changing it on one side alone scales the wind by 100000
    static let windDirectionScale: Float = 100_000
}
