import Foundation

/// Where a Live2D model is among the files the user picked: the folder of its model3.json.
/// A downloaded model is often picked as the whole folder it came in, with its model3.json a folder or two below
package enum Live2DModelLocation {
    /// How many folders below the picked one are searched, so that picking a folder such as the home folder
    /// does not walk through everything in it
    static let searchedDepth = 3

    /// The shallowest `*.model3.json` in the folder, or the file itself when it is one.
    /// Of several at the same depth, the first by name
    package static func settingURL(in url: URL) throws -> URL {
        guard try isDirectory(url) else {
            guard isSetting(url) else { throw ModelManagerError.invalidModelFile }
            return url
        }
        var folders = [url]
        for depth in 0...searchedDepth {
            var settings: [URL] = []
            var subfolders: [URL] = []
            for folder in folders {
                // A folder below the picked one that can't be read, such as one macOS protects, is passed over
                let contents = depth == 0 ? try Self.contents(of: folder) : (try? Self.contents(of: folder)) ?? []
                for item in contents {
                    if isSetting(item) {
                        settings.append(item)
                    } else if (try? isDirectory(item)) == true {
                        subfolders.append(item)
                    }
                }
            }
            if let setting = settings.min(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                return setting
            }
            folders = subfolders
        }
        throw ModelManagerError.invalidModelFile
    }

    private static func isSetting(_ url: URL) -> Bool {
        url.lastPathComponent.hasSuffix(".model3.json")
    }

    /// A package such as a photo library is a file to the user, so it is not looked into
    private static func isDirectory(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values.isDirectory == true && values.isPackage != true
    }

    private static func contents(of folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles]
        )
    }
}
