import Foundation
import VCamEntity
import VCamBridge
import VCamLogger

public enum SceneSaveError: Error {
    /// A newer version wrote the scene, and writing it in this version's form would make that version misread it
    case writtenByNewerVersion
}

public struct VCamSceneDataStore {
    public init(sceneId: Int32) {
        self.sceneId = sceneId
    }

    public let sceneId: Int32

    private var sceneRootURL: URL {
        .sceneRoot(sceneId: sceneId)
    }

    private var sceneURL: URL {
        .scene(sceneId: sceneId)
    }

    public func load() throws -> VCamScene {
        let data = try Data(contentsOf: sceneURL)
        let decoder = JSONDecoder()
        var scene = try decoder.decode(VCamScene.self, from: data)
        scene.migrateToCurrentVersion()
        return scene
    }

    public func save(_ scene: VCamScene) throws {
        try save(scene, registeringSceneID: false)
    }

    public func saveNew(_ scene: VCamScene) throws {
        try save(scene, registeringSceneID: true)
    }

    private func save(_ scene: VCamScene, registeringSceneID: Bool) throws {
        let url = sceneURL
        // The file is checked too, as a newer version may have written it since the scene was read
        if scene.isWrittenByNewerVersion || Self.isWrittenByNewerVersion(at: url) {
            throw SceneSaveError.writtenByNewerVersion
        }

        let encoder = JSONEncoder()
        let data = try encoder.encode(scene)
        // A scene whose registration failed, such as while a newer version's list is only read, is registered on its
        // first save instead of being written where no launch finds it
        if registeringSceneID || !FileManager.default.fileExists(at: url) {
            // Register the ID before writing the file: a registered ID whose file is missing
            // is repaired by loadAndRepair at launch, but an unregistered scene file
            // would never be discovered again
            try addSceneIdIfNeeded()
        }
        try FileManager.default.createDirectoryIfNeeded(at: sceneRootURL)
        try data.write(to: url, options: .atomic)
        uniDebugLog("scene saved: " + url.path(percentEncoded: false))
    }

    private static func isWrittenByNewerVersion(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let header = try? JSONDecoder().decode(SetupFileHeader.self, from: data) else { return false }
        return header.error(currentVersion: VCamScene.currentVersion) != nil
    }

    public func copyData(fromURL url: URL, newUUID: String = UUID().uuidString) throws -> URL {
        guard !contains(url) else { return url }
        return try copyData(fromURL: url, toId: newUUID)
    }

    /// For a file that can only be opened by its extension, such as a video
    public func copyDataKeepingExtension(fromURL url: URL) throws -> URL {
        try copyData(fromURL: url, newUUID: Self.dataId(extensionOf: url))
    }

    /// Copies the data into a file of its own even when it already belongs to the scene, so
    /// that two objects never point at one file: removing either would delete it for both.
    public func duplicateData(at url: URL) throws -> URL {
        try copyData(fromURL: url, toId: Self.dataId(extensionOf: url))
    }

    private static func dataId(extensionOf url: URL) -> String {
        url.pathExtension.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(url.pathExtension)"
    }

    /// Copies every file of the scene but the scene itself, also the ones of objects this version cannot read
    public func copyAllData(to destination: VCamSceneDataStore) throws {
        guard FileManager.default.fileExists(at: sceneRootURL) else { return }
        try FileManager.default.createDirectoryIfNeeded(at: destination.sceneRootURL)
        let contents = try FileManager.default.contentsOfDirectory(at: sceneRootURL, includingPropertiesForKeys: nil)
        for url in contents where url.lastPathComponent != sceneURL.lastPathComponent {
            try FileManager.default.copyItem(at: url, to: destination.sceneRootURL.appending(path: url.lastPathComponent))
        }
    }

    private func copyData(fromURL url: URL, toId id: String) throws -> URL {
        let destination = dataURL(id: id)
        try FileManager.default.createDirectoryIfNeeded(at: sceneRootURL)
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }

    /// Deletes the data only when it belongs to this scene, so a file that is still
    /// referenced at its original location (e.g. `copyData` failed) is never touched.
    public func removeManagedDataIfNeeded(at url: URL) {
        guard contains(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func contains(_ url: URL) -> Bool {
        url.isDescendant(of: sceneRootURL)
    }

    static func dataId(fromURL url: URL) throws -> UUID {
        try UUID(uuidString: url.lastPathComponent).orThrow(NSError.vcam(message: "dataId:failed to generate UUID"))
    }

    public func dataURL(id: String) -> URL {
        sceneRootURL.appending(path: id)
    }

    public func delete() throws {
        guard FileManager.default.fileExists(at: sceneRootURL) else { return }
        try FileManager.default.removeItem(at: sceneRootURL)
    }
}

extension VCamSceneDataStore {
    public static func saveSceneOrder(_ loadedSceneIds: [Int32]) throws {
        var metadata = try VCamSceneMetadata.loadOrCreate()
        // The order of a list a newer version wrote changes only while the app runs
        guard !metadata.isWrittenByNewerVersion else { return }
        // Tells a scene the app registered without saving it apart from one whose data was removed later
        let unsavedSceneIds = loadedSceneIds.filter {
            !FileManager.default.fileExists(at: URL.scene(sceneId: $0))
        }
        if !unsavedSceneIds.isEmpty {
            Logger.log("Scene order lists scenes without data: \(unsavedSceneIds)")
        }
        let loadedSceneIdSet = Set(loadedSceneIds)
        let unavailableSceneIds = metadata.sceneIds.filter {
            !loadedSceneIdSet.contains($0)
                && FileManager.default.fileExists(at: URL.scene(sceneId: $0))
        }
        metadata.sceneIds = loadedSceneIds + unavailableSceneIds
        try metadata.save()
    }

    public static var defaultObjects: [SceneObject] {
        [
            .init(id: SceneObject.avatarID, type: .avatar(.init()), isHidden: false, isLocked: false)
        ]
    }

    public func makeNewScene(isLandscape: Bool) -> VCamScene {
        .init(id: sceneId, name: "", objects: [
            .init(id: SceneObject.avatarID, name: "", type: .avatar(state: .zero, zoom: nil, posture: nil), isHidden: false, isLocked: false)
        ], aspectRatio: Self.aspectRatio(isLandscape: isLandscape, currentAspectRatio: MainTexture.shared.aspectRatio))
    }

    /// The ratio is what sorts a scene into an orientation, so a scene made for the orientation that
    /// isn't being output can't take the current ratio. Otherwise the missing orientation stays
    /// missing and a new scene is created on every launch
    static func aspectRatio(isLandscape: Bool, currentAspectRatio: Float) -> Float {
        if (currentAspectRatio <= 1) == isLandscape {
            return currentAspectRatio
        }
        let size = (isLandscape ? ScreenResolution.resolution1080p : .resolutionVertical1080p).size
        return Float(size.height) / Float(size.width)
    }

    /// Keeps everything of `scene` but its objects, so scene-level values (name, lighting) need no plumbing here.
    /// Encoding is all-or-nothing so that an object which can't be converted is never
    /// dropped from an otherwise successfully saved scene.
    public func makeScene(updating scene: VCamScene, objects: [SceneObject]) throws -> VCamScene {
        uniDebugLog("makeScene: \(objects.count)")
        var scene = scene
        scene.objects = try objects.map { try $0.encodeScene() }
        scene.aspectRatio = MainTexture.shared.aspectRatio
        scene.version = VCamScene.currentVersion
        return scene
    }

    private func addSceneIdIfNeeded() throws {
        var metadata = try VCamSceneMetadata.loadOrCreate()
        if !metadata.sceneIds.contains(sceneId) {
            metadata.sceneIds.append(sceneId)
            try metadata.save()
        }
    }
}

extension VCamSceneDataStore {
    public static func loadAndRepair(metadata: VCamSceneMetadata) throws -> (scenes: [VCamScene], metadata: VCamSceneMetadata) {
        var scenes: [VCamScene] = []
        var validIds: [Int32] = []

        for id in metadata.sceneIds where !validIds.contains(id) {
            let dataStore = Self.init(sceneId: id)
            do {
                var scene = try dataStore.load()
                let originalCount = scene.objects.count
                scene.objects = scene.objects.compactMap {
                    switch $0.type {
                    case .avatar, .screen, .captureDevice, .web, .text, .wind: ()
                    case let .image(dataId, _), let .video(dataId, _):
                        if !FileManager.default.fileExists(at: dataStore.dataURL(id: dataId)) {
                            return nil
                        }
                    }
                    return $0
                }
                // The rewrite is best-effort so a scene stays usable even if it can't be persisted.
                if scene.objects.count != originalCount {
                    do {
                        try dataStore.save(scene)
                    } catch {
                        Logger.error(error)
                    }
                }
                scenes.append(scene)
                validIds.append(id)
            } catch {
                // A scene that fails to load is never deleted, since the failure can be transient.
                // It stays registered so the next launch retries it.
                let directoryExists = FileManager.default.fileExists(at: URL.sceneRoot(sceneId: id))
                Logger.log("Scene \(id) not loaded, its directory exists: \(directoryExists)")
                Logger.error(error)
                if FileManager.default.fileExists(at: dataStore.sceneURL) {
                    validIds.append(id)
                }
            }
        }

        var metadata = metadata
        // Compare as ordered arrays so duplicate IDs (e.g. [1, 1]) are also repaired
        if validIds != metadata.sceneIds {
            metadata.sceneIds = validIds
            if !metadata.isWrittenByNewerVersion {
                try metadata.save()
            }
        }
        return (scenes, metadata)
    }
}
