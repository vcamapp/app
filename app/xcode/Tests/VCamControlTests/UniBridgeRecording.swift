import Testing
import Foundation
@testable import VCamBridge

@MainActor
func recordedMethodCalls<Call>(_ decode: @escaping (UniBridgeMethodId, UnsafeMutableRawPointer?) -> Call?, during body: () -> Void) -> [Call] {
    var calls: [Call] = []
    let originalCallback = UniBridge.methodCallback
    defer {
        UniBridge.methodCallback = originalCallback
    }
    UniBridge.methodCallback = { method, payload, _ in
        if let call = decode(method, payload) {
            calls.append(call)
        }
    }
    body()
    return calls
}

@MainActor
func recordedTriggers(during body: () -> Void) -> [UniBridge.TriggerType] {
    var triggered: [UniBridge.TriggerType] = []
    let mapper = UniBridge.shared.triggerMapper
    let originalGetValue = mapper.getValue
    defer {
        mapper.getValue = originalGetValue
    }
    mapper.getValue = { triggered.append($0) }
    body()
    return triggered
}

/// Records loadVRM calls and completes each one with `errorCode`, standing in for the engine
@MainActor
func completingModelLoads(errorCode: Int32, during body: () async throws -> Void) async rethrows -> [(path: String, source: VRMLoadSource)] {
    nonisolated(unsafe) var calls: [(path: String, source: VRMLoadSource)] = []
    let originalCallback = UniBridge.methodCallback
    defer {
        UniBridge.methodCallback = originalCallback
    }
    UniBridge.methodCallback = { method, payload, _ in
        guard case .loadVRM(let path, let source, _)? = UniBridgeCall(method: method, payload: payload) else { return }
        calls.append((path, source))
        MainActor.assumeIsolated {
            UniBridge.completeRequest(method: method, payload: payload, errorCode: errorCode)
        }
    }
    try await body()
    return calls
}

/// Tests that suspend while recording take turns: the bridge has one callback, and a test
/// that resumes after another one replaced it would miss its calls. The tests of the controls
/// that run animations go along, since a change through those controls ends a running animation.
@Suite(.serialized)
enum RecordingWhileSuspendedTests {}
