import SwiftUI
import AppKit
import VCamBridge
import VCamData
import VCamEntity
import VCamTracking
import VCamTrackingCore

public struct VCamSettingTrackingMappingEditorView: View {
    @State private var store = MappingDataStore()
    @Environment(UniState.self) private var uniState

    public init() {}

    public var body: some View {
        let supportsPerfectSyncMode = uniState.hasPerfectSyncBlendShape
        let activeMode = Tracking.shared.activeFaceMappingMode(hasPerfectSyncBlendShape: uniState.hasPerfectSyncBlendShape)

        NavigationStack {
            VStack(spacing: 0) {
                if store.isInitialized {
                    VCamSettingMappingTableView(
                        store: store,
                        hasBlendShapeNames: !uniState.avatarBlendShapeNames.isEmpty || !AvatarTrackingMappings.shared.outputs.isEmpty,
                        mappingsRevision: store.mappingsRevision
                    )
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                MappingEditorFooterView(activeMode: activeMode, showsModeInUse: supportsPerfectSyncMode)
            }
        }
        .task {
            store.initialize(blendShapeNames: uniState.blendShapeNames, supportsPerfectSyncMode: supportsPerfectSyncMode, activeMode: activeMode)
        }
        .onChange(of: uniState.blendShapeNames) { _, newValue in
            store.updateBlendShapeNames(newValue)
        }
        .onChange(of: uniState.hasPerfectSyncBlendShape) { _, isSupported in
            store.updatePerfectSyncSupport(isSupported)
        }
        .onChange(of: AvatarTrackingMappings.shared.requestedID, initial: true) { _, id in
            guard let id else { return }
            AvatarTrackingMappings.shared.requestedID = nil
            store.reveal(id)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    store.addMapping()
                } label: {
                    Image(systemName: "plus")
                }
            }

            if supportsPerfectSyncMode {
                ToolbarItem(placement: .automatic) {
                    Picker(.trackingMode, selection: $store.selectedMode) {
                        modeLabel(.perfectSync, activeMode: activeMode).tag(TrackingMode.perfectSync)
                        modeLabel(.blendShape, activeMode: activeMode).tag(TrackingMode.blendShape)
                    }
                    .pickerStyle(.segmented)
                }
            } else {
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed)
                }
            }

            ToolbarItem(placement: .automatic) {
                Menu {
                    MappingActionMenuContent(store: store)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
            }
        }
        .frame(minWidth: 840, minHeight: 400)
    }

    /// Marks the mode that actually receives the face data, which is decided by the loaded
    /// model and the face tracking method rather than by the selection
    private func modeLabel(_ mode: TrackingMode, activeMode: TrackingMode?) -> Text {
        // A segmented picker renders either text or an image per segment, so the mark is a glyph
        Text(verbatim: mode == activeMode ? "✓ \(mode.name)" : mode.name)
    }
}

private struct MappingActionMenuContent: View {
    let store: MappingDataStore

    var body: some View {
        let selectedIndices = store.selectedIndices

        Button {
            editSelectedBounds(for: .input)
        } label: {
            Image(systemName: "ruler")
            Text(.editInputBounds)
        }
        .disabled(selectedIndices.count != 1)

        Button {
            store.reverseDirection(.input, at: selectedIndices)
        } label: {
            Image(systemName: "arrow.left.arrow.right")
            Text(.reverseInputDirection)
        }
        .disabled(selectedIndices.isEmpty)

        Divider()

        Button {
            editSelectedBounds(for: .output)
        } label: {
            Image(systemName: "ruler")
            Text(.editOutputBounds)
        }
        .disabled(selectedIndices.count != 1)

        Button {
            store.reverseDirection(.output, at: selectedIndices)
        } label: {
            Image(systemName: "arrow.left.arrow.right")
            Text(.reverseOutputDirection)
        }
        .disabled(selectedIndices.isEmpty)

        Divider()

        Button {
            store.resetToDefault(at: selectedIndices)
        } label: {
            Image(systemName: "arrow.uturn.backward")
            Text(.resetToDefault)
        }
        .disabled(selectedIndices.isEmpty)

        Button(role: .destructive) {
            store.deleteMapping(at: selectedIndices)
        } label: {
            Image(systemName: "trash")
            Text(.delete)
        }
        .disabled(selectedIndices.isEmpty)

        Divider()

        Button(role: .destructive) {
            store.resetAllMappings()
        } label: {
            Image(systemName: "arrow.uturn.backward")
            Text(.resetAllToDefault)
        }
        .foregroundStyle(.red)
    }

    private func editSelectedBounds(for side: TrackingMappingEntry.Side) {
        guard store.selectedIndices.count == 1, let index = store.selectedIndices.first,
              index < store.mappings.count else { return }
        guard let bounds = MappingBoundsAlert.run(for: store.mappings[index], side: side) else { return }
        store.updateBounds(bounds, for: side, at: index)
    }
}

private struct MappingEditorFooterView: View {
    let activeMode: TrackingMode?
    /// The mode in use is only worth stating while both mapping sets are reachable
    let showsModeInUse: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack {
                Image(systemName: "info.circle")
                if RenderingFeature.supported.contains(.drivenParts) {
                    Text(.trackingMappingOnlyAvatarSaved)
                } else {
                    Text(.trackingMappingSaveComingSoon)
                }
            }
            Spacer()
            if showsModeInUse {
                if let activeMode {
                    Text(.trackingMappingModeInUse(activeMode.name))
                } else {
                    Text(.trackingMappingNoModeInUse)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal)
        .padding(.vertical, 4)
    }
}

extension VCamSettingTrackingMappingEditorView: MacWindow {
    public var windowTitle: String {
        String(localized: .trackingAdjustment)
    }

    public func configureWindow(_ window: NSWindow) -> NSWindow {
        window.styleMask.insert(.resizable)
        window.level = .floating
        return window
    }
}


// MARK: - Data Store

@MainActor
@Observable
final class MappingDataStore {
    var selectedMode: TrackingMode = .blendShape
    var selectedIndices = IndexSet()
    var mappingsRevision = 0
    private(set) var isInitialized = false

    private var blendShapeNames: [String] = []
    /// What a mapping can write to. The titles are not unique, as the user names the avatar's own
    var outputs: [(key: TrackingMappingEntry.OutputKey, title: String)] {
        let outputs = blendShapeNames.map { TrackingMappingEntry.OutputKey(key: $0) }.map { ($0, $0.localizedTitle) }
        return outputs + avatarMappings.outputs.map { (TrackingMappingEntry.OutputKey(key: $0.key, bounds: 0...1), $0.title) }
    }
    /// The mapping the table should select and scroll to
    private(set) var revealedID: UUID?

    @ObservationIgnored private let tracking: Tracking
    @ObservationIgnored private let avatarMappings: AvatarTrackingMappings

    init(tracking: Tracking = .shared, avatarMappings: AvatarTrackingMappings = .shared) {
        self.tracking = tracking
        self.avatarMappings = avatarMappings
    }

    var inputKeys: [TrackingMappingEntry.InputKey] {
        TrackingMappingEntry.availableInputKeys(for: selectedMode)
    }

    /// The mappings kept with the avatar come first, as the user's own can fill several screens
    var mappings: [TrackingMappingEntry] {
        avatarMappings.mappings[selectedMode] + tracking.mappings[selectedMode]
    }

    func isKeptWithAvatar(_ id: UUID) -> Bool {
        avatarMappings.mappings[selectedMode].contains { $0.id == id }
    }

    func initialize(blendShapeNames: [String], supportsPerfectSyncMode: Bool, activeMode: TrackingMode?) {
        guard !isInitialized else { return }

        updateBlendShapeNames(blendShapeNames)

        var modes: [TrackingMode] = [.blendShape]
        if supportsPerfectSyncMode {
            modes.append(.perfectSync)
        }
        if let activeMode, modes.contains(activeMode) {
            selectedMode = activeMode
        }
        if let revealedID {
            reveal(revealedID)
        }

        isInitialized = true
    }

    func updateBlendShapeNames(_ names: [String]) {
        blendShapeNames = names
    }

    func updatePerfectSyncSupport(_ isSupported: Bool) {
        if !isSupported && selectedMode == .perfectSync {
            selectedMode = .blendShape
            selectedIndices.removeAll()
        }
    }

    func reveal(_ id: UUID) {
        if !mappings.contains(where: { $0.id == id }) {
            selectedMode = selectedMode == .blendShape ? .perfectSync : .blendShape
        }
        revealedID = id
    }

    func didReveal() {
        revealedID = nil
    }

    func addMapping() {
        let input = inputKeys.first ?? TrackingMappingEntry.DefaultMappingDefinition.posX.inputKey
        tracking.addMapping(.init(input: input, outputKey: .empty), for: selectedMode)
        mappingsRevision &+= 1
    }

    func deleteMapping(at indices: IndexSet) {
        let ids = mappingIDs(at: indices)
        guard !ids.isEmpty else { return }
        let avatarIDs = ids.filter(isKeptWithAvatar)
        let own = tracking.mappings[selectedMode]
        tracking.deleteMappings(at: IndexSet(own.indices.filter { ids.contains(own[$0].id) }), for: selectedMode)
        if !avatarIDs.isEmpty {
            avatarMappings.remove(avatarIDs)
        }
        mappingsRevision &+= 1
    }

    func reverseDirection(_ side: TrackingMappingEntry.Side, at indices: IndexSet) {
        update(at: indices) { $0.reverseDirection(side) }
    }

    func updateBounds(_ bounds: ClosedRange<Float>, for side: TrackingMappingEntry.Side, at index: Int) {
        update(at: IndexSet(integer: index)) { $0.updateBounds(bounds, for: side) }
    }

    func resetToDefault(at indices: IndexSet) {
        let mode = selectedMode
        update(at: indices) { [avatarMappings] entry in
            entry.resetToDefault(for: mode)
            if avatarMappings.keeps(entry.outputKey.key) {
                entry.outputKey = .init(key: entry.outputKey.key, bounds: 0...1)
            }
        }
    }

    private func update(at indices: IndexSet, _ body: (inout TrackingMappingEntry) -> Void) {
        let ids = mappingIDs(at: indices)
        guard !ids.isEmpty else { return }
        updateMappings(ids: ids, body)
        mappingsRevision &+= 1
    }

    private func mappingIDs(at indices: IndexSet) -> Set<UUID> {
        let mappings = mappings
        return Set(indices.filter(mappings.indices.contains).map { mappings[$0].id })
    }

    /// A mapping is kept with the avatar exactly while it writes to an output only the avatar has
    func updateMappings(ids: Set<UUID>, _ body: (inout TrackingMappingEntry) -> Void) {
        var own = tracking.mappings[selectedMode]
        var saved: [TrackingMappingEntry] = []
        var removedIDs: Set<UUID> = []
        for var entry in mappings where ids.contains(entry.id) {
            let previousOutput = entry.outputKey.key
            body(&entry)

            let ownIndex = own.firstIndex { $0.id == entry.id }
            let isKept = entry.outputKey.key == previousOutput ? ownIndex == nil : avatarMappings.keeps(entry.outputKey.key)
            switch (ownIndex, isKept) {
            case (let ownIndex?, false):
                own[ownIndex] = entry
            case (let ownIndex?, true):
                own.remove(at: ownIndex)
                saved.append(entry)
            case (nil, true):
                saved.append(entry)
            case (nil, false):
                removedIDs.insert(entry.id)
                own.append(entry)
            }
        }
        if !removedIDs.isEmpty {
            avatarMappings.remove(removedIDs)
        }
        if own != tracking.mappings[selectedMode] {
            tracking.mappings[selectedMode] = own
            tracking.applyMappings(for: selectedMode)
        }
        if !saved.isEmpty {
            avatarMappings.save(saved, selectedMode)
        }
    }

    func resetAllMappings() {
        tracking.resetMappings(for: selectedMode)
        mappingsRevision &+= 1
    }
}

#if DEBUG

#Preview {
    MappingEditorPreview()
}

/// Mocks a loaded model that supports Perfect Sync, which is what makes the mode picker appear
private struct MappingEditorPreview: View {
    init() {
        Tracking.shared.mappings.perfectSync = TrackingMappingEntry.defaultMappings(for: .perfectSync)
    }

    var body: some View {
        VCamSettingTrackingMappingEditorView()
            .environment(UniState.preview(hasPerfectSyncBlendShape: true))
    }
}

#endif
