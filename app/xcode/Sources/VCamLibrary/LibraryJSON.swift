import struct VCamLogger.Logger

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The identifier of a library item: a UUID given on import that also names its directory.
/// A file name as the identifier breaks on two models with one name, on a rename, on a long name and on names that
/// differ only in case
public enum LibraryID {
    /// Lowercase, as it names a directory
    public static func make() -> String {
        UUID().uuidString.lowercased()
    }

    public static func isValid(_ id: String) -> Bool {
        UUID(uuidString: id) != nil
    }
}

public enum LibraryDisplayName {
    /// The name of the imported file without its extension
    public static func of(fileName: String) -> String {
        URL(filePath: fileName).deletingPathExtension().lastPathComponent
    }
}

/// Reads and writes a library's settings (`settings.json`) and meta (`meta.json`), in a form people can read
public enum LibraryJSON {
    public static let settingsFileName = "settings.json"
    /// Not in the form of an identifier (`LibraryID`), so it is not taken for an item's directory
    public static let metaFileName = "meta.json"

    /// nil when there is no file, when it is broken and when a newer app wrote it (`LibraryVersioned.currentVersion`).
    /// Reading such a file as defaults and writing it back would lose what it holds, so a caller that gets nil
    /// neither lists the item nor touches its files
    public static func read<T: LibraryVersioned>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            let settings = try JSONDecoder().decode(type, from: data)
            guard settings.version <= T.currentVersion else {
                Logger.log("\(url.path) was written by a newer app (version \(settings.version))")
                return nil
            }
            return settings
        } catch {
            Logger.log("failed to read \(url.path): \(error)")
            return nil
        }
    }

    public static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
