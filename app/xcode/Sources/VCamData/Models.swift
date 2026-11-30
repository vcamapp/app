import Foundation
import VCamEntity
import VCamTrackingCore

public struct Models: Codable, Sendable {
    /// Raised for a change that an older version would misread, or lose by writing the list in its own form
    static let currentVersion = 1
    /// Models that a newer version added and this one cannot read, such as of a newer type, stay out of the list and
    /// are written back where they were, so that going back to an older version loses neither them nor the others
    private var modelArray = SetupArray<Model>()
    var lastModelId: UUID?

    var models: [Model] {
        get { modelArray.elements }
        set { modelArray.elements = newValue }
    }

    var unreadableModels: [SetupJSON] { modelArray.unreadableElements }

    static let empty = Models(models: [], lastModelId: nil)

    init(models: [Model], lastModelId: UUID?) {
        modelArray = SetupArray(models)
        self.lastModelId = lastModelId
    }

    private enum CodingKeys: String, CodingKey {
        case version, models, lastModelId
    }

    /// `version` is checked apart, so that the list of a newer version is still shown, though never written
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modelArray = try container.decode(SetupArray<Model>.self, forKey: .models)
        lastModelId = try container.decodeIfPresent(UUID.self, forKey: .lastModelId)
    }

    public func encode(to encoder: any Encoder) throws {
        try SetupGenerator.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .version)
        try container.encode(modelArray, forKey: .models)
        try container.encodeIfPresent(lastModelId, forKey: .lastModelId)
    }

    /// The directory names of models that could not be read, which the scan must not take for new models
    static func directoryNames(of unreadableModels: [SetupJSON]) -> [String] {
        unreadableModels.compactMap { model in
            if case .object(let fields) = model, case .string(let name)? = fields["name"] { name } else { nil }
        }
    }

    public static var modelsDirectory: URL {
        .applicationSupportDirectoryWithBundleID.appending(path: "models")
    }

    public static let metaFileName = "meta.json"

    public static var metaURL: URL {
        modelsDirectory.appending(path: metaFileName)
    }

    public static func modelDirectory(ofName name: String) -> URL {
        modelsDirectory.appending(path: name)
    }

    /// Where what is set up for the model is kept, or nil for a file outside the library,
    /// as the folder next to it can be anything
    public static func setupDirectory(forModelAt url: URL) -> URL? {
        let directory = url.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().standardizedFileURL.pathComponents
                == modelsDirectory.standardizedFileURL.pathComponents else { return nil }
        return setupDirectory(ofName: directory.lastPathComponent)
    }

    fileprivate static func setupDirectory(ofName name: String) -> URL {
        modelDirectory(ofName: name).appending(path: setupDirectoryName)
    }

    static let setupDirectoryName = "setup"

    /// Hidden, so that a model left half made by a crash is never taken for one by any version's scan
    static let stagingPrefix = ".staging-"

    /// Where a model is put together before it is moved into the library in one step
    static func makeStagingURL() -> URL {
        modelsDirectory.appending(path: stagingPrefix + UUID().uuidString)
    }

    public struct Model: Identifiable, Codable, Equatable, Hashable, Sendable {
        public let id: UUID
        public var name: String
        public var displayName: String?
        public let type: ModelType
        public let createdAt: Date

        public init(
            id: UUID = UUID(),
            name: String,
            displayName: String? = nil,
            type: ModelType,
            createdAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.displayName = displayName
            self.type = type
            self.createdAt = createdAt
        }

        public var localizedName: String {
            displayName ?? name
        }
    }
}

public struct ModelItem: Identifiable, Hashable, Sendable {
    public let model: Models.Model
    public var status: ModelStatus
    public var thumbnail: Data?

    public var id: UUID { model.id }

    public enum ModelStatus: String, Hashable, Sendable {
        case valid
        case missing
    }
}

extension Models.Model {
    static var thumbnailFileName: String { "thumbnail.png" }

    public var rootURL: URL {
        Models.modelDirectory(ofName: name)
    }

    public var modelURL: URL {
        rootURL.appending(path: AppVariant.current.modelFileName)
    }

    /// What was set up for this model and travels with it
    var setupURL: URL {
        Models.setupDirectory(ofName: name)
    }

    public var thumbnailURL: URL {
        rootURL.appending(path: Self.thumbnailFileName)
    }

    public func loadThumbnailData() -> Data? {
        try? Data(contentsOf: thumbnailURL)
    }
}
