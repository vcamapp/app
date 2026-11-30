import Foundation
import VCamEntity
import VCamTrackingCore

public struct Models: Codable, Sendable {
    /// Raised only for a change that skipping the unknown items would misread, as in the setup files
    static let currentVersion = 1
    /// Models that a newer version added and this one cannot read, such as of a newer type, stay out of the list and
    /// are written back where they were, so that going back to an older version loses neither them nor the others
    private var modelArray = SetupArray<Model>()
    var lastModelId: UUID?
    var extras: [String: SetupJSON] = [:]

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

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version, models, lastModelId
    }

    /// `version` and `requires` are checked apart (``SetupFileHeader``), so that the list of a newer version is still
    /// shown, though never written
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modelArray = try container.decode(SetupArray<Model>.self, forKey: .models)
        lastModelId = try container.decodeIfPresent(UUID.self, forKey: .lastModelId)
        extras = try SetupExtras.decode(from: decoder, known: CodingKeys.allCases.map(\.stringValue), checksRequirements: false, isFile: true)
    }

    public func encode(to encoder: any Encoder) throws {
        try SetupExtras.encode(extras, to: encoder)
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

        /// Items a newer version added, written back as they were
        var extras: [String: SetupJSON] = [:]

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

        private enum CodingKeys: String, CodingKey, CaseIterable {
            case id, name, displayName, type, createdAt
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
            type = try container.decode(ModelType.self, forKey: .type)
            createdAt = try container.decode(Date.self, forKey: .createdAt)
            extras = try SetupExtras.decode(from: decoder, known: CodingKeys.allCases.map(\.stringValue))
        }

        public func encode(to encoder: any Encoder) throws {
            try SetupExtras.encode(extras, to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(name, forKey: .name)
            try container.encodeIfPresent(displayName, forKey: .displayName)
            try container.encode(type, forKey: .type)
            try container.encode(createdAt, forKey: .createdAt)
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
