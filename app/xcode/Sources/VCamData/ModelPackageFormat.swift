import Foundation

/// A single file holding a model together with the setup that travels with it
public struct ModelPackageFormat: Sendable {
    public struct Contents: Sendable {
        public let modelURL: URL
        public let name: String?
        public let thumbnailURL: URL?
        public let setupURL: URL?

        public init(modelURL: URL, name: String?, thumbnailURL: URL?, setupURL: URL?) {
            self.modelURL = modelURL
            self.name = name
            self.thumbnailURL = thumbnailURL
            self.setupURL = setupURL
        }
    }

    let importFormat: ModelImportFormat
    let write: @Sendable (_ contents: Contents, _ package: URL) throws -> Void
    /// Whether the package will also hold accessories the user added, given the model's setup directory
    public let containsAccessories: @Sendable (_ setupURL: URL) -> Bool

    public var fileExtension: String { importFormat.fileExtension }

    public init(
        fileExtension: String,
        containsAccessories: @escaping @Sendable (_ setupURL: URL) -> Bool = { _ in false },
        extract: @escaping @Sendable (_ package: URL, _ directory: URL) throws -> Contents,
        write: @escaping @Sendable (_ contents: Contents, _ package: URL) throws -> Void
    ) {
        importFormat = ModelImportFormat(fileExtension: fileExtension, extract: extract)
        self.containsAccessories = containsAccessories
        self.write = write
    }

    /// Writing a model takes long enough to freeze the UI
    @concurrent
    nonisolated func package(_ contents: Contents, to destination: URL) async throws {
        try write(contents, destination)
    }
}

/// A file a model is taken out of when it is added, such as an archive holding one
public struct ModelImportFormat: Sendable {
    public let fileExtension: String
    let extract: @Sendable (_ file: URL, _ directory: URL) throws -> ModelPackageFormat.Contents

    /// - Parameter extract: Puts the model in the directory, which is removed once the model is added
    public init(
        fileExtension: String,
        extract: @escaping @Sendable (_ file: URL, _ directory: URL) throws -> ModelPackageFormat.Contents
    ) {
        self.fileExtension = fileExtension
        self.extract = extract
    }

    /// Reading a model takes long enough to freeze the UI
    @concurrent
    nonisolated func contents(of url: URL, extractedTo directory: URL) async throws -> ModelPackageFormat.Contents {
        try NSFileCoordinator.readItem(at: url) { try extract($0, directory) }
    }
}
