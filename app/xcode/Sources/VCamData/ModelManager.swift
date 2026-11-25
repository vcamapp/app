import VCamLogger
import AppKit
import Observation
import VCamEntity

@MainActor
@Observable
public final class ModelManager {
    public static let shared = ModelManager()

    /// The package files that can be added and exported, or nil when the renderer keeps no setup. Must be set before the UI is built.
    public static var packageFormat: ModelPackageFormat?

    /// The files that can be added as a model
    public static var fileExtensions: [String] { ["vrm"] + [packageFormat?.fileExtension].compactMap(\.self) }

    public private(set) var modelItems: [ModelItem] = []
    public private(set) var lastLoadedModelId: UUID?

    private init() {
        try? FileManager.default.createDirectoryIfNeeded(at: Models.modelsDirectory)
        loadMeta()
        validateModels()
    }

    #if DEBUG
    public init(models: [Models.Model], lastLoadedModelId: UUID? = nil) {
        self.modelItems = models.map { ModelItem(model: $0, status: .valid, thumbnail: $0.loadThumbnailData()) }
        self.lastLoadedModelId = lastLoadedModelId
    }
    #endif

    public var lastLoadedModel: ModelItem? {
        guard let id = lastLoadedModelId else { return nil }
        return modelItems.find(byId: id)
    }

    /// The last loaded model, or nil when it can no longer be loaded
    public var restorableLastLoadedModel: ModelItem? {
        guard let item = lastLoadedModel, item.status == .valid else { return nil }
#if FEATURE_3
        // A model added before files were checked can be one the engine fails to read at every launch;
        // it is left out of the restore so the launch starts with the default avatar
        do {
            try Self.validateModelFile(at: item.model.modelURL)
        } catch {
            Logger.log("The last model is not restored: \(error)")
            return nil
        }
#endif
        return item
    }

    public func setLastLoadedModel(_ model: ModelItem) throws {
        // Restoring on launch re-selects the persisted model; skip the disk write then
        guard lastLoadedModelId != model.id else { return }
        try commit { _, lastModelId in
            lastModelId = model.id
        }
    }

    public func saveModel(from source: URL, name: String? = nil) async throws -> ModelItem {
        guard let format = Self.packageFormat, source.pathExtension.lowercased() == format.fileExtension else {
            return try await saveModel(from: source, name: name, setupURL: nil)
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "model-package-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let contents = try await format.contents(of: source, extractedTo: directory)
        return try await saveModel(from: contents.modelURL, name: name ?? contents.name, setupURL: contents.setupURL)
    }

    private func saveModel(from source: URL, name: String?, setupURL: URL?) async throws -> ModelItem {
        // The name comes from untrusted model metadata, so never use it as a path;
        // models are stored under a fixed UUID directory and the name stays display-only
        let id = UUID()
        var modelInfo = Models.Model(id: id, name: id.uuidString, type: AppVariant.current.modelType)
        let modelDirectory = modelInfo.rootURL
        do {
            // The copy is what the user waits for, so keep it and the metadata parse off
            // the main actor and let them run against the source at the same time.
            // The parse is unstructured so that a failed copy doesn't wait for it
            let metadata = Task { await Self.loadMeta(from: source) }
            try await Self.copyModel(from: source, to: modelInfo.modelURL, in: modelDirectory)
            if let setupURL {
                try FileManager.default.copyItem(at: setupURL, to: modelInfo.setupURL)
            }
            let meta = await metadata.value
            let variant = AppVariant.current
            let sourceName = variant.isModelDirectory ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            modelInfo.displayName = name ?? (variant.namesModelAfterMetadata ? meta?.name : nil) ?? sourceName
            if let image = meta?.image {
                try? saveThumbnail(image, for: modelInfo)
            }
            return try addModel(modelInfo, thumbnail: meta?.image)
        } catch {
            // The directory was created solely for this import, so don't leave it behind
            try? FileManager.default.removeItem(at: modelDirectory)
            throw error
        }
    }

    @concurrent
    private nonisolated static func copyModel(from source: URL, to destinationURL: URL, in modelDirectory: URL) async throws {
        try FileManager.default.createDirectoryIfNeeded(at: modelDirectory)
        // A file in iCloud Drive can be a placeholder; a coordinated read waits for the download,
        // where a plain copy fails with a timeout
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do {
#if FEATURE_3
                try validateModelFile(at: url)
#endif
                try FileManager.default.copyItem(at: url, to: destinationURL)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError {
            throw error
        }
    }

#if FEATURE_3
    /// The engine reads the whole model on every restore, so a file that isn't a GLB or was cut off
    /// mid-download is refused when it is added, and one added before this check is refused before it is loaded.
    /// Only the header is checked: the engine accepts models that a full parse here would reject
    public nonisolated static func validateModelFile(at url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let header = try handle.read(upToCount: 12), header.count == 12,
              header.prefix(4).elementsEqual("glTF".utf8) else {
            throw ModelManagerError.invalidModelFile
        }
        let declaredLength = header[8..<12].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard declaredLength <= (try handle.seekToEnd()) else {
            throw ModelManagerError.invalidModelFile
        }
    }
#endif

    @concurrent
    private nonisolated static func loadMeta(from source: URL) async -> ModelMeta? {
        try? ModelMetaLoader.load(from: source)
    }

    public func deleteModel(_ item: ModelItem) throws {
        // Legacy directories are named after untrusted model metadata, so a crafted
        // name such as ".." must never let the delete escape the models directory
        let modelDirectory = item.model.rootURL.standardizedFileURL
        // Compare components, not path strings: a directory URL's path keeps its trailing slash,
        // so a name such as "." would pass a prefix check as the models directory itself
        let components = modelDirectory.pathComponents
        let modelsDirectoryComponents = Models.modelsDirectory.standardizedFileURL.pathComponents
        guard components.count > modelsDirectoryComponents.count,
              components.starts(with: modelsDirectoryComponents) else {
            throw ModelManagerError.invalidModelDirectory
        }
        // Update the metadata first; if removing the directory fails afterwards,
        // the leftover model is re-registered by the scan on the next launch
        try commit { items, lastModelId in
            items.remove(byId: item.id)
            if lastModelId == item.id {
                lastModelId = nil
            }
        }
        if FileManager.default.fileExists(atPath: modelDirectory.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: modelDirectory)
        }
    }

    public func duplicateModel(_ item: ModelItem) async throws -> ModelItem {
        guard item.status == .valid else {
            throw ModelManagerError.modelURLNotFound
        }
        return try await saveModel(
            from: item.model.modelURL,
            name: "\(item.model.localizedName)_copy",
            setupURL: Self.existing(item.model.setupURL))
    }

    public func exportModel(_ item: ModelItem, to destination: URL) async throws {
        guard let format = Self.packageFormat, item.status == .valid else {
            throw ModelManagerError.modelURLNotFound
        }
        let contents = ModelPackageFormat.Contents(
            modelURL: item.model.modelURL,
            name: item.model.localizedName,
            thumbnailURL: Self.existing(item.model.thumbnailURL),
            setupURL: Self.existing(item.model.setupURL))
        try await format.package(contents, to: destination)
    }

    private static func existing(_ url: URL) -> URL? {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Swaps the model file, such as for one edited in another app, keeping its name and setup
    public func replaceModel(_ item: ModelItem, with source: URL) async throws {
        let model = item.model
        let staged = model.rootURL.appending(path: "replacement-\(UUID().uuidString)")
        do {
            let metadata = Task { await Self.loadMeta(from: source) }
            try await Self.copyModel(from: source, to: staged, in: model.rootURL)
            if FileManager.default.fileExists(atPath: model.modelURL.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(model.modelURL, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: model.modelURL)
            }
            if let image = await metadata.value?.image {
                try? saveThumbnail(image, for: model)
                updateThumbnail(for: item, image: image)
            }
            validateModels()
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    public func moveModel(fromOffsets source: IndexSet, toOffset destination: Int) throws {
        try commit { items, _ in
            items.move(fromOffsets: source, toOffset: destination)
        }
    }

    public func renameModel(_ item: ModelItem, to newName: String) throws {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName != item.model.localizedName else { return }

        try commit { items, _ in
            guard let index = items.index(ofId: item.id) else { return }
            var model = items[index].model
            model.displayName = trimmedName
            items[index] = ModelItem(model: model, status: items[index].status, thumbnail: items[index].thumbnail)
        }
    }

    public func setThumbnail(for item: ModelItem, from imageURL: URL) throws {
        guard let image = NSImage(contentsOf: imageURL), let imageData = image.pngData() else {
            throw ModelManagerError.invalidImage
        }
        try saveThumbnail(imageData, for: item.model)
        updateThumbnail(for: item, image: imageData)
    }

    private func updateThumbnail(for item: ModelItem, image: Data) {
        guard let index = modelItems.index(ofId: item.id) else { return }
        modelItems[index] = ModelItem(model: item.model, status: item.status, thumbnail: image)
    }

    public func refresh() {
        validateModels()
    }

    private func validateModels() {
        let persistedModels = modelItems.map(\.model)
        modelItems = modelItems.map { item in
            let url = item.model.modelURL
            let status: ModelItem.ModelStatus = FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? .valid : .missing
            return ModelItem(model: item.model, status: status, thumbnail: item.thumbnail)
        }
        scanForNewModels()
        let validatedModels = modelItems.map(\.model)
        if validatedModels != persistedModels {
            do {
                try saveMeta(models: validatedModels, lastModelId: lastLoadedModelId)
            } catch {
                Logger.error(error)
            }
        }
        loadMissingThumbnails()
    }

    private func loadMissingThumbnails() {
        let models = modelItems.filter { $0.thumbnail == nil }.map(\.model)
        guard !models.isEmpty else { return }
        Task {
            let thumbnails = await Self.loadThumbnails(of: models)
            for (id, thumbnail) in thumbnails {
                guard let thumbnail, let index = modelItems.index(ofId: id) else { continue }
                let item = modelItems[index]
                modelItems[index] = ModelItem(model: item.model, status: item.status, thumbnail: thumbnail)
            }
        }
    }

    @concurrent
    private nonisolated static func loadThumbnails(of models: [Models.Model]) async -> [(UUID, Data?)] {
        models.map { ($0.id, $0.loadThumbnailData()) }
    }

    private func scanForNewModels() {
        guard FileManager.default.fileExists(atPath: Models.modelsDirectory.path(percentEncoded: false)) else { return }

        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: Models.modelsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )

            let existingNames = Set(modelItems.map(\.model.name))

            for directory in contents {
                let name = directory.lastPathComponent
                guard name != Models.metaFileName, !existingNames.contains(name) else { continue }

                let modelFile = directory.appending(path: AppVariant.current.modelFileName)
                guard FileManager.default.fileExists(atPath: modelFile.path(percentEncoded: false)) else { continue }

                let createdAt = (try? modelFile.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
                let modelInfo = Models.Model(name: name, type: AppVariant.current.modelType, createdAt: createdAt)
                modelItems.append(ModelItem(model: modelInfo, status: .valid, thumbnail: nil))
            }
        } catch {
            Logger.error(error)
        }
    }

    private func addModel(_ model: Models.Model, thumbnail: Data?) throws -> ModelItem {
        let item = ModelItem(model: model, status: .valid, thumbnail: thumbnail)
        guard modelItems.find(byId: model.id) == nil else { return item }
        try commit { items, _ in
            items.insert(item, at: 0)
        }
        return item
    }

    private func loadMeta() {
        guard FileManager.default.fileExists(atPath: Models.metaURL.path(percentEncoded: false)) else { return }
        do {
            let data = try Data(contentsOf: Models.metaURL)
            let meta = try JSONDecoder().decode(Models.self, from: data)
            modelItems = meta.models.map { ModelItem(model: $0, status: .valid, thumbnail: nil) }
            lastLoadedModelId = meta.lastModelId
        } catch {
            Logger.error(error)
            // The next save would overwrite the unreadable file and destroy the display names
            // and ordering it still contains, so keep it recoverable as a backup
            let backupURL = Models.metaURL.appendingPathExtension("corrupted")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.moveItem(at: Models.metaURL, to: backupURL)
        }
    }

    /// Keeps the in-memory state unchanged when saving fails
    private func commit(_ transform: (inout [ModelItem], inout UUID?) throws -> Void) throws {
        var newItems = modelItems
        var newLastModelId = lastLoadedModelId
        try transform(&newItems, &newLastModelId)
        try saveMeta(models: newItems.map(\.model), lastModelId: newLastModelId)
        modelItems = newItems
        lastLoadedModelId = newLastModelId
    }

    private func saveMeta(models: [Models.Model], lastModelId: UUID?) throws {
        try FileManager.default.createDirectoryIfNeeded(at: Models.modelsDirectory)
        let meta = Models(models: models, lastModelId: lastModelId)
        let data = try JSONEncoder().encode(meta)
        try data.write(to: Models.metaURL, options: .atomic)
    }

    private func saveThumbnail(_ image: Data, for model: Models.Model) throws {
        try image.write(to: model.rootURL.appending(path: Models.Model.thumbnailFileName))
    }
}

public enum ModelManagerError: Error {
    case modelURLNotFound
    case invalidImage
    case invalidModelDirectory
    case invalidModelFile
}
