#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A file of settings for one feature
public protocol SetupFile: SetupObject, Sendable, Equatable {
    static var fileName: String { get }
    /// Raised only for a change that skipping the unknown parts would misread. Each file has its own
    static var currentVersion: Int { get }
    var version: Int { get set }
    var isEmpty: Bool { get }
}

public enum SetupFileError: Error, Sendable, Equatable {
    /// A newer version of the app wrote it
    case unsupportedVersion(Int)
    case invalidFile(String)
}

public extension SetupFile {
    /// The file in `directory`, or nil when there is none
    static func read(in directory: URL) throws(SetupFileError) -> Self? {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            // A file without `version`, such as one written by hand, reads as the first version
            let version = try JSONDecoder().decode(FileHeader.self, from: data).version ?? 1
            guard version <= currentVersion else { throw SetupFileError.unsupportedVersion(version) }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch let error as SetupFileError {
            throw error
        } catch {
            throw .invalidFile(String(describing: error))
        }
    }

    /// Writes the file into `directory`, or removes it once nothing is left to keep
    func write(to directory: URL) throws {
        let url = directory.appendingPathComponent(Self.fileName)
        guard !isEmpty else {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Values read from an older version are written in the form of this one
        var file = self
        file.version = Self.currentVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(file).write(to: url, options: .atomic)
    }
}

private struct FileHeader: Codable {
    var version: Int?
}
