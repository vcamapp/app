import AppKit
import SwiftUI
import VCamEntity
import VCamBridge
import VCamControl
import VCamData

public struct VCamMainObjectListView: View {
    public init() {}

    @Environment(UniState.self) private var uniState
    @Bindable private var objectManager = SceneObjectManager.shared

    @State private var editingId: Int32?
    @State private var renameTask: Task<Void, Never>?
    @State private var lastClick: (id: Int32, date: Date)?

    var selectedIdBinding: Binding<Int32?> {
        @Bindable var state = uniState
        return $state.objectSelected.map(get: { $0 == -1 ? nil : $0 }, set: { $0 ?? -1 })
    }

    public var body: some View {
        let selectedId = selectedIdBinding.wrappedValue
        GroupBox {
            List(selection: selectedIdBinding) {
                ForEach($objectManager.objects) { $object in
                    TextFieldListRow(
                        id: object.id,
                        text: .init(value: object.name, set: {
                            // Workaround for this bug: https://www.reddit.com/r/SwiftUI/comments/11gujra/swiftui_bug_deleting_an_object_while_the/
                            // Do not use `$object.name`
                            object.name = $0
                        }),
                        placeholder: object.type.localizedName,
                        editingId: $editingId,
                        selectedId: selectedId,
                        onClick: { isSelected in handleClick(on: object, isSelected: isSelected) }
                    )
                    .opacity(object.isHidden ? 0.5 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .trailing) {
                        if object.isLocked {
                            Image(systemName: "lock")
                        }
                    }
                    .tag(object.id)
                }
                .onMove { source, destination in
                    objectManager.move(fromOffsets: source, toOffset: destination)
                }
                .listRowSeparator(.hidden)
            }
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Int32.self) { ids in
                if let object = ids.first.flatMap(objectManager.objects.find(byId:)) {
                    SceneObjectMenuItems(object: object) {
                        editingId = object.id
                    }
                }
            } primaryAction: { ids in
                // Only ever the empty space beside the row: `handleClick` has the rest
                guard let object = ids.first.flatMap(objectManager.objects.find(byId:)) else { return }
                openEditor(of: object)
            }

            VCamMainObjectListBottomBar(selectedId: selectedId)
        } label: {
            Text(.object)
        }
        .onReceive(NotificationCenter.default.publisher(for: .unfocusObject)) { _ in
            selectedIdBinding.wrappedValue = nil
        }
    }

    /// Renaming and opening the editor are told apart by timing alone, the way Finder does:
    /// a `TapGesture(count: 2)` would hold back the click the list selects rows with, and the
    /// list's own `primaryAction` never fires over the row's content.
    private func handleClick(on object: SceneObject, isSelected: Bool) {
        renameTask?.cancel()
        let now = Date()

        if let last = lastClick, last.id == object.id, now.timeIntervalSince(last.date) < NSEvent.doubleClickInterval {
            // Ends the sequence so that a third click doesn't open the editor again
            lastClick = nil
            openEditor(of: object)
            return
        }
        lastClick = (object.id, now)

        // The click above never reaches the list, so the row is selected here instead
        guard isSelected else {
            selectedIdBinding.wrappedValue = object.id
            return
        }
        renameTask = Task {
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            guard !Task.isCancelled else { return }
            editingId = object.id
        }
    }

    private func openEditor(of object: SceneObject) {
        guard editingId == nil, !object.isLocked else { return }
        sceneObjectEditor(for: object)?()
    }
}

private struct VCamMainObjectListAddButton: View {
    @Bindable private var pasteboard = PasteboardObserver.shared

    var body: some View {
        Menu {
            if let url = pasteboard.imageURL {
                Button {
                    AddableSceneObject.addImageOrVideo(url: url)
                } label: {
                    Image(systemName: "photo")
                    Text(.clipboard)
                }
            }
            ForEach(AddableSceneObject.available, id: \.self) { object in
                if object.startsNewSection {
                    Divider()
                }
                Button {
                    object.perform()
                } label: {
                    Image(systemName: object.systemImage)
                    Text(object.shortTitle)
                }
            }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .contentShape(Rectangle())
        .fixedSize()
    }
}

private struct VCamMainObjectListBottomBar: View {
    let selectedId: Int32?

    @Bindable private var objectManager = SceneObjectManager.shared

    var body: some View {
        ListToolbar(isActionDisabled: selectedId == nil) {
            VCamMainObjectListAddButton()
        } remove: {
            let isLocked = selectedId.flatMap(objectManager.objects.find(byId:))?.isLocked ?? false
            if selectedId == SceneObject.avatarID {
                Button {
                    Task {
                        await CameraControl.resetCameraByUser()
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(isLocked)
            } else {
                ListRemoveButton {
                    if let selectedId = selectedId {
                        objectManager.remove(byId: selectedId)
                    }
                }
                .disabled(isLocked || !objectManager.canRemove(byId: selectedId ?? -1))
            }
        } moveUp: {
            if let selectedId = selectedId {
                objectManager.move(byId: selectedId, up: false)
            }
        } moveDown: {
            if let selectedId = selectedId {
                objectManager.move(byId: selectedId, up: true)
            }
        }
    }
}

private struct EditSceneObjectButton: View {
    var key: LocalizedStringResource = .edit
    let isLocked: Bool
    let action: () -> Void
    var body: some View {
        Button {
            action()
        } label: {
            Image(systemName: "pencil")
            Text(key)
        }
        .disabled(isLocked)
    }
}

private struct FilterSceneObjectButton: View {
    let object: SceneObject
    var body: some View {
        Button {
            Task { @MainActor in
                let image = await RenderTextureManager.shared.drawer(id: object.id)?.croppedSnapshot() ?? .init()
                // Read when tapped: the cached context menu can outlive a filter change, so the object it was built
                // with would show a stale filter list
                let configuration = SceneObjectManager.shared.object(byId: object.id)?.filter
                showImageFilterView(image: image, configuration: configuration) { filter in
                    SceneObjectManager.shared.setFilter(filter, id: object.id)
                }
            }
        } label: {
            Image(systemName: "wand.and.stars")
            Text(.filter)
        }
        .disabled(object.isLocked)
    }
}

private struct HideSceneObjectButton: View {
    let object: SceneObject

    var body: some View {
        Button(role: .destructive) {
            SceneObjectManager.shared.setHidden(!object.isHidden, id: object.id)
        } label: {
            Image(systemName: "eye")
                .symbolVariant(object.isHidden ? .none : .slash)
            Text(object.isHidden ? .show : .hide)
        }
    }
}

private struct LockSceneObjectButton: View {
    let object: SceneObject

    var body: some View {
        Button(role: .destructive) {
            SceneObjectManager.shared.setLocked(!object.isLocked, id: object.id)
        } label: {
            Image(systemName: "lock")
                .symbolVariant(object.isLocked ? .slash : .none)
            Text(object.isLocked ? .unlock : .lock)
        }
    }
}

private struct SceneObjectMenuItems: View {
    let object: SceneObject
    let rename: () -> Void

    var body: some View {
        commonHeaderItems
        typeItems
    }

    @ViewBuilder
    private var commonHeaderItems: some View {
        Button {
            rename()
        } label: {
            Image(systemName: "character.cursor.ibeam")
            Text(.rename)
        }
        HideSceneObjectButton(object: object)
        LockSceneObjectButton(object: object)
        Divider()
    }

    @ViewBuilder
    private var typeItems: some View {
        switch object.type {
        case .avatar:
            editButton
            Divider()
            Button {
                Task {
                    await CameraControl.resetCameraByUser()
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                Text(.moveInitialPosition)
            }
        case .image:
            Button {
                setAsBackground()
            } label: {
                Image(systemName: "person.and.background.dotted")
                Text(.setAsBackground)
            }
            Divider()
            editButton
            filterAndFooterItems
        case .video:
            Toggle(isOn: .init(
                get: { currentVideo?.isLooping ?? false },
                set: { SceneObjectManager.shared.setVideoOptions(id: object.id, isLooping: $0) }
            )) {
                Text(.loopPlayback)
            }
            Toggle(isOn: .init(
                get: { currentVideo?.isMuted ?? false },
                set: { SceneObjectManager.shared.setVideoOptions(id: object.id, isMuted: $0) }
            )) {
                Text(.muteVideo)
            }
            filterAndFooterItems
        case .screen, .captureDevice:
            editButton
            filterAndFooterItems
        case .web:
            editButton
            Button {
                guard let renderer = RenderTextureManager.shared.drawer(id: object.id) as? WebRenderer else { return }
                renderer.showWindow()
            } label: {
                Image(systemName: "network")
                Text(.interact)
            }
            filterAndFooterItems
        case .text:
            editButton
            Divider()
            footerItems
        case .wind:
            EditSceneObjectButton(key: .changeWindDirection, isLocked: object.isLocked) {
                SceneObjectManager.shared.mutate(id: object.id) { $0.type = .randomWind }
                SceneObjectManager.shared.configure(object.id)
            }
            Divider()
            footerItems
        }
    }

    private var editButton: some View {
        EditSceneObjectButton(isLocked: object.isLocked) {
            sceneObjectEditor(for: object)?()
        }
    }

    @ViewBuilder
    private var filterAndFooterItems: some View {
        FilterSceneObjectButton(object: object)
        Divider()
        footerItems
    }

    @ViewBuilder
    private var footerItems: some View {
        DuplicateMenuButton {
            Task {
                await SceneObjectManager.shared.duplicate(id: object.id)
            }
        }
        DeleteMenuButton(isDisabled: object.isLocked) {
            SceneObjectManager.shared.remove(byId: object.id)
        }
    }

    /// Read when shown, as the cached context menu can outlive a change of the options
    private var currentVideo: VCamScene.Video? {
        guard case let .video(_, video) = SceneObjectManager.shared.object(byId: object.id)?.type else { return nil }
        return video
    }

    private func setAsBackground() {
        guard let size = SceneObjectManager.shared.object(byId: object.id)?.placement?.size else { return }
        let coveringSize: CGSize = size.width > size.height
            ? .init(width: size.width / size.height, height: 1)
            : .init(width: 1, height: size.height / size.width)
        SceneObjectManager.shared.mutate(id: object.id) {
            $0.placement = .init(origin: .zero, size: coveringSize)
            $0.isLocked = true
        }
        SceneObjectManager.shared.configure(object.id)
        SceneObjectManager.shared.moveToBack(id: object.id)
    }
}

/// The editors read the object when they open: the cached context menu can outlive an edit, so the object it was
/// built with would open them on what the edit replaced
@MainActor
private func sceneObjectEditor(for object: SceneObject) -> (() -> Void)? {
    switch object.type {
    case .avatar:
        return MacWindowManager.shared.openAvatarEditor
    case .image:
        return {
            guard let url = FileUtility.openFile(type: .image) else { return }
            do {
                try SceneObjectManager.shared.replaceImage(url: url, id: object.id)
            } catch {
                VCamAlert.showError(title: String(localized: .failedToAddImage), message: error.localizedDescription)
            }
        }
    case .video:
        return nil
    case .screen:
        return {
            showScreenRecorderPreferenceView { recorder in
                SceneObjectManager.shared.replaceScreenCapture(recorder, id: object.id)
            }
        }
    case .captureDevice:
        return {
            CaptureDeviceRenderer.selectDevice { drawer in
                SceneObjectManager.shared.replaceVideoCapture(drawer, id: object.id)
            }
        }
    case .web:
        return {
            guard case let .web(web) = SceneObjectManager.shared.object(byId: object.id)?.type else { return }
            WebRenderer.showPreferences(url: web.url?.absoluteString, bookmarkData: web.path, width: Int(web.texture.width), height: Int(web.texture.height), fps: web.fps, css: web.css, js: web.js) { renderer in
                SceneObjectManager.shared.replaceWeb(renderer, id: object.id)
            }
        }
    case .text:
        return {
            guard case let .text(text) = SceneObjectManager.shared.object(byId: object.id)?.type else { return }
            TextRenderer.showPreferences(
                configuration: text.configuration,
                resetConfiguration: TextObjectPreset.textDefault
            ) { configuration in
                SceneObjectManager.shared.updateText(configuration, id: object.id)
            }
        }
    case .wind:
        // Changing the direction happens on the spot, so there is no editor to open
        return nil
    }
}

#Preview {
    VCamMainObjectListView()
}
