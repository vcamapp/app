import Foundation
import VCamBridge
import VCamControl
import VCamData
import VCamEntity
import VCamTrackingCore

/// Implements the public API on top of the Control Layer. The transport
/// layer creates one instance per connection so that event subscriptions
/// stay per-connection.
///
/// Witnesses carry their own `@MainActor` because the `@concurrent` inferred
/// from the requirements overrides the type-level annotation.
@MainActor
package struct VCamAPIService: VCamHandler {
    package let connectionID: UUID

    private let modelManager: ModelManager
    private let motionLibrary: MotionLibrary
    private let uniState: UniState
    private let eventPublisher: EventPublisher
    private let importManager: AvatarImportManager
    private let sceneObjects: SceneObjectAPIHandler
    private let motions: MotionAPIHandler
    private let poses = PoseAPIHandler()

    package init(
        connectionID: UUID,
        modelManager: ModelManager = .shared,
        motionLibrary: MotionLibrary = .shared,
        uniState: UniState = .shared,
        eventPublisher: EventPublisher = .shared,
        importManager: AvatarImportManager = .shared
    ) {
        self.connectionID = connectionID
        self.modelManager = modelManager
        self.motionLibrary = motionLibrary
        self.uniState = uniState
        self.eventPublisher = eventPublisher
        self.importManager = importManager
        sceneObjects = SceneObjectAPIHandler(connectionID: connectionID, staging: importManager.staging)
        motions = MotionAPIHandler(connectionID: connectionID, library: motionLibrary, staging: importManager.staging)
    }

    @MainActor
    package func appGetInfo() async throws -> AppGetInfoResult {
        let variant = AppVariant.current
        let optionalCapabilities: KeyValuePairs<String, Bool> = [
            "vrma": variant.playsImportedMotions,
            "avatarImport": !variant.isModelDirectory,
            "poseEditor": PoseControl.provider != nil,
            "emoji": EmojiControl.presentStamp != nil,
            "sceneObjects": SceneObjectControl.provider != nil,
            "accessory": AccessoryControl.provider != nil,
            "sceneLighting": RenderingFeature.supported.contains(.sceneLighting),
            "frameCapture": UserDefaults.standard.value(for: .integrationExternalControlFrameCapture),
        ]
        return AppGetInfoResult(
            apiVersion: APISpecification.apiVersion,
            appVersion: Bundle.main.version,
            capabilities: ["avatar", "motion", "expression", "scene", "camera", "subtitle", "tracking", "events"]
                + optionalCapabilities.filter(\.value).map(\.key)
        )
    }

    @MainActor
    package func stateGet() async throws -> StateGetResult {
        StateGetResult(
            avatarId: modelManager.lastLoadedModelId,
            expressions: uniState.currentExpressions.map { ExpressionWeight(name: $0.name, weight: $0.weight) },
            playingMotionIds: uniState.playingMotionIds,
            subtitle: uniState.subtitle
        )
    }

    @MainActor
    package func avatarList() async throws -> [Avatar] {
        modelManager.modelItems.map { Avatar(id: $0.id, name: $0.model.localizedName) }
    }

    @MainActor
    package func avatarLoad(avatarId: UUID) async throws -> Bool {
        guard let item = modelManager.modelItems.find(byId: avatarId), item.status == .valid else {
            throw VCamError.avatarNotFound(data: .errorCode("avatar_not_found"))
        }
        do {
            try await AvatarControl.loadAndWait(item, modelManager: modelManager)
        } catch is ModelLoadError, ModelManagerError.invalidModelFile {
            throw VCamError.avatarLoadFailed(data: .errorCode("avatar_load_failed"))
        }
        return true
    }

    @MainActor
    package func avatarImportBegin(filename: String) async throws -> AvatarImportBeginResult {
        // An upload carries a single file, which a model that is a directory doesn't fit in
        guard !AppVariant.current.isModelDirectory else {
            throw VCamError.unsupportedOperation(data: .errorCode("unsupported_operation"))
        }
        return AvatarImportBeginResult(importId: try UploadErrorMapping.begin {
            try importManager.begin(filename: filename, connectionID: connectionID)
        })
    }

    @MainActor
    package func avatarImportCommit(importId: UUID, load: Bool?) async throws -> AvatarImportCommitResult {
        try await UploadErrorMapping.commit(invalidContent: .invalidVrm(data: .errorCode("invalid_vrm"))) {
            let avatarId = try await importManager.commit(
                importId: importId,
                connectionID: connectionID,
                load: load ?? false,
                modelManager: modelManager
            )
            return AvatarImportCommitResult(avatarId: avatarId)
        }
    }

    @MainActor
    package func avatarImportCancel(importId: UUID) async throws -> Bool {
        try UploadErrorMapping.cancel {
            try importManager.cancel(importId: importId, connectionID: connectionID)
        }
        return true
    }

    @MainActor
    package func expressionList() async throws -> [Expression] {
        uniState.expressions.map { Expression(name: $0.name) }
    }

    @MainActor
    package func expressionSet(expressions: [ExpressionWeight], duration: Double?, easing: AnimationEasing?) async throws -> Bool {
        var applied: [AppliedExpression] = []
        for expression in expressions {
            // The list's own spelling: names reach the renderer byte for byte, while Swift compares them by canonical equivalence
            guard let known = uniState.expressions.first(where: { $0.name == expression.name }) else {
                throw VCamError.expressionNotFound(data: .errorCode("expression_not_found"))
            }
            let weight = try APIParameter.fraction(expression.weight, of: "weight")
            guard !applied.contains(where: { $0.name == known.name }) else {
                throw APIParameter.invalid("expressions", "expected each name once")
            }
            applied.append(AppliedExpression(name: known.name, weight: weight))
        }
        let animation = try AnimationMapping.animation(duration: duration, easing: easing)
        await ExpressionControl.apply(applied, animation: animation, state: uniState)
        return true
    }

    @MainActor
    package func gazeSet(mode: GazeSetMode, yaw: Double?, pitch: Double?, movesHead: Bool?) async throws -> Bool {
        let target: GazeTarget
        switch mode {
        case .auto:
            target = .auto
        case .camera:
            target = .camera
        case .direction:
            let yaw = try APIParameter.ranged(yaw ?? 0, in: -90...90, of: "yaw", "expected degrees from -90 to 90")
            let pitch = try APIParameter.ranged(pitch ?? 0, in: -45...45, of: "pitch", "expected degrees from -45 to 45")
            target = .direction(yaw: Float(yaw), pitch: Float(pitch))
        }
        GazeControl.look(at: target, movesHead: movesHead ?? true)
        return true
    }

    @MainActor
    package func motionList() async throws -> [Motion] {
        await motions.list()
    }

    @MainActor
    package func motionPlay(motionId: String, loop: Bool?, wait: Bool?) async throws -> Bool {
        guard motionLibrary.allMotions.contains(where: { $0.id == motionId }) else {
            throw VCamError.motionNotFound(data: .errorCode("motion_not_found"))
        }
        let isLoop = loop ?? motionLibrary.isLoopEnabled(for: motionId, trigger: .api)
        MotionControl.play(id: motionId, isLoop: isLoop)
        let isPose = motionLibrary.record(for: motionId)?.isPose ?? false
        if wait == true, !isLoop, !isPose {
            await MotionControl.waitUntilStopped(id: motionId, state: uniState)
        }
        return true
    }

    @MainActor
    package func motionImportBegin(filename: String) async throws -> MotionImportBeginResult {
        MotionImportBeginResult(importId: try motions.beginImport(filename: filename))
    }

    @MainActor
    package func motionImportCommit(importId: UUID, name: String?, loop: Bool?, isPose: Bool?) async throws -> MotionImportCommitResult {
        try await motions.commitImport(importId: importId, name: name, loop: loop, isPose: isPose)
    }

    @MainActor
    package func motionImportCancel(importId: UUID) async throws -> Bool {
        try motions.cancelImport(importId: importId)
        return true
    }

    @MainActor
    package func motionRemove(motionId: String) async throws -> Bool {
        try motions.remove(motionId: motionId)
        return true
    }

    @MainActor
    package func motionStop(motionId: String?) async throws -> Bool {
        guard let motionId else {
            MotionControl.stopAll(state: uniState)
            return true
        }
        guard motionLibrary.allMotions.contains(where: { $0.id == motionId }) else {
            throw VCamError.motionNotFound(data: .errorCode("motion_not_found"))
        }
        MotionControl.stop(id: motionId)
        return true
    }

    @MainActor
    package func accessoryList() async throws -> [Accessory] {
        try Self.accessoryProvider().accessories.map { Accessory(id: $0.id, isWorn: $0.isWorn, name: $0.name) }
    }

    @MainActor
    package func accessoryPutOn(accessoryId: String) async throws -> Bool {
        try await Self.performAccessoryOperation(.putOn, id: accessoryId)
        return true
    }

    @MainActor
    package func accessoryTakeOff(accessoryId: String) async throws -> Bool {
        try await Self.performAccessoryOperation(.takeOff, id: accessoryId)
        return true
    }

    private static func accessoryProvider() throws -> any AccessoryControlling {
        try AccessoryControl.provider.orThrow(VCamError.unsupportedOperation(data: .errorCode("unsupported_operation")))
    }

    private static func performAccessoryOperation(_ operation: VCamAccessoryActionConfiguration.Operation, id: String) async throws {
        _ = try accessoryProvider()
        do {
            try await AccessoryControl.perform(operation, id: id)
        } catch let error as AccessoryControlError {
            throw switch error {
            case .notFound: VCamError.accessoryNotFound(data: .errorCode("accessory_not_found"))
            case .avatarNotLoaded: VCamError.notReady(data: .errorCode("not_ready"))
            case .notWearable: VCamError.accessoryNotWearable(data: .errorCode("accessory_not_wearable"))
            }
        }
    }

    @MainActor
    package func sceneList() async throws -> [Scene] {
        let provider = try SceneControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        return provider.sceneList.map(Self.scene)
    }

    @MainActor
    package func sceneGet() async throws -> Scene {
        let scene = try (SceneControl.provider?.activeScene).orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        return Self.scene(scene)
    }

    private static func scene(_ scene: SceneControl.Scene) -> Scene {
        Scene(id: Int(scene.id), name: scene.name)
    }

    @MainActor
    package func sceneLoad(sceneId: Int, duration: Double?, easing: AnimationEasing?) async throws -> Bool {
        let animation = try AnimationMapping.animation(duration: duration, easing: easing)
        let provider = try SceneControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        guard let id = Int32(exactly: sceneId), provider.sceneList.contains(where: { $0.id == id }) else {
            throw VCamError.sceneNotFound(data: .errorCode("scene_not_found"))
        }
        try await SceneControl.loadScene(id: id, animation: animation, on: provider)
        return true
    }

    @MainActor
    package func sceneCreate(name: String?) async throws -> Scene {
        try await withSceneProvider { Self.scene(try await $0.createScene(name: name)) }
    }

    @MainActor
    package func sceneDuplicate(sceneId: Int, name: String?) async throws -> Scene {
        let id = try Self.sceneID(sceneId)
        return try await withSceneProvider { Self.scene(try await $0.duplicateScene(id: id, name: name)) }
    }

    @MainActor
    package func sceneRename(sceneId: Int, name: String) async throws -> Bool {
        let id = try Self.sceneID(sceneId)
        try await withSceneProvider { try $0.renameScene(id: id, name: name) }
        return true
    }

    @MainActor
    package func sceneMove(sceneId: Int, index: Int) async throws -> Bool {
        let id = try Self.sceneID(sceneId)
        try await withSceneProvider { try $0.moveScene(id: id, toIndex: index) }
        return true
    }

    @MainActor
    package func sceneRemove(sceneId: Int) async throws -> Bool {
        let id = try Self.sceneID(sceneId)
        try await withSceneProvider { try await $0.removeScene(id: id) }
        return true
    }

    @MainActor
    package func sceneGetLighting() async throws -> SceneGetLightingResult {
        try Self.requireSceneLighting()
        return try await withSceneProvider { provider in
            SceneGetLightingResult(lighting: provider.lighting.map(SceneLightingMapping.apiLighting))
        }
    }

    @MainActor
    package func sceneSetLighting(lighting: SceneLighting?) async throws -> Bool {
        try Self.requireSceneLighting()
        let lighting = try lighting.map(SceneLightingMapping.lighting)
        try await withSceneProvider { try $0.setLighting(lighting) }
        return true
    }

    private static func requireSceneLighting() throws {
        guard RenderingFeature.supported.contains(.sceneLighting) else {
            throw VCamError.unsupportedOperation(data: .errorCode("unsupported_operation"))
        }
    }

    private static func sceneID(_ value: Int) throws -> Int32 {
        guard let id = Int32(exactly: value) else {
            throw VCamError.sceneNotFound(data: .errorCode("scene_not_found"))
        }
        return id
    }

    private func withSceneProvider<Result>(_ body: (any SceneControlling) async throws -> Result) async throws -> Result {
        let provider = try SceneControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        do {
            return try await body(provider)
        } catch SceneControlError.notFound {
            throw VCamError.sceneNotFound(data: .errorCode("scene_not_found"))
        } catch SceneControlError.notRemovable {
            throw VCamError.sceneNotRemovable(data: .errorCode("scene_not_removable"))
        }
    }

    @MainActor
    package func canvasGet() async throws -> CanvasGetResult {
        let size = MainTexture.shared.size
        return CanvasGetResult(height: Int(size.height), width: Int(size.width))
    }

    @MainActor
    package func canvasGetBackgroundColor() async throws -> String {
        CanvasColorMapping.hex(uniState.backgroundColor)
    }

    @MainActor
    package func canvasSetBackgroundColor(color: String) async throws -> Bool {
        uniState.backgroundColor = try CanvasColorMapping.color(color)
        return true
    }

    @MainActor
    package func frameCapture(maxWidth: Int?, format: FrameCaptureFormat?) async throws -> FrameCaptureResult {
        guard UserDefaults.standard.value(for: .integrationExternalControlFrameCapture) else {
            throw VCamError.frameCaptureDisabled(data: .errorCode("frame_capture_disabled"))
        }
        if let maxWidth, maxWidth <= 0 {
            throw APIParameter.invalid("maxWidth", "expected a positive number")
        }
        // A change made just before this call is still on its way to the frame: text, for one,
        // re-rasterizes into a new texture, and is missing from the frames until that is done
        try await Task.sleep(for: Self.frameCaptureSettleDelay)
        let image = try MainTexture.shared.snapshot().orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        return try await FrameCapture.encode(image, maxWidth: maxWidth, format: format ?? .jpeg)
    }

    private static let frameCaptureSettleDelay = Duration.milliseconds(150)

    // MARK: - Objects

    @MainActor
    package func objectList() async throws -> [ObjectInfo] {
        try await sceneObjects.list()
    }

    @MainActor
    package func objectUpdate(objectId: Int, name: String?, isHidden: Bool?, isLocked: Bool?, placement: ObjectPlacementUpdate?, duration: Double?, easing: AnimationEasing?) async throws -> Bool {
        let animation = try AnimationMapping.animation(duration: duration, easing: easing)
        try await sceneObjects.update(objectId: objectId, name: name, isHidden: isHidden, isLocked: isLocked, placement: placement, animation: animation)
        return true
    }

    @MainActor
    package func objectMove(objectId: Int, index: Int) async throws -> Bool {
        try await sceneObjects.move(objectId: objectId, index: index)
        return true
    }

    @MainActor
    package func objectDuplicate(objectId: Int) async throws -> ObjectDuplicateResult {
        ObjectDuplicateResult(objectId: try await sceneObjects.duplicate(objectId: objectId))
    }

    @MainActor
    package func objectRemove(objectId: Int) async throws -> Bool {
        try await sceneObjects.remove(objectId: objectId)
        return true
    }

    @MainActor
    package func textAdd(text: String, name: String?, preset: String?, style: TextStyle?, placement: ObjectPlacementUpdate?) async throws -> TextAddResult {
        TextAddResult(objectId: try await sceneObjects.addText(text: text, name: name, preset: preset, style: style, placement: placement))
    }

    @MainActor
    package func textGet(objectId: Int) async throws -> TextGetResult {
        try await sceneObjects.getText(objectId: objectId)
    }

    @MainActor
    package func textUpdate(objectId: Int, text: String?, preset: String?, style: TextStyle?) async throws -> Bool {
        try await sceneObjects.updateText(objectId: objectId, text: text, preset: preset, style: style)
        return true
    }

    @MainActor
    package func textListPresets() async throws -> [TextPreset] {
        try await sceneObjects.listTextPresets()
    }

    @MainActor
    package func textListFonts() async throws -> [String] {
        try await sceneObjects.listFonts()
    }

    @MainActor
    package func subtitleGetStyle() async throws -> SubtitleGetStyleResult {
        try await sceneObjects.subtitleStyle()
    }

    @MainActor
    package func subtitleSetStyle(preset: String?, style: TextStyle?, placement: SubtitlePlacement?, duration: Double?, easing: AnimationEasing?) async throws -> Bool {
        let animation = try AnimationMapping.animation(duration: duration, easing: easing)
        try await sceneObjects.setSubtitleStyle(preset: preset, style: style, placement: placement, animation: animation)
        return true
    }

    @MainActor
    package func imageImportBegin(filename: String) async throws -> ImageImportBeginResult {
        ImageImportBeginResult(importId: try sceneObjects.beginImport(filename: filename, allowedExtensions: SceneObjectAPIHandler.imageExtensions))
    }

    @MainActor
    package func imageImportCommit(importId: UUID, name: String?, placement: ObjectPlacementUpdate?) async throws -> ImageImportCommitResult {
        ImageImportCommitResult(objectId: try await sceneObjects.commitImageImport(importId: importId, name: name, placement: placement))
    }

    @MainActor
    package func imageImportCancel(importId: UUID) async throws -> Bool {
        try sceneObjects.cancelImport(importId: importId)
        return true
    }

    @MainActor
    package func videoImportBegin(filename: String) async throws -> VideoImportBeginResult {
        VideoImportBeginResult(importId: try sceneObjects.beginImport(filename: filename, allowedExtensions: SceneObjectAPIHandler.videoExtensions))
    }

    @MainActor
    package func videoImportCommit(importId: UUID, name: String?, placement: ObjectPlacementUpdate?, isLooping: Bool?, isMuted: Bool?) async throws -> VideoImportCommitResult {
        try await sceneObjects.commitVideoImport(importId: importId, name: name, placement: placement, isLooping: isLooping, isMuted: isMuted)
    }

    @MainActor
    package func videoImportCancel(importId: UUID) async throws -> Bool {
        try sceneObjects.cancelImport(importId: importId)
        return true
    }

    @MainActor
    package func videoGet(objectId: Int) async throws -> VideoState {
        try await sceneObjects.video(objectId: objectId)
    }

    @MainActor
    package func videoUpdate(objectId: Int, isPlaying: Bool?, time: Double?, isLooping: Bool?, isMuted: Bool?) async throws -> VideoState {
        try await sceneObjects.updateVideo(objectId: objectId, isPlaying: isPlaying, time: time, isLooping: isLooping, isMuted: isMuted)
    }

    @MainActor
    package func webAdd(url: String, name: String?, width: Int?, height: Int?, fps: Int?, placement: ObjectPlacementUpdate?) async throws -> WebAddResult {
        WebAddResult(objectId: try await sceneObjects.addWeb(url: url, name: name, width: width, height: height, fps: fps, placement: placement))
    }

    @MainActor
    package func webUpdate(objectId: Int, url: String?, width: Int?, height: Int?, fps: Int?) async throws -> Bool {
        try await sceneObjects.updateWeb(objectId: objectId, url: url, width: width, height: height, fps: fps)
        return true
    }

    @MainActor
    package func cameraReset() async throws -> Bool {
        await CameraControl.resetCamera(animation: nil)
        return true
    }

    @MainActor
    package func cameraAdjust(panX: Double?, panY: Double?, orbitX: Double?, orbitY: Double?, zoom: Double?, duration: Double?, easing: AnimationEasing?) async throws -> Bool {
        try APIParameter.requireFinite([panX, panY, orbitX, orbitY], of: "camera")
        let zoom = try APIParameter.ranged(zoom ?? 1, in: 0.1...10, of: "zoom", "expected a magnification from 0.1 to 10")
        let animation = try AnimationMapping.animation(duration: duration, easing: easing)
        let adjustment = CameraControl.Adjustment(
            panX: Float(panX ?? 0), panY: Float(panY ?? 0), orbitX: Float(orbitX ?? 0), orbitY: Float(orbitY ?? 0), zoom: Float(zoom)
        )
        await CameraControl.adjust(adjustment, animation: animation)
        return true
    }

    @MainActor
    package func cameraGet() async throws -> CameraView {
        let view = CameraControl.view
        return CameraView(
            position: [view.position.x, view.position.y, view.position.z].map(Double.init),
            rotation: [view.rotation.x, view.rotation.y, view.rotation.z].map(Double.init),
            zoom: Double(view.zoom)
        )
    }

    @MainActor
    package func cameraSet(position: [Double]?, rotation: [Double]?, zoom: Double?, duration: Double?, easing: AnimationEasing?) async throws -> Bool {
        let zoom = try zoom.map { try APIParameter.ranged($0, in: 0.1...10, of: "zoom", "expected a zoom from 0.1 to 10") }
        let animation = try AnimationMapping.animation(duration: duration, easing: easing)
        var view = CameraControl.view
        if let position {
            view.position = try APIParameter.vector(position, of: "position")
        }
        if let rotation {
            view.rotation = try APIParameter.vector(rotation, of: "rotation")
        }
        if let zoom {
            view.zoom = Float(zoom)
        }
        await CameraControl.set(view, animation: animation)
        return true
    }

    @MainActor
    package func subtitleSet(text: String) async throws -> Bool {
        uniState.subtitle = text
        return true
    }

    @MainActor
    package func subtitleClear() async throws -> Bool {
        uniState.subtitle = ""
        return true
    }

    @MainActor
    package func emojiShow(emoji: String) async throws -> Bool {
        guard EmojiControl.presentStamp != nil else {
            throw VCamError.unsupportedOperation(data: .errorCode("unsupported_operation"))
        }
        guard emoji.count == 1, emoji.unicodeScalars.first?.properties.isEmoji == true else {
            throw APIParameter.invalid("emoji", "expected a single emoji")
        }
        try EmojiControl.show(emoji)
        return true
    }

    @MainActor
    package func shortcutList() async throws -> [Shortcut] {
        let provider = try ShortcutControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        return provider.shortcuts.map(Shortcut.init)
    }

    @MainActor
    package func shortcutRun(shortcutId: UUID) async throws -> Bool {
        let provider = try ShortcutControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        guard let shortcut = provider.shortcuts.first(where: { $0.id == shortcutId }) else {
            throw VCamError.shortcutNotFound(data: .errorCode("shortcut_not_found"))
        }
        do {
            try await provider.perform(shortcut)
        } catch ShortcutControlError.alreadyRunning {
            throw VCamError.shortcutRunning(data: .errorCode("shortcut_running"))
        } catch {
            throw VCamError.shortcutFailed(data: .errorCode("shortcut_failed"))
        }
        return true
    }

    @MainActor
    package func recordingGetState() async throws -> RecordingState {
        let provider = try RecordingControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        switch provider.state {
        case .idle:
            return RecordingState(status: .idle)
        case .recording(let startedAt):
            return RecordingState(duration: Date.now.timeIntervalSince(startedAt), status: .recording)
        case .finishing:
            return RecordingState(status: .finishing)
        }
    }

    @MainActor
    package func recordingStart() async throws -> Bool {
        let provider = try RecordingControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        do {
            try await provider.start()
        } catch RecordingControlError.noFolder {
            throw VCamError.recordingFolderNotSet(data: .errorCode("recording_folder_not_set"))
        } catch {
            throw VCamError.recordingFailed(data: .errorCode("recording_failed"))
        }
        return true
    }

    @MainActor
    package func recordingStop() async throws -> Bool {
        let provider = try RecordingControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        await provider.stop()
        return true
    }

    @MainActor
    package func trackingGetState() async throws -> TrackingGetStateResult {
        let provider = try TrackingControl.provider.orThrow(VCamError.notReady(data: .errorCode("not_ready")))
        return TrackingGetStateResult(sources: provider.sources.map {
            TrackingSource(id: $0.id, status: Self.trackingStatus($0.status))
        })
    }

    private static func trackingStatus(_ status: ConnectionStatus) -> TrackingSourceStatus {
        switch status {
        case .disconnected: .disconnected
        case .connecting: .connecting
        case .connected: .connected
        }
    }

    // MARK: - Pose

    @MainActor
    package func poseOpen() async throws -> PoseOpenResult {
        try await poses.open()
    }

    @MainActor
    package func poseGet() async throws -> [JointPose] {
        try await poses.currentPose()
    }

    @MainActor
    package func poseMove(joints: [JointTarget], plantFeet: Bool?) async throws -> [JointPose] {
        try await poses.move(joints: joints, plantFeet: plantFeet)
    }

    @MainActor
    package func poseSet(joints: [JointPose]) async throws -> Bool {
        try await poses.setPose(joints: joints)
        return true
    }

    @MainActor
    package func poseReset(bones: [String]?) async throws -> Bool {
        try await poses.resetPose(bones: bones)
        return true
    }

    @MainActor
    package func poseExpressionsGet() async throws -> [ExpressionWeight] {
        try await poses.currentExpressions()
    }

    @MainActor
    package func poseExpressionsSet(expressions: [ExpressionWeight]) async throws -> Bool {
        try await poses.setExpressions(expressions)
        return true
    }

    @MainActor
    package func poseExpressionsReset(names: [String]?) async throws -> Bool {
        try await poses.resetExpressions(names: names)
        return true
    }

    @MainActor
    package func poseApply() async throws -> Bool {
        try await poses.applyToAvatar()
        return true
    }

    @MainActor
    package func poseExport(name: String?, duration: Double?) async throws -> PoseExportResult {
        try await poses.export(name: name, duration: duration)
    }

    @MainActor
    package func poseSaveAsMotion(name: String, duration: Double?, loop: Bool?) async throws -> PoseSaveAsMotionResult {
        try await poses.saveAsMotion(name: name, duration: duration, loop: loop)
    }

    @MainActor
    package func poseClose() async throws -> Bool {
        poses.close()
        return true
    }

    @MainActor
    package func eventsSubscribe(events: [String]?) async throws -> Bool {
        eventPublisher.subscribe(id: connectionID, events: events)
        return true
    }

    @MainActor
    package func rpcDiscover() async throws -> [String: JSONValue] {
        APISpecification.document
    }
}

extension Shortcut {
    init(_ shortcut: VCamShortcut) {
        self.init(id: shortcut.id, title: shortcut.title)
    }
}
