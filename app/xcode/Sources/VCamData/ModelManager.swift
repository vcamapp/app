import VCamLogger
import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers
import VCamEntity
import VCamTrackingCore

@MainActor
@Observable
public final class ModelManager {
    public static let shared = ModelManager()

    /// The package files that can be added and exported, or nil when the renderer keeps no setup. Must be set before the UI is built.
    public static var packageFormat: ModelPackageFormat?
    /// Writes the edits to a setup that the renderer saves after a pause, before the setup is copied or the app quits
    public static var writePendingSetup: () -> Void = {}

    /// The files a model can be taken out of besides a package, such as an archive. Must be set before the UI is built.
    public static var importFormats: [ModelImportFormat] = []

    /// The files that can be added as a model
    public static var fileExtensions: [String] { ["vrm"] + allImportFormats.map(\.fileExtension) }

    private static var allImportFormats: [ModelImportFormat] {
        [packageFormat?.importFormat].compactMap(\.self) + importFormats
    }

    public private(set) var modelItems: [ModelItem] = []
    public private(set) var lastLoadedModelId: UUID?
    /// What the saved list holds besides the models shown, the models this version cannot read, written back as they were
    private var savedMeta = Models.empty
    /// The saved list was written by a newer version that a write by this one would misread, so it is only read
    private var isMetaReadOnly = false

    private init() {
        try? FileManager.default.createDirectoryIfNeeded(at: Models.modelsDirectory)
        Self.removeLeftoverStaging()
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

    /// The model whose setup is stored in `directory`
    public func model(withSetupDirectory directory: URL) -> ModelItem? {
        modelItems.first { Models.setupDirectory(forModelAt: $0.model.modelURL) == directory }
    }

    public func setLastLoadedModel(_ model: ModelItem) throws {
        // Restoring on launch re-selects the persisted model; skip the disk write then
        guard lastLoadedModelId != model.id else { return }
        try commit { _, lastModelId in
            lastModelId = model.id
        }
    }

    public func saveModel(from source: URL, name: String? = nil) async throws -> ModelItem {
        // A model added now would be in no list after the next launch, and lose its name
        guard !isMetaReadOnly else { throw ModelManagerError.modelListFromNewerApp }
        let fileExtension = source.pathExtension.lowercased()
        guard let format = Self.allImportFormats.first(where: { $0.fileExtension == fileExtension }) else {
            return try await saveModel(from: source, name: name, setupURL: nil, thumbnail: nil)
        }
        // Hidden in the library, so that a force quit leaves nothing the next launch doesn't remove,
        // and on its volume, so that the extracted files are moved into the model instead of copied again
        let directory = Models.makeStagingURL()
        defer { try? FileManager.default.removeItem(at: directory) }
        let contents = try await format.contents(of: source, extractedTo: directory)
        // The thumbnail may be one the user picked for the model, so it comes before the model's own
        var thumbnail: Data?
        if let thumbnailURL = contents.thumbnailURL {
            thumbnail = await Self.thumbnail(fromReceivedImageAt: thumbnailURL)
        }
        return try await saveModel(
            from: contents.modelURL, name: name ?? Self.receivedName(contents.name),
            sourceName: source.deletingPathExtension().lastPathComponent, setupURL: contents.setupURL, thumbnail: thumbnail,
            movesModel: true, movesSetup: true)
    }

    /// - Parameters:
    ///   - sourceName: The name when neither `name` nor the model's metadata gives one. Nil names it after `source`
    ///   - movesModel: Whether the model is moved rather than copied, as it is when extracted for this import
    ///   - movesSetup: Whether the setup is moved rather than copied, as it is when extracted or copied for this import
    private func saveModel(
        from source: URL, name: String?, sourceName: String? = nil, setupURL: URL?, thumbnail: Data?,
        movesModel: Bool = false, movesSetup: Bool = false
    ) async throws -> ModelItem {
        // The name comes from untrusted model metadata, so never use it as a path;
        // models are stored under a fixed UUID directory and the name stays display-only
        let id = UUID()
        var modelInfo = Models.Model(id: id, name: id.uuidString, type: AppVariant.current.modelType)
        // Put together apart from the library and moved in at once, so that a crash midway leaves no model half made
        let staging = Models.makeStagingURL()
        var image = thumbnail
        do {
            let variant = AppVariant.current
            let modelURL = staging.appending(path: variant.modelFileName)
            let meta: ModelMeta?
            if movesModel {
                meta = try await Self.moveModel(from: source, to: modelURL, in: staging)
            } else {
                // The copy is what the user waits for, so keep it and the metadata parse off
                // the main actor and let them run against the source at the same time.
                // The parse is unstructured so that a failed copy doesn't wait for it
                let metadata = Task { await Self.loadMeta(from: source) }
                try await Self.copyModel(from: source, to: modelURL, in: staging)
                meta = await metadata.value
            }
            if let setupURL {
                let destination = staging.appending(path: Models.setupDirectoryName)
                if movesSetup {
                    try FileManager.default.moveItem(at: setupURL, to: destination)
                } else {
                    try FileManager.default.copyItem(at: setupURL, to: destination)
                }
            }
            let fallbackName = sourceName ?? (variant.isModelDirectory ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent)
            modelInfo.displayName = name ?? (variant.namesModelAfterMetadata ? meta?.name : nil) ?? fallbackName
            if image == nil, let embedded = meta?.image {
                image = await Self.thumbnail(ofImageData: embedded)
            }
            if let image {
                try? image.write(to: staging.appending(path: Models.Model.thumbnailFileName), options: .atomic)
            }
            try FileManager.default.moveItem(at: staging, to: modelInfo.rootURL)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        do {
            let item = try addModel(modelInfo, thumbnail: image)
            Logger.log("Model added: \(id)")
            return item
        } catch {
            // The directory was created solely for this import, so don't leave it behind
            try? FileManager.default.removeItem(at: modelInfo.rootURL)
            throw error
        }
    }

    private static let maximumReceivedNameLength = 100
    /// A received image is decoded only up to this size, as a small PNG can claim a huge one
    private nonisolated static let maximumReceivedImageSide = 8192
    private nonisolated static let thumbnailSide = 512

    /// The name another person's file gives, or nil when it gives none.
    /// Invisible characters are dropped, as they can make a name show as another or break the lines of the list,
    /// except the joiners that emoji and some scripts are written with. The length is counted in scalars too,
    /// as one character can stack any number of marks
    static func receivedName(_ name: String?) -> String? {
        let visible = name.map { name in
            String(String.UnicodeScalarView(name.unicodeScalars.filter(isVisibleInName).prefix(maximumReceivedNameLength * 4)))
        }
        guard let name = visible?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return String(name.prefix(maximumReceivedNameLength))
    }

    private static func isVisibleInName(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: false
        case .format: scalar == "\u{200C}" || scalar == "\u{200D}"
        default: !scalar.properties.isBidiControl
        }
    }

    /// A thumbnail from another person's file: only a PNG of a size that is safe to decode, shrunk to a thumbnail
    @concurrent
    private nonisolated static func thumbnail(fromReceivedImageAt url: URL) async -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...maximumReceivedImageSide).contains(width), (1...maximumReceivedImageSide).contains(height) else { return nil }
        return thumbnail(of: source)
    }

    /// A thumbnail of the image the user picked. A photo at full size would make an avatar file too large to add again
    private nonisolated static func thumbnail(ofImageAt url: URL) -> Data? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(thumbnail(of:))
    }

    /// A thumbnail of the image in a model, which is kept at the model's size otherwise
    @concurrent
    private nonisolated static func thumbnail(ofImageData data: Data) async -> Data? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(thumbnail(of:))
    }

    private nonisolated static func thumbnail(of source: CGImageSource) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Removes models a crash left half made, and replacements of model files that never finished
    private static func removeLeftoverStaging() {
        let contents = (try? FileManager.default.contentsOfDirectory(at: Models.modelsDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in contents where url.lastPathComponent.hasPrefix(Models.stagingPrefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @concurrent
    private nonisolated static func copyModel(from source: URL, to destinationURL: URL, in modelDirectory: URL) async throws {
        try FileManager.default.createDirectoryIfNeeded(at: modelDirectory)
        try NSFileCoordinator.readItem(at: source) { url in
            try FileManager.default.copyItem(at: modelContents(at: url), to: destinationURL)
        }
    }

    /// A rename on the library's volume, so the metadata is parsed after it instead of beside it
    @concurrent
    private nonisolated static func moveModel(from source: URL, to destinationURL: URL, in modelDirectory: URL) async throws -> ModelMeta? {
        try FileManager.default.createDirectoryIfNeeded(at: modelDirectory)
        try FileManager.default.moveItem(at: modelContents(at: source), to: destinationURL)
        return try? ModelMetaLoader.load(from: destinationURL)
    }

    /// What is stored as the model. Of a model folder only the folder of its model3.json,
    /// so that a folder picked around the model, even the home folder, is not copied whole
    private nonisolated static func modelContents(at source: URL) throws -> URL {
#if FEATURE_3
        try validateModelFile(at: source)
        return source
#else
        try Live2DModelLocation.settingURL(in: source).deletingLastPathComponent()
#endif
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
        guard modelDirectory.isDescendant(of: Models.modelsDirectory) else {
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
        Logger.log("Model deleted: \(item.id)")
        if FileManager.default.fileExists(at: modelDirectory) {
            try FileManager.default.removeItem(at: modelDirectory)
        }
    }

    public func duplicateModel(_ item: ModelItem) async throws -> ModelItem {
        guard item.status == .valid else {
            throw ModelManagerError.modelURLNotFound
        }
        guard !isMetaReadOnly else { throw ModelManagerError.modelListFromNewerApp }
        let staging = Models.makeStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        return try await saveModel(
            from: item.model.modelURL,
            name: "\(item.model.localizedName)_copy",
            setupURL: try Self.snapshotOfSetup(of: item.model, in: staging),
            // The thumbnail in memory is nil while it is still being loaded
            thumbnail: item.model.loadThumbnailData() ?? item.thumbnail,
            movesSetup: true)
    }

    public func exportModel(_ item: ModelItem, to destination: URL) async throws {
        guard let format = Self.packageFormat, item.status == .valid else {
            throw ModelManagerError.modelURLNotFound
        }
        let staging = Models.makeStagingURL()
        defer { try? FileManager.default.removeItem(at: staging) }
        let setup = try Self.snapshotOfSetup(of: item.model, in: staging)
        let contents = ModelPackageFormat.Contents(
            modelURL: item.model.modelURL,
            name: item.model.localizedName,
            thumbnailURL: try await Self.thumbnailToExport(of: item.model, in: staging),
            setupURL: setup)
        try await format.package(contents, to: destination)
    }

    /// A copy of the setup as it is now, with the edits still waiting to be written, put in the staging `directory`.
    /// The model is copied for long enough that the user can go on editing the setup, which would otherwise mix two
    /// moments or remove a file being read
    private static func snapshotOfSetup(of model: Models.Model, in directory: URL) throws -> URL? {
        writePendingSetup()
        guard let setup = existing(model.setupURL) else { return nil }
        let snapshot = directory.appending(path: Models.setupDirectoryName)
        try FileManager.default.createDirectoryIfNeeded(at: directory)
        try FileManager.default.copyItem(at: setup, to: snapshot)
        return snapshot
    }

    /// The model's thumbnail written into the staging `directory`, or nil when it has none.
    /// A thumbnail picked by an earlier version is kept at the size of the image
    @concurrent
    private nonisolated static func thumbnailToExport(of model: Models.Model, in directory: URL) async throws -> URL? {
        guard let thumbnail = existing(model.thumbnailURL).flatMap(thumbnail(ofImageAt:)) else { return nil }
        let url = directory.appending(path: Models.Model.thumbnailFileName)
        try FileManager.default.createDirectoryIfNeeded(at: directory)
        try thumbnail.write(to: url)
        return url
    }

    private nonisolated static func existing(_ url: URL) -> URL? {
        FileManager.default.fileExists(at: url) ? url : nil
    }

    /// Swaps the model file, such as for one edited in another app, keeping its name, thumbnail and setup.
    /// The thumbnail may be one the user picked, so the new file's own is used only when the model has none
    public func replaceModel(_ item: ModelItem, with source: URL) async throws {
        let model = item.model
        // In the library's directory, so that the swap is a rename on the same volume and a crash leaves nothing behind
        let staged = Models.makeStagingURL()
        do {
            let metadata = Task { await Self.loadMeta(from: source) }
            try await Self.copyModel(from: source, to: staged, in: Models.modelsDirectory)
            if FileManager.default.fileExists(at: model.modelURL) {
                _ = try FileManager.default.replaceItemAt(model.modelURL, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: model.modelURL)
            }
            Logger.log("Model file replaced: \(model.id)")
            if !FileManager.default.fileExists(at: model.thumbnailURL), let embedded = await metadata.value?.image,
               let image = await Self.thumbnail(ofImageData: embedded) {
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
        guard let imageData = Self.thumbnail(ofImageAt: imageURL) else {
            throw ModelManagerError.invalidImage
        }
        try saveThumbnail(imageData, for: item.model)
        updateThumbnail(for: item, image: imageData)
    }

    private func updateThumbnail(for item: ModelItem, image: Data) {
        guard let index = modelItems.index(ofId: item.id) else { return }
        modelItems[index].thumbnail = image
    }

    public func refresh() {
        validateModels()
    }

    private func validateModels() {
        let persistedModels = modelItems.map(\.model)
        modelItems = modelItems.map { item in
            var item = item
            item.status = FileManager.default.fileExists(at: item.model.modelURL) ? .valid : .missing
            return item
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
                modelItems[index].thumbnail = thumbnail
            }
        }
    }

    @concurrent
    private nonisolated static func loadThumbnails(of models: [Models.Model]) async -> [(UUID, Data?)] {
        models.map { ($0.id, $0.loadThumbnailData()) }
    }

    private func scanForNewModels() {
        guard FileManager.default.fileExists(at: Models.modelsDirectory) else { return }

        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: Models.modelsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )

            let existingNames = Set(modelItems.map(\.model.name) + Models.directoryNames(of: savedMeta.unreadableModels))

            for directory in contents {
                let name = directory.lastPathComponent
                guard name != Models.metaFileName, !existingNames.contains(name) else { continue }

                let modelFile = directory.appending(path: AppVariant.current.modelFileName)
                guard FileManager.default.fileExists(at: modelFile) else { continue }

                let createdAt = (try? modelFile.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
                // A model of this version is in a directory named after its ID, which the API and the last loaded model
                // still point at after the list is made again
                let id = UUID(uuidString: name).flatMap { modelItems.find(byId: $0) == nil ? $0 : nil } ?? UUID()
                let modelInfo = Models.Model(id: id, name: name, type: AppVariant.current.modelType, createdAt: createdAt)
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
        guard FileManager.default.fileExists(at: Models.metaURL) else { return }
        do {
            let data = try Data(contentsOf: Models.metaURL)
            // Read before the rest, so that a list of a newer version is never taken for a broken one
            let version = try JSONDecoder().decode(SetupFileHeader.self, from: data).version
            if version > Models.currentVersion {
                Logger.log("The model list of version \(version) is only read")
                isMetaReadOnly = true
            }
            let meta = try JSONDecoder().decode(Models.self, from: data)
            modelItems = meta.models.map { ModelItem(model: $0, status: .valid, thumbnail: nil) }
            lastLoadedModelId = meta.lastModelId
            savedMeta = meta
        } catch {
            Logger.error(error)
            // A list of a newer version stays as it is, for the version that wrote it
            guard !isMetaReadOnly else { return }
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
        guard !isMetaReadOnly else { return }
        try FileManager.default.createDirectoryIfNeeded(at: Models.modelsDirectory)
        var meta = savedMeta
        meta.models = models
        meta.lastModelId = lastModelId
        let data = try JSONEncoder().encode(SetupGenerator.Stamped(meta))
        try data.write(to: Models.metaURL, options: .atomic)
    }

    private func saveThumbnail(_ image: Data, for model: Models.Model) throws {
        try image.write(to: model.rootURL.appending(path: Models.Model.thumbnailFileName), options: .atomic)
    }
}

extension NSFileCoordinator {
    /// A file in iCloud Drive can be a placeholder; a coordinated read waits for the download,
    /// where a plain read fails with a timeout
    static func readItem<T>(at url: URL, _ read: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try read(url) }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let result else { throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url]) }
        return try result.get()
    }
}

public enum ModelManagerError: Error, Equatable {
    case modelURLNotFound
    case invalidImage
    case invalidModelDirectory
    case invalidModelFile
    case invalidPackageFile
    /// Written by a newer version of the app, or holding a kind of model this one cannot read
    case packageFromNewerApp
    case modelTooLarge
    /// `largest` names what takes up the most space in the setup
    case setupTooLarge(largest: String)
    /// A newer version of the app saved the model list, which this one only reads
    case modelListFromNewerApp
    case archiveHasNoModel
    case archiveTooLarge

    /// The file the user picked is the cause, not a bug
    public var isCausedByFile: Bool {
        switch self {
        case .invalidModelFile, .invalidPackageFile, .packageFromNewerApp, .modelTooLarge, .setupTooLarge,
             .archiveHasNoModel, .archiveTooLarge: true
        case .modelURLNotFound, .invalidImage, .invalidModelDirectory, .modelListFromNewerApp: false
        }
    }
}
