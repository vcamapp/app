import AppKit
import SwiftUI
import VCamEntity
import VCamBridge
import VCamControl
import VCamData
import VCamLogger

@MainActor
@Observable
public final class SceneManager {
    public static let shared = SceneManager()

    private var selectedSceneId: Int32

    /// Always a scene of the current orientation: right after the orientation flips, the selection
    /// still refers to a scene of the previous one until `changeAspectRatio` finishes loading.
    var currentScene: VCamScene {
        scenes.find(byId: selectedSceneId) ?? scenes[0]
    }

    public var currentSceneId: Int32 { currentScene.id }

    /// nil until the user changes it, so the renderer's default applies
    public var currentLighting: VCamScene.Lighting? {
        currentScene.lighting
    }

    public func setCurrentLighting(_ lighting: VCamScene.Lighting?) {
        updateCurrentScene { $0.lighting = lighting }
    }

    /// Every edit of the current scene comes through here or through ``scenes``, and reaches the disk by itself.
    /// - Parameter isLive: For a value that follows a drag and so changes on every frame. The frames read it, but
    ///   what observes the scenes is told only once, by ``finishLiveEdit()``
    public func updateCurrentScene(isLive: Bool = false, _ change: (inout VCamScene) -> Void) {
        let isLandscape = MainTexture.shared.isLandscape
        var scenes = scenesByOrientation[isLandscape: isLandscape]
        guard let index = scenes.index(ofId: currentSceneId) else { return }
        let previous = scenes[index]
        change(&scenes[index])
        // An unchanged scene would still redraw whatever observes the scenes
        guard scenes[index] != previous else { return }
        if isLive {
            scenesByOrientation[isLandscape: isLandscape] = scenes
            scheduleSave()
        } else {
            self.scenes = scenes
        }
    }

    public func finishLiveEdit() {
        withMutation(keyPath: \.scenes) {}
    }

    /// Scenes are kept per orientation so each keeps its own order.
    /// Both orientations always hold at least one scene by construction.
    private struct OrientedScenes {
        var landscape: [VCamScene]
        var portrait: [VCamScene]

        subscript(isLandscape isLandscape: Bool) -> [VCamScene] {
            get { isLandscape ? landscape : portrait }
            set {
                if isLandscape {
                    landscape = newValue
                } else {
                    portrait = newValue
                }
            }
        }
    }

    /// Observed as ``scenes``, so that a live edit can change it without telling the observers
    @ObservationIgnored private var scenesByOrientation: OrientedScenes
    // The slice for the current orientation, so the working copy never drifts from the backing store.
    public var scenes: [VCamScene] {
        get {
            access(keyPath: \.scenes)
            return scenesByOrientation[isLandscape: MainTexture.shared.isLandscape]
        }
        set {
            withMutation(keyPath: \.scenes) {
                scenesByOrientation[isLandscape: MainTexture.shared.isLandscape] = newValue
            }
            scheduleSave()
        }
    }

    /// What the disk holds, so that only the scenes that differ from it are written
    @ObservationIgnored private var savedScenes: [Int32: VCamScene]
    @ObservationIgnored private var savedSceneOrder: [Int32]
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    /// A drag changes the scene on every frame, so the changes of this long are written at once
    private static let saveInterval: Duration = .milliseconds(500)

    private init() {
        NotificationCenter.default.addObserver(
            forName: .aspectRatioDidChange,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                SceneManager.shared.changeAspectRatio()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                SceneManager.shared.saveLoggingError()
            }
        }

        // Even when loading fails, fall back to empty and create default scenes below,
        // so both orientations are always populated with distinct scene IDs.
        let loadedScenes: [VCamScene]
        do {
            let metadata = try VCamSceneMetadata.load()
            let repaired = try VCamSceneDataStore.loadAndRepair(metadata: metadata)
            loadedScenes = repaired.scenes
        } catch {
            uniDebugLog(error.localizedDescription)
            loadedScenes = []
        }

        // A scene migrated while it was read counts as saved: its new form reaches the disk with its next change
        var savedScenes = Dictionary(loadedScenes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var landscape = loadedScenes.scenes(isLandscape: true)
        var portrait = loadedScenes.scenes(isLandscape: false)
        for isLandscape in [true, false] where (isLandscape ? landscape : portrait).isEmpty {
            let scene = Self.createNewScene(isLandscape: isLandscape)
            do {
                try VCamSceneDataStore(sceneId: scene.id).saveNew(scene)
                savedScenes[scene.id] = scene
            } catch {
                // Left unsaved, so the next save writes it
                Logger.error(error)
            }
            if isLandscape {
                landscape = [scene]
            } else {
                portrait = [scene]
            }
        }
        let orientedScenes = OrientedScenes(landscape: landscape, portrait: portrait)
        self.savedScenes = savedScenes
        self.savedSceneOrder = (landscape + portrait).map(\.id)
        // The output size follows the persisted resolution, which UniState applies on creation.
        // Make sure that happened before reading the orientation.
        _ = UniState.shared
        self.scenesByOrientation = orientedScenes
        self.selectedSceneId = orientedScenes[isLandscape: MainTexture.shared.isLandscape][0].id
    }

    private static func createNewScene(isLandscape: Bool) -> VCamScene {
        let dataStore = VCamSceneDataStore(sceneId: .random(in: 0..<Int32.max))
        return dataStore.makeNewScene(isLandscape: isLandscape)
    }

    @discardableResult
    public func addNewScene() async throws -> VCamScene {
        let scene = Self.createNewScene(isLandscape: MainTexture.shared.isLandscape)
        try add(scene)
        try await loadScene(id: scene.id)
        return scene
    }

    public func add(_ scene: VCamScene) throws {
        Logger.log("")
        let dataStore = VCamSceneDataStore(sceneId: scene.id)
        try dataStore.saveNew(scene)
        savedScenes[scene.id] = scene
        scenes.append(scene)
    }

    @discardableResult
    public func duplicate(_ scene: VCamScene) async throws -> VCamScene {
        var duplicatedScene = scene
        duplicatedScene.id = Int32.random(in: 0..<Int32.max)
        let sourceSceneID = scene.id
        let duplicatedSceneID = duplicatedScene.id

        do {
            try await Self.copyData(fromScene: sourceSceneID, toScene: duplicatedSceneID)
            try add(duplicatedScene)
        } catch {
            await Self.deleteSceneData(sceneID: duplicatedSceneID)
            throw error
        }
        return duplicatedScene
    }

    @concurrent
    private nonisolated static func copyData(fromScene sourceSceneID: Int32, toScene destinationSceneID: Int32) async throws {
        try VCamSceneDataStore(sceneId: sourceSceneID).copyAllData(to: VCamSceneDataStore(sceneId: destinationSceneID))
    }

    @concurrent
    private nonisolated static func deleteSceneData(sceneID: Int32) async {
        try? VCamSceneDataStore(sceneId: sceneID).delete()
    }

    /// Each orientation must always keep at least one scene, so the last one can't be removed.
    public func remove(byId id: Int32) async {
        guard scenes.count > 1, let scene = scenes.find(byId: id) else {
            return
        }
        // Delete the directory before dropping the scene from memory and metadata; otherwise a
        // failed deletion leaves a directory no launch can ever clean up (loadAndRepair only
        // scans IDs registered in the metadata). The reverse order is repaired at startup.
        do {
            try VCamSceneDataStore(sceneId: scene.id).delete()
        } catch {
            Logger.error(error)
            return
        }
        savedScenes[scene.id] = nil
        scenes.remove(byId: scene.id)
        if selectedSceneId == scene.id {
            try? await loadCurrentScene()
        }
    }

    public func move(byId id: Int32, up: Bool) {
        scenes.move(byId: id, up: up)
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        scenes.move(fromOffsets: source, toOffset: destination)
    }

    public func loadScene(id: Int32) async throws {
        let scene = try scenes.find(byId: id).orThrow(NSError.vcam(message: "invalid scene id: \(id)"))
        uniDebugLog("\(scene.id) \(scene.objects.count)")
        Logger.log("\(scene.id) \(scene.objects.count)")
        selectedSceneId = id
        await SceneObjectManager.shared.loadObjects()
    }

    public func loadCurrentScene() async throws {
        try await loadScene(id: currentSceneId)
    }

    private func scheduleSave() {
        guard pendingSave == nil else { return }
        pendingSave = Task {
            try? await Task.sleep(for: Self.saveInterval)
            guard !Task.isCancelled else { return }
            saveLoggingError()
        }
    }

    /// A failed save keeps its changes in memory, and the next one writes them again
    private func saveLoggingError() {
        do {
            try save()
        } catch {
            Logger.error(error)
        }
    }

    /// Writes what changed since the last save without waiting for the next periodic one, for a caller whose next
    /// step depends on the disk. Tries everything and throws the first failure
    public func save() throws {
        pendingSave?.cancel()
        pendingSave = nil

        var failure: (any Error)?
        for isLandscape in [true, false] {
            for index in scenesByOrientation[isLandscape: isLandscape].indices {
                var scene = scenesByOrientation[isLandscape: isLandscape][index]
                guard savedScenes[scene.id] != scene else { continue }
                // The ratio is what sorts a scene into an orientation, and the scene on screen is of the current one
                if scene.id == currentSceneId, scene.aspectRatio != MainTexture.shared.aspectRatio {
                    scene.aspectRatio = MainTexture.shared.aspectRatio
                    scenesByOrientation[isLandscape: isLandscape][index] = scene
                }
                do {
                    try VCamSceneDataStore(sceneId: scene.id).save(scene)
                    savedScenes[scene.id] = scene
                } catch {
                    failure = failure ?? error
                }
            }
        }

        let sceneOrder = (scenesByOrientation.landscape + scenesByOrientation.portrait).map(\.id)
        if sceneOrder != savedSceneOrder {
            do {
                try VCamSceneDataStore.saveSceneOrder(sceneOrder)
                savedSceneOrder = sceneOrder
            } catch {
                failure = failure ?? error
            }
        }
        if let failure {
            throw failure
        }
    }

    func changeAspectRatio() {
        // The aspect-ratio flag is already toggled, so `scenes` now reflects the new orientation
        guard let scene = scenes.first else { return }
        Task { @MainActor in
            try? await self.loadScene(id: scene.id)
        }
    }
}

extension SceneManager: SceneControlling {
    public var sceneList: [SceneControl.Scene] {
        scenes.map { .init(id: $0.id, name: $0.name) }
    }

    public var activeScene: SceneControl.Scene? {
        let scene = currentScene
        return .init(id: scene.id, name: scene.name)
    }

    public func createScene(name: String?) async throws -> SceneControl.Scene {
        let scene = try await addNewScene()
        guard let name else { return .init(id: scene.id, name: scene.name) }
        try renameScene(id: scene.id, name: name)
        return .init(id: scene.id, name: name)
    }

    public func duplicateScene(id: Int32, name: String?) async throws -> SceneControl.Scene {
        let source = try scenes.find(byId: id).orThrow(SceneControlError.notFound)
        let scene = try await duplicate(source)
        guard let name else { return .init(id: scene.id, name: scene.name) }
        try renameScene(id: scene.id, name: name)
        return .init(id: scene.id, name: name)
    }

    public func renameScene(id: Int32, name: String) throws {
        let index = try scenes.index(ofId: id).orThrow(SceneControlError.notFound)
        scenes[index].name = name
    }

    public func moveScene(id: Int32, toIndex index: Int) throws {
        let source = try scenes.index(ofId: id).orThrow(SceneControlError.notFound)
        let target = min(max(index, 0), scenes.count - 1)
        move(fromOffsets: IndexSet(integer: source), toOffset: target > source ? target + 1 : target)
    }

    public func removeScene(id: Int32) async throws {
        guard scenes.find(byId: id) != nil else { throw SceneControlError.notFound }
        guard scenes.count > 1 else { throw SceneControlError.notRemovable }
        await remove(byId: id)
    }

    public func setLighting(_ lighting: VCamScene.Lighting?) throws {
        setCurrentLighting(lighting)
    }

    public var lighting: VCamScene.Lighting? { currentLighting }
}

private extension Array where Element == VCamScene {
    func scenes(isLandscape: Bool) -> Self {
        return filter {
            guard let aspectRatio = $0.aspectRatio else {
                return isLandscape
            }
            if isLandscape {
                return aspectRatio <= 1
            } else {
                return aspectRatio > 1
            }
        }
    }
}
