import Foundation
import Testing
import VCamBridge
import VCamBridgeTesting
import VCamControl
import VCamData
import VCamEntity
@testable import VCamRemoteControl

// Serialized: the tests swap global hooks (AvatarBackends.current / SceneControl.provider)
// and suspend while awaiting responses, so parallel tests would interfere
@MainActor
@Suite(.serialized)
struct VCamAPIServiceTests {
    private static let library: MotionLibrary = {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "VCamRemoteControlTests")
            .appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return MotionLibrary(store: ImportedMotionStore(directory: directory))
    }()

    private func recordedCalls<Call>(
        _ decode: (RecordingAvatarBackend.Call) -> Call?,
        during body: () async throws -> Void
    ) async rethrows -> [Call] {
        let backend = RecordingAvatarBackend()
        try await backend.attached(during: body)
        return backend.calls.compactMap(decode)
    }

    private func appliedExpressionNames(during body: () async throws -> Void) async rethrows -> [String] {
        try await recordedCalls({
            guard case .applyExpression(let name) = $0 else { return nil }
            return name
        }, during: body)
    }

    private func makeService(
        connectionID: UUID = UUID(),
        modelManager: ModelManager = ModelManager(models: []),
        uniState: UniState = UniState(),
        eventPublisher: EventPublisher = EventPublisher(),
        importManager: AvatarImportManager = .shared
    ) -> VCamAPIService {
        VCamAPIService(
            connectionID: connectionID,
            modelManager: modelManager,
            motionLibrary: Self.library,
            uniState: uniState,
            eventPublisher: eventPublisher,
            importManager: importManager
        )
    }

    private func call(_ service: VCamAPIService, method: String, params: String = "{}") async throws -> [String: JSONValue] {
        try await respond(service, to: #"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":\#(params)}"#)
    }

    private func respond(_ service: VCamAPIService, to body: String) async throws -> [String: JSONValue] {
        let response = try #require(await VCamServer(handler: service).handle(Data(body.utf8)))
        return try JSONDecoder().decode([String: JSONValue].self, from: response)
    }

    private func expectError(_ response: [String: JSONValue], code: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .object(let error)? = response["error"] else {
            Issue.record("Unexpected response: \(response)", sourceLocation: sourceLocation)
            return
        }
        #expect(error["code"] == .int(code), sourceLocation: sourceLocation)
    }

    private func errorObject(of response: [String: JSONValue]) -> (code: Int, dataCode: String)? {
        guard case .object(let error)? = response["error"],
              case .int(let code)? = error["code"],
              case .object(let data)? = error["data"],
              case .string(let dataCode)? = data["code"] else { return nil }
        return (code, dataCode)
    }

    private func object(_ value: JSONValue?, in response: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: JSONValue] {
        let object: [String: JSONValue]? = if case .object(let object)? = value { object } else { nil }
        return try #require(object, "Unexpected response: \(response)", sourceLocation: sourceLocation)
    }

    private func array(_ value: JSONValue?, in response: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) throws -> [JSONValue] {
        let array: [JSONValue]? = if case .array(let array)? = value { array } else { nil }
        return try #require(array, "Unexpected response: \(response)", sourceLocation: sourceLocation)
    }

    private func string(_ value: JSONValue?, in response: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
        let string: String? = if case .string(let string)? = value { string } else { nil }
        return try #require(string, "Unexpected response: \(response)", sourceLocation: sourceLocation)
    }

    private func resultObject(of response: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: JSONValue] {
        try object(response["result"], in: response, sourceLocation: sourceLocation)
    }

    private func resultArray(of response: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) throws -> [JSONValue] {
        try array(response["result"], in: response, sourceLocation: sourceLocation)
    }

    private func capabilities(of info: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) throws -> [JSONValue] {
        try array(resultObject(of: info, sourceLocation: sourceLocation)["capabilities"], in: info, sourceLocation: sourceLocation)
    }

    @Test
    func appGetInfoReturnsAPIVersionFromBundledSpecification() async throws {
        let response = try await call(makeService(), method: "app.getInfo")
        #expect(try resultObject(of: response)["apiVersion"] == .string(APISpecification.apiVersion))
        #expect(try capabilities(of: response).contains(.string("subtitle")))
    }

    @Test
    func rpcDiscoverServesBundledSpecification() async throws {
        let response = try await call(makeService(), method: "rpc.discover")
        let info = try object(resultObject(of: response)["info"], in: response)
        #expect(info["version"] == .string(APISpecification.apiVersion))
    }

    @Test
    func motionPlayUsesAPITriggerLoopDefault() async throws {
        let motionID = MotionID.builtIn(name: "hi").rawValue
        var response: [String: JSONValue] = [:]
        let played = try await recordedCalls({ call -> (id: String, isLoop: Bool)? in
            guard case .playMotion(let id, let isLoop) = call else { return nil }
            return (id, isLoop)
        }) {
            response = try await call(
                makeService(), method: "motion.play", params: #"{"motionId": "\#(motionID)"}"#)
        }

        #expect(response["result"] == .bool(true))
        #expect(played.count == 1)
        #expect(played.first?.id == motionID)
        #expect(played.first?.isLoop == false)
    }

    @Test
    func motionPlayReportsUnknownMotion() async throws {
        for motionID in ["invalid", "builtin:not-registered"] {
            let response = try await call(
                makeService(), method: "motion.play", params: #"{"motionId": "\#(motionID)"}"#)
            let error = errorObject(of: response)
            #expect(error?.code == 1002)
            #expect(error?.dataCode == "motion_not_found")
        }
    }

    @Test
    func motionStopReportsUnknownBuiltInMotion() async throws {
        let response = try await call(
            makeService(), method: "motion.stop", params: #"{"motionId": "builtin:not-registered"}"#)
        let error = errorObject(of: response)
        #expect(error?.code == 1002)
        #expect(error?.dataCode == "motion_not_found")
    }

    @Test
    func motionStopWithoutIDStopsEveryPlayingMotion() async throws {
        let uniState = UniState()
        uniState.isMotionPlaying = ["builtin:hi": true, "builtin:bye": false]
        var response: [String: JSONValue] = [:]
        let stopped = try await recordedCalls({ call -> String? in
            guard case .stopMotion(let id) = call else { return nil }
            return id
        }) {
            response = try await call(makeService(uniState: uniState), method: "motion.stop", params: "{}")
        }

        #expect(response["result"] == .bool(true))
        #expect(stopped == ["builtin:hi"])
    }

    @Test
    func avatarLoadReportsUnknownAvatar() async throws {
        let response = try await call(
            makeService(), method: "avatar.load", params: #"{"avatarId": "\#(UUID().uuidString)"}"#)
        let error = errorObject(of: response)
        #expect(error?.code == 1001)
        #expect(error?.dataCode == "avatar_not_found")
    }

    @Test
    func avatarListReturnsRegisteredModels() async throws {
#if FEATURE_3
        let model = Models.Model(name: "internal-name", displayName: "Ada", type: .vrm)
#else
        let model = Models.Model(name: "internal-name", displayName: "Ada", type: .live2d)
#endif
        let service = makeService(modelManager: ModelManager(models: [model]))
        let response = try await call(service, method: "avatar.list")
        let avatars = try resultArray(of: response)
        let avatar = try object(avatars.first, in: response)
        #expect(avatars.count == 1)
        #expect(avatar["id"] == .string(model.id.uuidString))
        #expect(avatar["name"] == .string("Ada"))
    }

    @Test
    func expressionSetValidatesAgainstCurrentExpressions() async throws {
        let uniState = UniState()
        uniState.expressions = [.init(name: "Joy")]
        let service = makeService(uniState: uniState)

        var success: [String: JSONValue] = [:]
        let applied = try await appliedExpressionNames {
            success = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": 1}]}"#)
        }
        #expect(success["result"] == .bool(true))
        #expect(applied == ["Joy"])

        let failure = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "Angry", "weight": 1}]}"#)
        #expect(errorObject(of: failure)?.code == 1003)
    }

    @Test
    func expressionSetKeepsTheExpressionWhenRepeated() async throws {
        let uniState = UniState()
        uniState.expressions = [.init(name: "Joy")]
        let service = makeService(uniState: uniState)

        let applied = try await appliedExpressionNames {
            _ = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": 1}]}"#)
            _ = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": 1}]}"#)
        }

        #expect(applied == ["Joy", "Joy"])
        #expect(uniState.currentExpressionName == "Joy")
    }

    private struct InvalidParams: Sendable, CustomTestStringConvertible {
        let name: String
        let method: String
        let params: String

        var testDescription: String { "\(name): \(method) \(params)" }
    }

    @Test(arguments: [
        InvalidParams(name: "A weight out of range", method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": -0.1}]}"#),
        InvalidParams(name: "A weight out of range", method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": 1.1}]}"#),
        InvalidParams(name: "Not a view", method: "camera.set", params: #"{"zoom": 11}"#),
        InvalidParams(name: "Not a view", method: "camera.set", params: #"{"position": [0, 1]}"#),
        InvalidParams(name: "Not a view", method: "camera.set", params: #"{"rotation": [0, 1, 2, 3]}"#),
        InvalidParams(name: "A zoom out of range", method: "camera.adjust", params: #"{"zoom": 0}"#),
        InvalidParams(name: "A zoom out of range", method: "camera.adjust", params: #"{"zoom": -1}"#),
        InvalidParams(name: "A zoom out of range", method: "camera.adjust", params: #"{"zoom": 11}"#),
        InvalidParams(name: "A duration out of range", method: "scene.load", params: #"{"sceneId": 2, "duration": 100}"#),
        InvalidParams(name: "A duration out of range", method: "camera.adjust", params: #"{"zoom": 1, "duration": -1}"#),
        InvalidParams(name: "A duration out of range", method: "camera.adjust", params: #"{"zoom": 1, "duration": 61}"#),
        InvalidParams(name: "A duration out of range", method: "object.update", params: #"{"objectId": 1, "placement": {"x": 0}, "duration": -1}"#),
        InvalidParams(name: "A duration out of range", method: "object.update", params: #"{"objectId": 1, "placement": {"x": 0}, "duration": 61}"#),
        InvalidParams(name: "A placement beyond 32-bit floats", method: "object.update", params: #"{"objectId": 1, "placement": {"x": 1e300}}"#),
        InvalidParams(name: "A pan beyond 32-bit floats", method: "camera.adjust", params: #"{"panX": 1e300}"#),
        InvalidParams(name: "A position beyond 32-bit floats", method: "camera.set", params: #"{"position": [1e300, 0, 0]}"#),
        InvalidParams(name: "An impossible time", method: "video.update", params: #"{"objectId": 8, "time": -1}"#),
    ])
    private func invalidParamsAreRejected(_ request: InvalidParams) async throws {
        let uniState = UniState()
        uniState.expressions = [.init(name: "Joy")]
        let objects = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneControl.self, with: MockSceneProvider()) {
            try await replacing(\.provider, of: SceneObjectControl.self, with: objects) {
                let response = try await call(makeService(uniState: uniState), method: request.method, params: request.params)
                expectError(response, code: -32602)
            }
        }
        #expect(objects.videoChanges.isEmpty)
    }

    @Test
    func expressionSetMixesAndReportsTheExpressions() async throws {
        let uniState = UniState()
        uniState.expressions = [.init(name: "笑顔"), .init(name: "Angry")]
        let service = makeService(uniState: uniState)

        let response = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "笑顔", "weight": 0.7}, {"name": "Angry", "weight": 0.3}]}"#)

        #expect(response["result"] == .bool(true))
        #expect(uniState.currentExpressions == [.init(name: "笑顔", weight: 0.7), .init(name: "Angry", weight: 0.3)])
        let state = try await call(service, method: "state.get")
        let result = try resultObject(of: state)
        #expect(result["expressions"] == .array([
            .object(["name": .string("笑顔"), "weight": .number(0.7)]),
            .object(["name": .string("Angry"), "weight": .number(0.3)]),
        ]))
    }

    @Test
    func expressionSetPassesOnTheNameAsTheListSpellsIt() async throws {
        let uniState = UniState()
        let composed = "が"
        uniState.expressions = [.init(name: composed)]

        let decomposed = "\u{304B}\u{3099}"
        _ = try await call(makeService(uniState: uniState), method: "expression.set", params: #"{"expressions": [{"name": "\#(decomposed)", "weight": 0.5}]}"#)

        #expect(uniState.currentExpressions.first?.name.utf8.elementsEqual(composed.utf8) == true)
    }

    @Test
    func expressionSetChangesNothingWhenAnyExpressionIsWrong() async throws {
        let uniState = UniState()
        uniState.expressions = [.init(name: "Joy")]
        uniState.currentExpressionName = "Joy"
        let service = makeService(uniState: uniState)

        let unknown = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": 0.5}, {"name": "Angry", "weight": 0.5}]}"#)
        #expect(errorObject(of: unknown)?.dataCode == "expression_not_found")

        let repeated = try await call(service, method: "expression.set", params: #"{"expressions": [{"name": "Joy", "weight": 0.5}, {"name": "Joy", "weight": 0.5}]}"#)
        expectError(repeated, code: -32602)
        #expect(uniState.currentExpressions == [.init(name: "Joy", weight: 1)])
    }

    @Test
    func gazeTakesItsTargetsAndRejectsAnglesOutOfRange() async throws {
        let calls = try await recordedCalls({ call -> RecordingAvatarBackend.Call? in
            guard case .setGaze = call else { return nil }
            return call
        }) {
            _ = try await call(makeService(), method: "gaze.set", params: #"{"mode": "direction", "yaw": 30, "pitch": -5, "movesHead": false}"#)
            _ = try await call(makeService(), method: "gaze.set", params: #"{"mode": "camera"}"#)
            _ = try await call(makeService(), method: "gaze.set", params: #"{"mode": "auto"}"#)
            for params in [#"{"mode": "direction", "yaw": 120}"#, #"{"mode": "direction", "pitch": 60}"#] {
                let failure = try await call(makeService(), method: "gaze.set", params: params)
                expectError(failure, code: -32602)
            }
        }

        #expect(calls == [
            .setGaze(.direction(yaw: 30, pitch: -5), movesHead: false),
            .setGaze(.camera, movesHead: true),
            .setGaze(.auto, movesHead: true),
        ])
    }

    @Test
    func anEmptyListTakesTheExpressionsOff() async throws {
        let uniState = UniState()
        uniState.currentExpressionName = "Joy"
        let service = makeService(uniState: uniState)

        var response: [String: JSONValue] = [:]
        let applied = try await appliedExpressionNames {
            response = try await call(service, method: "expression.set", params: #"{"expressions": []}"#)
        }

        #expect(response["result"] == .bool(true))
        #expect(applied == [""])
        #expect(uniState.currentExpressionName == nil)
    }

    @Test(arguments: ["scene.get", "scene.list", "object.list"])
    func methodsReportNotReadyWithoutProvider(method: String) async throws {
        try await replacing(\.provider, of: SceneControl.self, with: nil) {
            try await replacing(\.provider, of: SceneObjectControl.self, with: nil) {
                let error = errorObject(of: try await call(makeService(), method: method))
                #expect(error?.code == 1000)
                #expect(error?.dataCode == "not_ready")
            }
        }
    }

    @Test
    func stateGetReportsTheSubtitle() async throws {
        let uniState = UniState()
        uniState.subtitle = "Hello"

        let response = try await call(makeService(uniState: uniState), method: "state.get")

        let result = try resultObject(of: response)
        #expect(result["subtitle"] == .string("Hello"))
    }

    @Test
    func emojiShowPresentsOneEmojiAndListsTheCapability() async throws {
        var presentedCount = 0
        try await replacing(\.presentStamp, of: EmojiControl.self, with: { _ in presentedCount += 1 }) {
            let info = try await call(makeService(), method: "app.getInfo")
            #expect(try capabilities(of: info).contains(.string("emoji")))

            let shown = try await call(makeService(), method: "emoji.show", params: #"{"emoji": "🎉"}"#)
            #expect(shown["result"] == .bool(true))
            #expect(presentedCount == 1)

            for invalid in ["", "🎉🎉", "a"] {
                let failure = try await call(makeService(), method: "emoji.show", params: #"{"emoji": "\#(invalid)"}"#)
                expectError(failure, code: -32602)
            }
            #expect(presentedCount == 1)
        }
    }

    @Test
    func emojiShowIsUnsupportedWithoutAnOverlay() async throws {
        try await replacing(\.presentStamp, of: EmojiControl.self, with: nil) {
            let response = try await call(makeService(), method: "emoji.show", params: #"{"emoji": "🎉"}"#)

            #expect(errorObject(of: response)?.dataCode == "unsupported_operation")
        }
    }

    @Test
    func trackingGetStateReportsTheSources() async throws {
        try await replacing(\.provider, of: TrackingControl.self, with: nil) {
            let notReady = try await call(makeService(), method: "tracking.getState")
            #expect(errorObject(of: notReady)?.dataCode == "not_ready")
        }

        let provider = MockTrackingProvider(sources: [
            .init(id: "vcamMotion", status: .connected),
            .init(id: "vmcProtocol", status: .connecting),
            .init(id: "iFacialMocap", status: .disconnected),
        ])
        try await replacing(\.provider, of: TrackingControl.self, with: provider) {
            let response = try await call(makeService(), method: "tracking.getState")
            #expect(response["result"] == .object(["sources": .array([
                .object(["id": .string("vcamMotion"), "status": .string("connected")]),
                .object(["id": .string("vmcProtocol"), "status": .string("connecting")]),
                .object(["id": .string("iFacialMocap"), "status": .string("disconnected")]),
            ])]))
        }
    }

    // MARK: - Accessories

    @Test
    func accessoriesArePutOnAndTakenOff() async throws {
        let provider = MockAccessoryProvider(accessories: [
            .init(id: "builtin:hat", name: "Hat", isWorn: false),
            .init(id: "builtin:glasses", name: "Glasses", isWorn: true),
        ])
        func wornIDs() -> [String] { provider.accessories.filter(\.isWorn).map(\.id) }
        try await replacing(\.provider, of: AccessoryControl.self, with: provider) {
            let list = try await call(makeService(), method: "accessory.list")
            #expect(list["result"] == .array([
                .object(["id": .string("builtin:hat"), "name": .string("Hat"), "isWorn": .bool(false)]),
                .object(["id": .string("builtin:glasses"), "name": .string("Glasses"), "isWorn": .bool(true)]),
            ]))

            // Sending the same request again keeps the state
            for _ in 0..<2 {
                let response = try await call(makeService(), method: "accessory.putOn", params: #"{"accessoryId": "builtin:hat"}"#)
                #expect(response["result"] == .bool(true))
                #expect(wornIDs() == ["builtin:hat", "builtin:glasses"])
            }
            _ = try await call(makeService(), method: "accessory.takeOff", params: #"{"accessoryId": "builtin:glasses"}"#)
            #expect(wornIDs() == ["builtin:hat"])
        }
    }

    @Test
    func accessoryErrorsTellWhatWentWrong() async throws {
        let provider = MockAccessoryProvider(accessories: [.init(id: "builtin:hat", name: "Hat", isWorn: false)])
        try await replacing(\.provider, of: AccessoryControl.self, with: provider) {
            let missing = try await call(makeService(), method: "accessory.putOn", params: #"{"accessoryId": "imported:x"}"#)
            #expect(errorObject(of: missing)?.dataCode == "accessory_not_found")

            for (error, code) in [(AccessoryControlError.notWearable, "accessory_not_wearable"), (.avatarNotLoaded, "not_ready")] {
                provider.error = error
                let response = try await call(makeService(), method: "accessory.putOn", params: #"{"accessoryId": "builtin:hat"}"#)
                #expect(errorObject(of: response)?.dataCode == code)
            }
        }
        try await replacing(\.provider, of: AccessoryControl.self, with: nil) {
            let response = try await call(makeService(), method: "accessory.list")
            #expect(errorObject(of: response)?.dataCode == "unsupported_operation")
        }
    }

    // MARK: - Shortcuts

    @Test
    func shortcutListKeepsTheOrderAndTitles() async throws {
        var first = VCamShortcut.create()
        first.title = "Wave"
        let untitled = VCamShortcut.create()
        try await replacing(\.provider, of: ShortcutControl.self, with: MockShortcutProvider(shortcuts: [first, untitled])) {
            let response = try await call(makeService(), method: "shortcut.list")
            #expect(response["result"] == .array([
                .object(["id": .string(first.id.uuidString), "title": .string("Wave")]),
                .object(["id": .string(untitled.id.uuidString), "title": .string("")]),
            ]))
        }

        try await replacing(\.provider, of: ShortcutControl.self, with: nil) {
            let response = try await call(makeService(), method: "shortcut.list")
            #expect(errorObject(of: response)?.dataCode == "not_ready")
        }
    }

    @Test
    func shortcutRunRespondsAfterTheShortcutFinishes() async throws {
        let shortcut = VCamShortcut.create()
        let provider = MockShortcutProvider(shortcuts: [shortcut])
        try await replacing(\.provider, of: ShortcutControl.self, with: provider) {
            let response = try await call(makeService(), method: "shortcut.run", params: #"{"shortcutId": "\#(shortcut.id)"}"#)
            #expect(response["result"] == .bool(true))
            #expect(provider.performedIDs == [shortcut.id])

            let missing = try await call(makeService(), method: "shortcut.run", params: #"{"shortcutId": "\#(UUID())"}"#)
            #expect(errorObject(of: missing)?.dataCode == "shortcut_not_found")
        }
    }

    @Test
    func shortcutRunReportsWhyItDidNotRun() async throws {
        let shortcut = VCamShortcut.create()
        let provider = MockShortcutProvider(shortcuts: [shortcut])
        let params = #"{"shortcutId": "\#(shortcut.id)"}"#
        try await replacing(\.provider, of: ShortcutControl.self, with: provider) {
            provider.error = ShortcutControlError.alreadyRunning
            let running = try await call(makeService(), method: "shortcut.run", params: params)
            #expect(errorObject(of: running)?.dataCode == "shortcut_running")

            provider.error = CancellationError()
            let failed = try await call(makeService(), method: "shortcut.run", params: params)
            #expect(errorObject(of: failed)?.dataCode == "shortcut_failed")
        }
    }

    // MARK: - Recording

    @Test
    func recordingStartsStopsAndReportsTheState() async throws {
        let provider = MockRecordingProvider()
        try await replacing(\.provider, of: RecordingControl.self, with: provider) {
            let idle = try await call(makeService(), method: "recording.getState")
            #expect(idle["result"] == .object(["status": .string("idle")]))

            let started = try await call(makeService(), method: "recording.start")
            #expect(started["result"] == .bool(true))
            let recording = try await call(makeService(), method: "recording.getState")
            let state = try resultObject(of: recording)
            let duration: Double? = if case .number(let duration)? = state["duration"] { duration } else { nil }
            #expect(state["status"] == .string("recording"))
            #expect(try #require(duration) >= 3)

            let stopped = try await call(makeService(), method: "recording.stop")
            #expect(stopped["result"] == .bool(true))
            #expect(provider.stopCount == 1)

            RecordingControl.provider = nil
            let notReady = try await call(makeService(), method: "recording.start")
            #expect(errorObject(of: notReady)?.dataCode == "not_ready")
        }
    }

    @Test
    func recordingStartReportsWhyItDidNotStart() async throws {
        let provider = MockRecordingProvider()
        try await replacing(\.provider, of: RecordingControl.self, with: provider) {
            provider.startError = RecordingControlError.noFolder
            let noFolder = try await call(makeService(), method: "recording.start")
            #expect(errorObject(of: noFolder)?.dataCode == "recording_folder_not_set")

            provider.startError = CocoaError(.fileWriteNoPermission)
            let failed = try await call(makeService(), method: "recording.start")
            #expect(errorObject(of: failed)?.dataCode == "recording_failed")
        }
    }

    // MARK: - Scenes

    @Test
    func sceneOperationsReportTheirErrors() async throws {
        let provider = MockSceneProvider()
        try await replacing(\.provider, of: SceneControl.self, with: provider) {
            let created = try await call(makeService(), method: "scene.create", params: #"{"name": "Talk"}"#)
            #expect(created["result"] == .object(["id": .int(3), "name": .string("Talk")]))

            let missing = try await call(makeService(), method: "scene.rename", params: #"{"sceneId": 99, "name": "x"}"#)
            #expect(errorObject(of: missing)?.dataCode == "scene_not_found")

            let renamed = try await call(makeService(), method: "scene.rename", params: #"{"sceneId": 2, "name": "Sub2"}"#)
            #expect(renamed["result"] == .bool(true))
            #expect(provider.renamed.first?.name == "Sub2")

            let last = try await call(makeService(), method: "scene.remove", params: #"{"sceneId": 1}"#)
            #expect(errorObject(of: last)?.dataCode == "scene_not_removable")
        }
    }

    @Test
    func sceneLightingFollowsTheRenderingFeature() async throws {
        let originalFeatures = RenderingFeature.supported
        defer {
            RenderingFeature.supported = originalFeatures
        }
        let provider = MockSceneProvider()
        try await replacing(\.provider, of: SceneControl.self, with: provider) {
            RenderingFeature.supported.remove(.sceneLighting)
            let unsupported = try await call(makeService(), method: "scene.getLighting")
            #expect(errorObject(of: unsupported)?.dataCode == "unsupported_operation")

            RenderingFeature.supported.insert(.sceneLighting)
            let params = ##"{"lighting": {"azimuth": 30, "elevation": 45, "shadow": 0.5, "shadowColor": "#102030"}}"##
            let set = try await call(makeService(), method: "scene.setLighting", params: params)
            #expect(set["result"] == .bool(true))
            #expect(provider.lighting?.azimuth == 30)
            #expect(provider.lighting?.rim == nil)

            let invalid = ##"{"lighting": {"azimuth": 0, "elevation": 0, "shadow": 2, "shadowColor": "#000000"}}"##
            let failure = try await call(makeService(), method: "scene.setLighting", params: invalid)
            #expect(failure["error"] != nil)
        }
    }

    @Test
    func sceneLightingCarriesTheLightColorAndShadows() async throws {
        let originalFeatures = RenderingFeature.supported
        defer {
            RenderingFeature.supported = originalFeatures
        }
        RenderingFeature.supported.insert(.sceneLighting)
        let provider = MockSceneProvider()
        try await replacing(\.provider, of: SceneControl.self, with: provider) {
            let params = ##"{"lighting": {"azimuth": 30, "elevation": 45, "shadow": 0.5, "shadowColor": "#102030", "color": "#FFEECC", "intensity": 1.5, "castsShadows": true, "showsGroundShadow": true, "floorReflection": 0.5}}"##
            let set = try await call(makeService(), method: "scene.setLighting", params: params)
            #expect(set["result"] == .bool(true))
            let lighting = try #require(provider.lighting)
            #expect(lighting.intensity == 1.5)
            #expect(lighting.castsShadows && lighting.showsGroundShadow)
            #expect(lighting.floorReflection == 0.5)

            let negative = ##"{"lighting": {"azimuth": 0, "elevation": 0, "shadow": 0, "shadowColor": "#000000", "intensity": -1}}"##
            #expect(try await call(makeService(), method: "scene.setLighting", params: negative)["error"] != nil)
        }
    }

    // MARK: - Canvas

    @Test
    func canvasBackgroundColorRoundTripsAsHex() async throws {
        let original = UserDefaults.standard.value(for: .backgroundColor)
        defer {
            UserDefaults.standard.set(original, for: .backgroundColor)
        }
        let uniState = UniState()

        let set = try await call(makeService(uniState: uniState), method: "canvas.setBackgroundColor", params: ##"{"color": "#00FF0080"}"##)
        #expect(set["result"] == .bool(true))
        let get = try await call(makeService(uniState: uniState), method: "canvas.getBackgroundColor")
        #expect(get["result"] == .string("#00FF0080"))

        let opaque = try await call(makeService(uniState: uniState), method: "canvas.setBackgroundColor", params: ##"{"color": "#123456"}"##)
        #expect(opaque["result"] == .bool(true))
        #expect(try await call(makeService(uniState: uniState), method: "canvas.getBackgroundColor")["result"] == .string("#123456FF"))

        let invalid = try await call(makeService(uniState: uniState), method: "canvas.setBackgroundColor", params: #"{"color": "green"}"#)
        expectError(invalid, code: -32602)
    }

    // MARK: - Frame capture

    @Test
    func frameCaptureNeedsTheUsersPermission() async throws {
        let original = UserDefaults.standard.value(for: .integrationExternalControlFrameCapture)
        defer {
            UserDefaults.standard.set(original, for: .integrationExternalControlFrameCapture)
        }
        UserDefaults.standard.set(false, for: .integrationExternalControlFrameCapture)

        let response = try await call(makeService(), method: "frame.capture")

        #expect(errorObject(of: response)?.dataCode == "frame_capture_disabled")
    }

    // MARK: - Objects

    @Test
    func objectListReportsPlacementsAsFractions() async throws {
        try await replacing(\.provider, of: SceneObjectControl.self, with: MockSceneObjectProvider()) {
            let response = try await call(makeService(), method: "object.list")
            #expect(response["result"] == .array([
                .object(["id": .int(Int(SceneObject.avatarID)), "type": .string("avatar"), "name": .string(""), "isHidden": .bool(false), "isLocked": .bool(false)]),
                .object([
                    "id": .int(1), "type": .string("text"), "name": .string("Title"), "isHidden": .bool(true), "isLocked": .bool(false),
                    "placement": .object(["x": .number(0.1), "y": .number(-0.2), "width": .number(0.5), "height": .number(0.25)]),
                ]),
            ]))
        }
    }

    @Test
    func objectUpdatePassesChangesAndMapsErrors() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let success = try await call(makeService(), method: "object.update", params: #"{"objectId": 1, "isHidden": false, "placement": {"x": 0.25}}"#)
            #expect(success["result"] == .bool(true))
            #expect(provider.changes.first?.change.isHidden == false)
            #expect(provider.changes.first?.change.placement?.x == 0.25)
            #expect(provider.changes.first?.change.placement?.width == nil)

            let missing = try await call(makeService(), method: "object.update", params: #"{"objectId": 99, "isHidden": true}"#)
            #expect(errorObject(of: missing)?.dataCode == "object_not_found")

            let locked = try await call(makeService(), method: "object.update", params: #"{"objectId": 98, "name": "Renamed"}"#)
            #expect(errorObject(of: locked)?.dataCode == "object_locked")

            let hiddenWhileLocked = try await call(makeService(), method: "object.update", params: #"{"objectId": 98, "isHidden": true}"#)
            #expect(hiddenWhileLocked["result"] == .bool(true))
            #expect(provider.changes.last?.id == 98)
            #expect(provider.changes.last?.change.isHidden == true)
            #expect(provider.fades.isEmpty)

            let invalid = try await call(makeService(), method: "object.update", params: #"{"objectId": 1, "placement": {"width": -1}}"#)
            expectError(invalid, code: -32602)
        }
    }

    @Test
    func aDurationAnimatesThePlacementAndLeavesTheRestImmediate() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let params = #"{"objectId": 1, "name": "Moved", "isLocked": true, "placement": {"x": 0.25}, "duration": 1.5, "easing": "easeOut"}"#
            let response = try await call(makeService(), method: "object.update", params: params)

            #expect(response["result"] == .bool(true))
            let animation = try #require(provider.animations.first)
            #expect(animation.placement.x == 0.25)
            #expect(animation.animation.duration == 1.5)
            #expect(animation.animation.easing == .easeOut)
            #expect(provider.changes.first?.change.name == "Moved")
            #expect(provider.changes.first?.change.placement == nil)
            // The lock comes after the move, since a locked object rejects it
            #expect(provider.changes.last?.change.isLocked == true)
        }
    }

    @Test
    func aDurationFadesTheVisibility() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            _ = try await call(makeService(), method: "object.update", params: #"{"objectId": 1, "isHidden": true, "placement": {"x": 0}, "duration": 0.5}"#)

            #expect(provider.fades.first?.isHidden == true)
            #expect(provider.fades.first?.animation.duration == 0.5)
            #expect(provider.animations.count == 1)
            #expect(provider.changes.isEmpty)
        }
    }

    @Test
    func subtitlePlacementAnimatesWithADuration() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            _ = try await call(makeService(), method: "subtitle.setStyle", params: #"{"placement": {"bottomY": -0.2}, "duration": 1}"#)

            #expect(provider.animatedSubtitleStyles.first?.style.bottomY == -0.2)
            #expect(provider.subtitleStyle.bottomY == -0.47)
        }
    }

    @Test
    func subtitleStyleAloneDoesNotAnimate() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            _ = try await call(makeService(), method: "subtitle.setStyle", params: #"{"style": {"fontSize": 64}, "duration": 1}"#)

            #expect(provider.animatedSubtitleStyles.isEmpty)
            #expect(provider.subtitleStyle.configuration.fontSize == 64)
        }
    }

    @Test
    func withoutADurationThePlacementIsImmediate() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            for params in [#"{"objectId": 1, "placement": {"x": 0.25}}"#, #"{"objectId": 1, "placement": {"x": 0.25}, "duration": 0}"#] {
                _ = try await call(makeService(), method: "object.update", params: params)
            }

            #expect(provider.animations.isEmpty)
            #expect(provider.changes.map(\.change.placement?.x) == [0.25, 0.25])
        }
    }

    @Test
    func animationsDefaultToEaseInOut() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            _ = try await call(makeService(), method: "object.update", params: #"{"objectId": 1, "placement": {"x": 0}, "duration": 1}"#)

            #expect(provider.animations.first?.animation.easing == .easeInOut)
        }
    }

    @Test
    func lockedObjectsRejectMovesButFade() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let move = try await call(makeService(), method: "object.update", params: #"{"objectId": 98, "placement": {"x": 0}, "duration": 1}"#)
            #expect(errorObject(of: move)?.dataCode == "object_locked")

            let fade = try await call(makeService(), method: "object.update", params: #"{"objectId": 98, "isHidden": true, "duration": 1}"#)
            #expect(fade["result"] == .bool(true))
            #expect(provider.fades.first?.id == 98)
        }
    }

    @Test
    func objectsTheAppKeepsAreNotDuplicatedOrRemoved() async throws {
        try await replacing(\.provider, of: SceneObjectControl.self, with: MockSceneObjectProvider()) {
            let avatarID = Int(SceneObject.avatarID)
            let duplicate = try await call(makeService(), method: "object.duplicate", params: #"{"objectId": \#(avatarID)}"#)
            #expect(errorObject(of: duplicate)?.dataCode == "object_not_duplicable")

            let remove = try await call(makeService(), method: "object.remove", params: #"{"objectId": \#(avatarID)}"#)
            #expect(errorObject(of: remove)?.dataCode == "object_not_removable")
        }
    }

    // MARK: - Text

    @Test
    func textAddLayersStyleOverPresetOverDefault() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let response = try await call(makeService(), method: "text.add", params: ##"{"text": "Hi", "preset": "bold", "style": {"color": "#FF0000"}, "name": "Greeting", "placement": {"x": 0.1}}"##)
            #expect(response["result"] == .object(["objectId": .int(5)]))

            let added = try #require(provider.addedTexts.first)
            #expect(added.text == "Hi")
            #expect(added.fontName == "Preset")
            #expect(added.fontSize == 100)
            #expect(added.fill == .solid(.init(red: 1, green: 0, blue: 0)))
            #expect(provider.changes.first?.id == 5)
            #expect(provider.changes.first?.change.name == "Greeting")
            #expect(provider.changes.first?.change.placement?.x == 0.1)
        }
    }

    @Test
    func textAddRejectsUnknownFontsAndPresets() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            for params in [#"{"text": "Hi", "style": {"fontName": "Missing"}}"#, #"{"text": "Hi", "preset": "missing"}"#] {
                let failure = try await call(makeService(), method: "text.add", params: params)
                expectError(failure, code: -32602)
            }
            #expect(provider.addedTexts.isEmpty)
        }
    }

    @Test
    func textUpdateKeepsWhatIsNotMentioned() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            _ = try await call(makeService(), method: "text.update", params: #"{"objectId": 1, "style": {"fontName": "Chosen"}}"#)

            let updated = try #require(provider.updatedTexts.first)
            #expect(updated.text == "Hello")
            #expect(updated.fontName == "Chosen")
            #expect(updated.fontSize == 100)
        }
    }

    @Test
    func textMethodsRejectOtherObjects() async throws {
        try await replacing(\.provider, of: SceneObjectControl.self, with: MockSceneObjectProvider()) {
            let response = try await call(makeService(), method: "text.get", params: #"{"objectId": \#(Int(SceneObject.avatarID))}"#)
            #expect(errorObject(of: response)?.dataCode == "object_type_mismatch")
        }
    }

    @Test
    func subtitleStyleKeepsWhatIsNotMentioned() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            _ = try await call(makeService(), method: "subtitle.setStyle", params: #"{"style": {"fontSize": 64}, "placement": {"bottomY": -0.3}}"#)

            #expect(provider.subtitleStyle.configuration.fontName == "Base")
            #expect(provider.subtitleStyle.configuration.fontSize == 64)
            #expect(provider.subtitleStyle.bottomY == -0.3)
            #expect(provider.subtitleStyle.size == 1)
        }
    }

    // MARK: - Motions

    private func registeringMotions<Result>(failingWith failure: (any Error)? = nil, during body: () async throws -> Result) async rethrows -> Result {
        let backend = RecordingAvatarBackend()
        backend.failure = failure
        return try await backend.attached(during: body)
    }

    /// Begins an import and sends the file over the connection, as a client does before committing it
    private func beginUpload(_ kind: String, filename: String, contents: String) async throws -> (service: VCamAPIService, importId: String) {
        let importManager = makeImportManager()
        let connectionID = UUID()
        let service = makeService(connectionID: connectionID, importManager: importManager)
        let begin = try await call(service, method: "\(kind).import.begin", params: #"{"filename": "\#(filename)"}"#)
        let importId = try string(resultObject(of: begin)["importId"], in: begin)
        importManager.staging.receiveFrame(Data(importId.utf8) + Data(contents.utf8), connectionID: connectionID)
        return (service, importId)
    }

    @Test
    func anImportedMotionJoinsTheListAndCanBeRemoved() async throws {
        try await replacing(\.durationProvider, of: MotionControl.self, with: { _ in 2.5 }) {
            let (service, importId) = try await beginUpload("motion", filename: "clip.vrma", contents: "vrma")
            let response = try await registeringMotions {
                try await call(service, method: "motion.import.commit", params: #"{"importId": "\#(importId)", "name": "Wave"}"#)
            }

            let result = try resultObject(of: response)
            let motionId = try string(result["motionId"], in: response)
            #expect(result["duration"] == .number(2.5))

            let list = try await call(service, method: "motion.list")
            let motions = try resultArray(of: list)
            #expect(motions.contains { motion in
                guard case .object(let fields) = motion else { return false }
                return fields["id"] == .string(motionId) && fields["name"] == .string("Wave") && fields["duration"] == .number(2.5)
            })

            let removed = try await call(service, method: "motion.remove", params: #"{"motionId": "\#(motionId)"}"#)
            #expect(removed["result"] == .bool(true))
            let again = try await call(service, method: "motion.remove", params: #"{"motionId": "\#(motionId)"}"#)
            #expect(errorObject(of: again)?.dataCode == "motion_not_found")
        }
    }

    @Test
    func aMotionTheRendererRejectsIsInvalid() async throws {
        let (service, importId) = try await beginUpload("motion", filename: "clip.vrma", contents: "vrma")

        let response = try await registeringMotions(failingWith: VrmaMotionError.unknown) {
            try await call(service, method: "motion.import.commit", params: #"{"importId": "\#(importId)"}"#)
        }

        #expect(errorObject(of: response)?.dataCode == "invalid_motion")
    }

    @Test(arguments: ["motion", "image", "video"])
    func importsRefuseOtherFileTypes(kind: String) async throws {
        try await replacing(\.provider, of: SceneObjectControl.self, with: MockSceneObjectProvider()) {
            let service = makeService(importManager: makeImportManager())
            let response = try await call(service, method: "\(kind).import.begin", params: #"{"filename": "script.sh"}"#)
            #expect(errorObject(of: response)?.dataCode == "import_failed")
        }
    }

#if FEATURE_3
    @Test
    func avatarImportRefusesOtherFileTypes() async throws {
        let response = try await call(makeService(), method: "avatar.import.begin", params: #"{"filename": "not-a-vrm.txt"}"#)

        #expect(errorObject(of: response)?.code == 1007)
    }
#endif

    @Test
    func avatarImportCommitRefusesUnknownImports() async throws {
        let response = try await call(makeService(), method: "avatar.import.commit", params: #"{"importId": "\#(UUID())"}"#)

        let error = errorObject(of: response)
        #expect(error?.code == 1005)
        #expect(error?.dataCode == "import_not_found")
    }

    @Test
    func builtInMotionsCannotBeRemoved() async throws {
        let response = try await call(makeService(), method: "motion.remove", params: #"{"motionId": "builtin:hi"}"#)

        #expect(errorObject(of: response)?.dataCode == "unsupported_operation")
    }

    @Test
    func waitingForAMotionRespondsWhenItStops() async throws {
        let uniState = UniState()
        let service = makeService(uniState: uniState)
        let playing = Task { @MainActor in
            try await call(service, method: "motion.play", params: #"{"motionId": "builtin:hi", "wait": true, "loop": false}"#)
        }
        try await Task.sleep(for: .milliseconds(60))
        uniState.isMotionPlaying = ["builtin:hi": true]
        try await Task.sleep(for: .milliseconds(60))
        uniState.isMotionPlaying = ["builtin:hi": false]

        let response = try await playing.value

        #expect(response["result"] == .bool(true))
    }

    @Test
    func waitingForALoopRespondsAtOnce() async throws {
        let start = ContinuousClock.now

        let response = try await call(makeService(), method: "motion.play", params: #"{"motionId": "builtin:hi", "wait": true, "loop": true}"#)

        #expect(response["result"] == .bool(true))
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    // MARK: - Images

    private func makeImportManager() -> AvatarImportManager {
        AvatarImportManager(staging: UploadStaging(
            stagingDirectory: FileManager.default.temporaryDirectory
                .appending(path: "VCamAPIServiceTests")
                .appending(path: UUID().uuidString)
        ))
    }

    @Test
    func imageImportHandsTheUploadedFileToTheProvider() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let (service, importId) = try await beginUpload("image", filename: "photo.PNG", contents: "image")

            let commit = try await call(service, method: "image.import.commit", params: #"{"importId": "\#(importId)"}"#)

            #expect(commit["result"] == .object(["objectId": .int(6)]))
            #expect(provider.addedImageWasReadable == true)
            let cancel = try await call(service, method: "image.import.cancel", params: #"{"importId": "\#(importId)"}"#)
            #expect(errorObject(of: cancel)?.dataCode == "import_not_found")
        }
    }

    // MARK: - Videos

    @Test
    func videoImportUsesTheDefaultsAndReportsTheLength() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let (service, importId) = try await beginUpload("video", filename: "clip.mp4", contents: "video")

            let commit = try await call(service, method: "video.import.commit", params: #"{"importId": "\#(importId)"}"#)

            #expect(commit["result"] == .object(["objectId": .int(8), "duration": .number(2.5)]))
            #expect(provider.addedVideos.first?.isLooping == true)
            #expect(provider.addedVideos.first?.isMuted == true)
            #expect(provider.addedVideos.first?.fileExtension == "mp4")
            let cancel = try await call(service, method: "video.import.cancel", params: #"{"importId": "\#(importId)"}"#)
            #expect(errorObject(of: cancel)?.dataCode == "import_not_found")
        }
    }

    @Test
    func videoImportPassesItsOptions() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let (service, importId) = try await beginUpload("video", filename: "clip.mp4", contents: "video")

            _ = try await call(service, method: "video.import.commit", params: #"{"importId": "\#(importId)", "name": "Clip", "isLooping": false, "isMuted": false}"#)

            #expect(provider.addedVideos.first?.isLooping == false)
            #expect(provider.addedVideos.first?.isMuted == false)
            #expect(provider.changes.first?.change.name == "Clip")
        }
    }

    @Test
    func videoImportRefusesWhatCannotBePlayed() async throws {
        let provider = MockSceneObjectProvider()
        provider.acceptsVideos = false
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let (service, importId) = try await beginUpload("video", filename: "clip.mp4", contents: "video")

            let response = try await call(service, method: "video.import.commit", params: #"{"importId": "\#(importId)"}"#)

            #expect(errorObject(of: response)?.dataCode == "invalid_video")
        }
    }

    @Test
    func videoUpdatePassesOnlyWhatWasGivenAndReturnsTheState() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let response = try await call(makeService(), method: "video.update", params: #"{"objectId": 8, "isPlaying": false, "time": 1.5}"#)

            #expect(provider.videoChanges.first?.id == 8)
            #expect(provider.videoChanges.first?.change == .init(isPlaying: false, time: 1.5))
            let state = try resultObject(of: response)
            #expect(state["duration"] == .number(2.5))
        }
    }

    @Test
    func videoGetRefusesOtherObjects() async throws {
        let provider = MockSceneObjectProvider()
        provider.videoError = .typeMismatch
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let response = try await call(makeService(), method: "video.get", params: #"{"objectId": 1}"#)
            #expect(errorObject(of: response)?.dataCode == "object_type_mismatch")
        }
    }

    // MARK: - Web

    @Test
    func webAddUsesTheDefaultsAndOnlyTakesWebURLs() async throws {
        let provider = MockSceneObjectProvider()
        try await replacing(\.provider, of: SceneObjectControl.self, with: provider) {
            let added = try await call(makeService(), method: "web.add", params: #"{"url": "https://example.com/chat"}"#)
            #expect(added["result"] == .object(["objectId": .int(7)]))
            #expect(provider.addedWebs.first?.size == CGSize(width: 800, height: 600))
            #expect(provider.addedWebs.first?.fps == 6)

            for params in [#"{"url": "file:///etc/hosts"}"#, #"{"url": "https://example.com", "fps": 0}"#, #"{"url": "https://example.com", "width": 0}"#] {
                let failure = try await call(makeService(), method: "web.add", params: params)
                expectError(failure, code: -32602)
            }
            #expect(provider.addedWebs.count == 1)
        }
    }

    @Test
    func sceneListReturnsTheScenesLoadAccepts() async throws {
        try await replacing(\.provider, of: SceneControl.self, with: MockSceneProvider()) {
            let response = try await call(makeService(), method: "scene.list")
            #expect(response["result"] == .array([
                .object(["id": .int(1), "name": .string("Main")]),
                .object(["id": .int(2), "name": .string("Sub")]),
            ]))
        }
    }

    @Test
    func sceneLoadDelegatesToProvider() async throws {
        let provider = MockSceneProvider()
        try await replacing(\.provider, of: SceneControl.self, with: provider) {
            let success = try await call(makeService(), method: "scene.load", params: #"{"sceneId": 2}"#)
            #expect(success["result"] == .bool(true))
            #expect(provider.loadedSceneIds == [2])

            let failure = try await call(makeService(), method: "scene.load", params: #"{"sceneId": 99}"#)
            #expect(errorObject(of: failure)?.code == 1004)
            #expect(provider.loadedSceneIds == [2])
        }
    }

    @Test
    func subtitleSetAndClearDriveTheSharedState() async throws {
        let uniState = UniState()
        let service = makeService(uniState: uniState)

        let set = try await call(service, method: "subtitle.set", params: #"{"text": "Hello"}"#)
        #expect(set["result"] == .bool(true))
        #expect(uniState.subtitle == "Hello")

        let cleared = try await call(service, method: "subtitle.clear")
        #expect(cleared["result"] == .bool(true))
        #expect(uniState.subtitle.isEmpty)
    }

    // MARK: - Pose

    @Test
    func poseMethodsAreUnsupportedWithoutAnEditor() async throws {
        try await replacing(\.provider, of: PoseControl.self, with: nil) {
            let response = try await call(makeService(), method: "pose.open")
            let error = errorObject(of: response)
            #expect(error?.code == 1008)
            #expect(error?.dataCode == "unsupported_operation")

            let info = try await call(makeService(), method: "app.getInfo")
            #expect(try !capabilities(of: info).contains(.string("poseEditor")))
        }
    }

    @Test
    func poseOpenLoadsTheEditorAndListsBones() async throws {
        let editor = MockPoseEditor()
        try await replacing(\.provider, of: PoseControl.self, with: editor) {
            let info = try await call(makeService(), method: "app.getInfo")
            #expect(try capabilities(of: info).contains(.string("poseEditor")))

            let response = try await call(makeService(), method: "pose.open")
            #expect(response["result"] == .object([
                "bones": .array([.string("hips"), .string("leftUpperArm"), .string("leftHand")]),
                "movableBones": .array([.string("hips"), .string("leftHand")]),
                "expressions": .array([.string("happy"), .string("Wink")]),
            ]))
            #expect(editor.isOpen)
        }
    }

    @Test
    func poseMethodsRequireAnOpenEditor() async throws {
        let editor = MockPoseEditor()
        try await replacing(\.provider, of: PoseControl.self, with: editor) {
            for method in ["pose.get", "pose.reset", "pose.expressions.get", "pose.expressions.reset", "pose.apply", "pose.export"] {
                let response = try await call(makeService(), method: method)
                let error = errorObject(of: response)
                #expect(error?.code == 1009, "\(method)")
                #expect(error?.dataCode == "pose_editor_not_open", "\(method)")
            }
            let response = try await call(makeService(), method: "pose.set", params: #"{"joints": []}"#)
            #expect(errorObject(of: response)?.code == 1009)
        }
    }

    @Test
    func poseSetAndGetRoundTripThroughTheEditor() async throws {
        let editor = MockPoseEditor()
        editor.isOpen = true
        try await replacing(\.provider, of: PoseControl.self, with: editor) {
            let set = try await call(
                makeService(), method: "pose.set",
                params: #"{"joints": [{"name": "leftUpperArm", "rotation": [0, 0, -60]}, {"name": "hips", "rotation": [0, 10, 0], "position": [0, 0.5, 0]}]}"#)
            #expect(set["result"] == .bool(true))
            #expect(editor.pose["leftUpperArm"]?.rotation == SIMD3(0, 0, -60))
            #expect(editor.pose["hips"]?.position == SIMD3(0, 0.5, 0))

            let get = try await call(makeService(), method: "pose.get")
            let joints = try resultArray(of: get)
            #expect(joints.count == 2)
            // Whole numbers decode as ints, so compare through the typed model
            let decoded = try JSONDecoder().decode([JointPose].self, from: JSONEncoder().encode(joints))
            #expect(decoded.contains(JointPose(name: "leftUpperArm", rotation: [0, 0, -60])))
            // Values pass through Float, so use numbers that Double represents exactly
            #expect(decoded.contains(JointPose(effector: [0, 1, 0], name: "hips", position: [0, 0.5, 0], rotation: [0, 10, 0])))

            let unknown = try await call(
                makeService(), method: "pose.set", params: #"{"joints": [{"name": "tail", "rotation": [0, 0, 0]}]}"#)
            let error = errorObject(of: unknown)
            #expect(error?.code == 1010)
            #expect(error?.dataCode == "bone_not_found")

            let malformed = try await call(
                makeService(), method: "pose.set", params: #"{"joints": [{"name": "hips", "rotation": [0, 0]}]}"#)
            expectError(malformed, code: -32602)
        }
    }

    @Test
    func poseMoveSolvesThroughTheEditorAndReturnsThePose() async throws {
        let editor = MockPoseEditor()
        try await replacing(\.provider, of: PoseControl.self, with: editor) {
            let open = try await call(makeService(), method: "pose.open")
            let rig = try resultObject(of: open)
            #expect(rig["movableBones"] == .array([.string("hips"), .string("leftHand")]))

            let moved = try await call(
                makeService(), method: "pose.move",
                params: #"{"joints": [{"name": "leftHand", "position": [0.25, 1.5, 0.125]}], "plantFeet": false}"#)
            #expect(editor.effectors["leftHand"] == SIMD3(0.25, 1.5, 0.125))
            #expect(editor.movedWithPlantedFeet == false)
            let joints = try resultArray(of: moved)
            let decoded = try JSONDecoder().decode([JointPose].self, from: JSONEncoder().encode(joints))
            #expect(decoded.contains(JointPose(effector: [0.25, 1.5, 0.125], name: "leftHand", rotation: [0, 0, 45])))

            _ = try await call(makeService(), method: "pose.move", params: #"{"joints": [{"name": "hips", "position": [0, 0.75, 0]}]}"#)
            #expect(editor.movedWithPlantedFeet == true)

            let notMovable = try await call(
                makeService(), method: "pose.move", params: #"{"joints": [{"name": "leftUpperArm", "position": [0, 1, 0]}]}"#)
            #expect(errorObject(of: notMovable)?.dataCode == "bone_not_movable")
            #expect(errorObject(of: notMovable)?.code == 1011)
            let unknown = try await call(
                makeService(), method: "pose.move", params: #"{"joints": [{"name": "tail", "position": [0, 1, 0]}]}"#)
            #expect(errorObject(of: unknown)?.dataCode == "bone_not_found")
            let malformed = try await call(
                makeService(), method: "pose.move", params: #"{"joints": [{"name": "leftHand", "position": [0, 1]}]}"#)
            expectError(malformed, code: -32602)
        }
    }

    @Test
    func poseExpressionsRoundTripThroughTheEditor() async throws {
        let editor = MockPoseEditor()
        editor.isOpen = true
        try await replacing(\.provider, of: PoseControl.self, with: editor) {
            let set = try await call(
                makeService(), method: "pose.expressions.set",
                params: #"{"expressions": [{"name": "happy", "weight": 0.5}, {"name": "Wink", "weight": 1}]}"#)
            #expect(set["result"] == .bool(true))
            #expect(editor.expressions == ["happy": 0.5, "Wink": 1])

            let get = try await call(makeService(), method: "pose.expressions.get")
            let weights = try resultArray(of: get)
            let decoded = try JSONDecoder().decode([ExpressionWeight].self, from: JSONEncoder().encode(weights))
            #expect(decoded == [ExpressionWeight(name: "happy", weight: 0.5), ExpressionWeight(name: "Wink", weight: 1)])

            let reset = try await call(makeService(), method: "pose.expressions.reset", params: #"{"names": ["happy"]}"#)
            #expect(reset["result"] == .bool(true))
            #expect(editor.expressions == ["Wink": 1])

            let unknown = try await call(
                makeService(), method: "pose.expressions.set", params: #"{"expressions": [{"name": "grin", "weight": 1}]}"#)
            let error = errorObject(of: unknown)
            #expect(error?.code == 1003)
            #expect(error?.dataCode == "expression_not_found")

            let outOfRange = try await call(
                makeService(), method: "pose.expressions.set", params: #"{"expressions": [{"name": "happy", "weight": 2}]}"#)
            expectError(outOfRange, code: -32602)
        }
    }

    @Test
    func poseExportAndSaveAsMotionUseTheClipSettings() async throws {
        let editor = MockPoseEditor()
        editor.isOpen = true
        try await replacing(\.provider, of: PoseControl.self, with: editor) {
            let exported = try await call(makeService(), method: "pose.export", params: #"{"name": "peace", "duration": 3}"#)
            #expect(exported["result"] == .object(["vrma": .string(Data("peace@3.0".utf8).base64EncodedString())]))

            let defaulted = try await call(makeService(), method: "pose.export")
            #expect(defaulted["result"] == .object(["vrma": .string(Data("Pose@2.0".utf8).base64EncodedString())]))

            let saved = try await call(makeService(), method: "pose.saveAsMotion", params: #"{"name": "Peace", "loop": true}"#)
            #expect(saved["result"] == .object(["motionId": .string("vrma:Peace")]))
            #expect(editor.savedMotions.first?.isLoop == true)
            #expect(editor.savedMotions.first?.duration == 2)

            let applied = try await call(makeService(), method: "pose.apply")
            #expect(applied["result"] == .bool(true))
            #expect(editor.applyCount == 1)

            let closed = try await call(makeService(), method: "pose.close")
            #expect(closed["result"] == .bool(true))
            #expect(!editor.isOpen)
        }
    }

    private struct ProtocolError: Sendable, CustomTestStringConvertible {
        let name: String
        let body: String
        let code: Int

        var testDescription: String { name }
    }

    @Test(arguments: [
        ProtocolError(name: "Unknown method", body: #"{"jsonrpc":"2.0","id":1,"method":"unknown.method","params":{}}"#, code: -32601),
        ProtocolError(name: "Structurally invalid request", body: #"{"jsonrpc":"2.0","id":1}"#, code: -32600),
        ProtocolError(name: "Malformed JSON", body: #"{"jsonrpc":"2.0","id":1"#, code: -32700),
    ])
    private func protocolErrorsCarryTheirCodes(_ request: ProtocolError) async throws {
        expectError(try await respond(makeService(), to: request.body), code: request.code)
    }
}

@MainActor
private final class MockSceneProvider: SceneControlling {
    var loadedSceneIds: [Int32] = []

    var sceneList: [SceneControl.Scene] {
        [.init(id: 1, name: "Main"), .init(id: 2, name: "Sub")]
    }

    var activeScene: SceneControl.Scene? {
        sceneList.first
    }

    func loadScene(id: Int32) async throws {
        loadedSceneIds.append(id)
    }

    var lighting: VCamScene.Lighting?
    var renamed: [(id: Int32, name: String)] = []
    var removedSceneIds: [Int32] = []

    func createScene(name: String?) async throws -> SceneControl.Scene {
        .init(id: 3, name: name ?? "New")
    }

    func duplicateScene(id: Int32, name: String?) async throws -> SceneControl.Scene {
        guard sceneList.contains(where: { $0.id == id }) else { throw SceneControlError.notFound }
        return .init(id: 4, name: name ?? "Copy")
    }

    func renameScene(id: Int32, name: String) throws {
        guard sceneList.contains(where: { $0.id == id }) else { throw SceneControlError.notFound }
        renamed.append((id, name))
    }

    func moveScene(id: Int32, toIndex index: Int) throws {}

    func removeScene(id: Int32) async throws {
        guard id != 1 else { throw SceneControlError.notRemovable }
        removedSceneIds.append(id)
    }

    func setLighting(_ lighting: VCamScene.Lighting?) throws {
        self.lighting = lighting
    }
}

@MainActor
private final class MockPoseEditor: PoseEditing {
    /// Whether the editor has opened and loaded the avatar. While closed everything
    /// but `open` throws `editorNotOpen`, matching the real editor
    var isOpen = false
    var pose: [String: PoseControl.JointPose] = [:]
    var expressions: [String: Float] = [:]
    var savedMotions: [(name: String, duration: Float, isLoop: Bool)] = []
    var applyCount = 0

    private let bones = ["hips", "leftUpperArm", "leftHand"]
    private let movableBones = ["hips", "leftHand"]
    private let expressionNames = ["happy", "Wink"]
    var effectors: [String: SIMD3<Float>] = ["hips": SIMD3(0, 1, 0), "leftHand": SIMD3(0.6, 1.3, 0)]
    var movedWithPlantedFeet: Bool?

    func open() async throws -> PoseControl.Rig {
        isOpen = true
        return PoseControl.Rig(bones: bones, movableBones: movableBones, expressions: expressionNames)
    }

    func close() {
        isOpen = false
    }

    func currentPose() throws -> [PoseControl.JointPose] {
        try requireOpen()
        return bones.compactMap { bone in
            pose[bone].map { PoseControl.JointPose(bone: bone, rotation: $0.rotation, position: $0.position, effector: effectors[bone]) }
        }
    }

    func movePose(_ targets: [PoseControl.JointTarget], plantsFeet: Bool) throws -> [PoseControl.JointPose] {
        try requireOpen()
        for target in targets {
            guard bones.contains(target.bone) else { throw PoseControlError.boneNotFound(target.bone) }
            guard movableBones.contains(target.bone) else { throw PoseControlError.boneNotMovable(target.bone) }
        }
        movedWithPlantedFeet = plantsFeet
        for target in targets {
            effectors[target.bone] = target.position
            // The solver writes rotations of its own; a fixed value stands in for them
            pose[target.bone] = PoseControl.JointPose(bone: target.bone, rotation: SIMD3(0, 0, 45))
        }
        return try currentPose()
    }

    func setPose(_ joints: [PoseControl.JointPose]) throws {
        try requireOpen()
        for joint in joints {
            guard bones.contains(joint.bone) else { throw PoseControlError.boneNotFound(joint.bone) }
        }
        for joint in joints {
            pose[joint.bone] = joint
        }
    }

    func resetPose(bones: [String]?) throws {
        try requireOpen()
        for bone in bones ?? self.bones {
            guard self.bones.contains(bone) else { throw PoseControlError.boneNotFound(bone) }
            pose[bone] = nil
        }
    }

    func currentExpressions() throws -> [PoseControl.ExpressionWeight] {
        try requireOpen()
        return expressionNames.map { PoseControl.ExpressionWeight(name: $0, weight: expressions[$0] ?? 0) }
    }

    func setExpressions(_ weights: [PoseControl.ExpressionWeight]) throws {
        try requireOpen()
        for weight in weights {
            guard expressionNames.contains(weight.name) else { throw PoseControlError.expressionNotFound(weight.name) }
        }
        for weight in weights {
            expressions[weight.name] = weight.weight
        }
    }

    func resetExpressions(names: [String]?) throws {
        try requireOpen()
        for name in names ?? expressionNames {
            guard expressionNames.contains(name) else { throw PoseControlError.expressionNotFound(name) }
            expressions[name] = nil
        }
    }

    func applyToAvatar() async throws {
        try requireOpen()
        applyCount += 1
    }

    func exportAnimation(name: String, duration: Float) throws -> Data {
        try requireOpen()
        return Data("\(name)@\(duration)".utf8)
    }

    func addToMotions(name: String, duration: Float, isLoop: Bool) async throws -> String {
        try requireOpen()
        savedMotions.append((name, duration, isLoop))
        return "vrma:\(name)"
    }

    private func requireOpen() throws {
        guard isOpen else { throw PoseControlError.editorNotOpen }
    }
}
