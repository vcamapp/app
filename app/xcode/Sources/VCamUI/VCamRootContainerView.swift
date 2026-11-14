import AppKit
import SwiftUI
import VCamControl
import VCamData
import VCamEntity
import VCamLogger

public final class VCamRootContainerView: NSView {
    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        setAccessibilityIdentifier("VCamRootContainerView")
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func addFilledView<Content: View>(_ view: Content) {
        let rootView = NSHostingView(rootView: view)
        addSubview(rootView)
        rootView.fillToParent(self)
    }
}

public extension VCamRootContainerView {
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let url = url(for: sender), FileType(url: url) != nil else {
            return [] // NSDragOperationNone
        }

        return .copy
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let url = url(for: sender), let type = FileType(url: url) else {
            return false
        }

        switch type {
        case .model:
            loadAvatar(from: url)
        case .imageOrVideo:
            AddableSceneObject.addImageOrVideo(url: url)
        case .html:
            NSApp.activate() // To present the sheet, the window must be activated.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                WebRenderer.showPreferencesForAdding(path: url.absoluteString)
            }
        }
        return true
    }

    /// Dropped models are registered to the library first so that they behave
    /// exactly like the ones loaded from the model list
    private func loadAvatar(from url: URL) {
        Task {
            let item: ModelItem
            do {
                item = try await ModelManager.shared.saveModel(from: url)
            } catch {
                Logger.error(error)
                VCamAlert.showError(title: String(localized: .failedToAddModel), message: error.localizedDescription)
                return
            }
            do {
                try AvatarControl.load(item)
            } catch {
                Logger.error(error)
            }
        }
    }

    func url(for info: any NSDraggingInfo) -> URL? {
        guard let url = NSURL(from: info.draggingPasteboard) as URL? else {
            return nil
        }
        return url
    }

    enum FileType {
        case model
        case imageOrVideo
        case html

        public init?(url: URL) {
            // A model that is a directory has no extension to tell it by, so it is matched first
            var isDirectory: ObjCBool = false
            if AppVariant.current.isModelDirectory,
               FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory), isDirectory.boolValue {
                self = .model
                return
            }
            switch url.pathExtension.lowercased() {
            case "vrm":
                self = .model
            case "png", "jpeg", "jpg", "tiff", "tif", "tga", "bmp":
                self = .imageOrVideo
            case "html", "htm":
                self = .html
            default:
                guard AddableSceneObject.isVideoFile(url) else { return nil }
                self = .imageOrVideo
            }
        }
    }
}
