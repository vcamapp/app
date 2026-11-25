import AppKit
import UniformTypeIdentifiers
import VCamData

public enum FileUtility {
    public enum FileType: Int {
        case vrm
        case model
        case image
        case imageOrVideo
        case html
        case motion
    }

    @MainActor
    public static func openFile(type: FileType) -> URL? {
        switch type {
        case .vrm:
            return openFile(withExtensions: ["vrm"] + [ModelManager.packageFormat?.fileExtension].compactMap(\.self))
        case .model:
            return openFile(with: [] as [UTType])
        case .image:
            return openFile(with: [.image])
        case .imageOrVideo:
            return openFile(with: [.image, .movie])
        case .html:
            return openFile(with: [.html])
        case .motion:
            return openFile(withExtensions: MotionLibrary.shared.importableFileExtensions)
        }
    }

    @MainActor
    public static func saveFile(defaultName: String, fileExtension: String) -> URL? {
        let savePanel = NSSavePanel()
        savePanel.canCreateDirectories = true
        if let type = UTType(filenameExtension: fileExtension) {
            // The panel appends the extension, so the filename must not include it
            savePanel.allowedContentTypes = [type]
            savePanel.nameFieldStringValue = defaultName
        } else {
            savePanel.nameFieldStringValue = "\(defaultName).\(fileExtension)"
        }
        savePanel.runModal()
        return savePanel.url
    }

    @MainActor
    public static func pickDirectory(canCreateDirectories: Bool = true) -> URL? {
        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = true
        openPanel.canCreateDirectories = canCreateDirectories
        openPanel.canChooseFiles = false
        openPanel.runModal()
        return openPanel.url
    }

    @MainActor
    private static func makeOpenSingleFilePanel() -> NSOpenPanel {
        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canCreateDirectories = false
        openPanel.canChooseFiles = true
        return openPanel
    }

    @MainActor
    private static func openFile(with types: [UTType]) -> URL? {
        let openPanel = makeOpenSingleFilePanel()
        openPanel.allowedContentTypes = types
        openPanel.runModal()
        return openPanel.url
    }

    @MainActor
    public static func openFile(withExtensions extensions: [String]) -> URL? {
        openFile(with: extensions.compactMap { UTType(filenameExtension: $0) })
    }
}
