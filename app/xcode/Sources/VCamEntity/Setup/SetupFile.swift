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
    /// A newer version of the app wrote it with features this one does not know (``SetupRequirementError``)
    case unsupportedFeatures([String])
    case invalidFile(String)
}

public extension SetupFile {
    /// The file in `directory`, or nil when there is none
    static func read(in directory: URL) throws(SetupFileError) -> Self? {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            let header = try JSONDecoder().decode(SetupFileHeader.self, from: data)
            if let error = header.error(currentVersion: currentVersion) { throw error }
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

/// What decides whether a file can be read at all, read before the rest, so that a file of a newer version is never
/// taken for a broken one whatever the rest of it looks like
public struct SetupFileHeader: Decodable, Sendable {
    /// A file without `version`, such as one written by hand, reads as the first version
    public let version: Int
    public let requirements: [String]

    private enum CodingKeys: String, CodingKey {
        case version
    }

    public init(from decoder: any Decoder) throws {
        version = (try? decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Int.self, forKey: .version)) ?? 1
        requirements = SetupExtras.requirements(in: decoder)
    }

    /// Why this version cannot read the file, or nil when it can
    public func error(currentVersion: Int) -> SetupFileError? {
        if version > currentVersion { return .unsupportedVersion(version) }
        if !requirements.isEmpty { return .unsupportedFeatures(requirements) }
        return nil
    }
}
