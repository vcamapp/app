import Foundation

public extension URL {
    /// Compares path components, not path strings: a string prefix also matches a sibling that merely
    /// shares it (scene 12 and scene 123), and a directory URL's trailing slash lets a name such as "."
    /// pass as the directory itself
    func isDescendant(of directory: URL) -> Bool {
        let root = directory.standardizedFileURL.pathComponents
        let target = standardizedFileURL.pathComponents
        return target.count > root.count && target.starts(with: root)
    }
}

public extension URL {
    static var applicationSupportDirectoryWithBundleID: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier!)
    }

    static var sceneMetadata: URL {
        applicationSupportDirectoryWithBundleID.appending(path: "scenes.json")
    }

    static var scenesDirectory: URL {
        applicationSupportDirectoryWithBundleID.appending(path: "scenes")
    }

    static func sceneRoot(sceneId id: Int32) -> URL {
        scenesDirectory.appending(path: "\(id)")
    }

    static func scene(sceneId id: Int32) -> URL {
        sceneRoot(sceneId: id).appending(path: "data")
    }

    static var motionsDirectory: URL {
        applicationSupportDirectoryWithBundleID.appending(path: "motions")
    }

    static var motionsManifest: URL {
        motionsDirectory.appending(path: "manifest.json")
    }

    static var motionFilesDirectory: URL {
        motionsDirectory.appending(path: "files")
    }

    static var shortcutMetadata: URL {
        applicationSupportDirectoryWithBundleID.appending(path: "shortcuts.json")
    }

    static var shortcutRootDirectory: URL {
        applicationSupportDirectoryWithBundleID.appending(path: "shortcuts")
    }

    static func shortcutDirectory(id: UUID) -> URL {
        shortcutRootDirectory.appending(path: id.uuidString)
    }

    static func shortcutData(id: UUID) -> URL {
        shortcutDirectory(id: id).appending(path: "data")
    }

    static func shortcutResourceDirectory(id: UUID) -> URL {
        shortcutDirectory(id: id).appending(path: "resources")
    }

    static func shortcutResourceActionDirectory(id: UUID, actionId: UUID) -> URL {
        shortcutDirectory(id: id).appending(path: "resources").appending(path: actionId.uuidString)
    }

    static func shortcutResource(id: UUID, actionId: UUID, name: String) -> URL {
        shortcutResourceActionDirectory(id: id, actionId: actionId).appending(path: name)
    }
}
