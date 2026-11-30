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
                MappingEditorFooterView(
                    activeMode: activeMode, showsModeInUse: supportsPerfectSyncMode,
                    isSavingDisabled: Tracking.shared.isMappingsFileUnreadable)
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
        .onChange(of: AvatarTrackingMappings.shared.mappings.map(\.id), initial: true) {
            store.separateRowIDs()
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
              let current = store.bounds(for: side, at: index),
              let bounds = MappingBoundsAlert.run(bounds: current, side: side) else { return }
        store.updateBounds(bounds, for: side, at: index)
    }
}

private struct MappingEditorFooterView: View {
    let activeMode: TrackingMode?
    /// The mode in use is only worth stating while both mapping sets are reachable
    let showsModeInUse: Bool
    let isSavingDisabled: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isSavingDisabled {
                Label(.trackingMappingSavedFileUnreadable, systemImage: "exclamationmark.triangle")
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
    var outputs: [(key: String, title: String)] {
        blendShapeNames.map { ($0, TrackingMappingEntry.localizedTitle(of: $0)) } + avatarMappings.outputs.map { ($0.key, $0.title) }
    }
    /// The mapping the table should select and scroll to
    private(set) var revealedID: UUID?

    @ObservationIgnored private let tracking: Tracking
    @ObservationIgnored private let avatarMappings: AvatarTrackingMappings

    init(tracking: Tracking = .shared, avatarMappings: AvatarTrackingMappings = .shared) {
        self.tracking = tracking
        self.avatarMappings = avatarMappings
    }

    var inputKeys: [String] {
        TrackingMappingEntry.availableInputKeys(for: selectedMode).map(\.key)
    }

    /// The mappings kept with the avatar come first, as the user's own can fill several screens. The rows are told apart
    /// by their IDs, so a user's row that shares one with the avatar's stays out until ``separateRowIDs()`` gives it another
    var mappings: [TrackingMapping] {
        let avatarRows = avatarMappings.mappings.filter { $0.entry(for: selectedMode) != nil }
        let avatarIDs = Set(avatarRows.map(\.id))
        return avatarRows + tracking.mappings[selectedMode].filter { !avatarIDs.contains($0.id) }
    }

    /// A user's row can share its ID with the avatar's, such as when the two files were not both saved or were copied by hand
    func separateRowIDs() {
        tracking.separateIDs(from: Set(avatarMappings.mappings.map(\.id)))
    }

    func isKeptWithAvatar(_ id: UUID) -> Bool {
        avatarMappings.mappings.contains { $0.id == id }
    }

    /// The input settings that the avatar's rows show and work with
    var inputCalibration: TrackingInputCalibration {
        tracking.inputCalibration
    }

    /// The row as it works. The avatar's rows work with the input settings of the app's rows for the same input, as
    /// the avatar travels to other people and cameras
    func shown(_ mapping: TrackingMapping) -> TrackingMapping {
        isKeptWithAvatar(mapping.id) ? mapping.calibrated(by: tracking.inputCalibration, for: selectedMode) : mapping
    }

    /// The input range and the smoothing of the avatar's rows are the app's rows' and changed there
    func isInputAdjustable(_ mapping: TrackingMapping) -> Bool {
        !isKeptWithAvatar(mapping.id)
    }

    func isInputAdjustable(at indices: IndexSet) -> Bool {
        let mappings = mappings
        return indices.contains { mappings.indices.contains($0) && isInputAdjustable(mappings[$0]) }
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
        let input = inputKeys.first ?? TrackingMappingEntry.DefaultMappingDefinition.posX.key
        tracking.addMapping(.init(inputKey: input, outputKey: "", mode: selectedMode), for: selectedMode)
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

    func bounds(for side: TrackingMappingEntry.Side, at index: Int) -> ClosedRange<Float>? {
        let mappings = mappings
        return mappings.indices.contains(index) ? shown(mappings[index]).bounds(for: side, mode: selectedMode) : nil
    }

    func reverseDirection(_ side: TrackingMappingEntry.Side, at indices: IndexSet) {
        update(at: adjustableIndices(indices, for: side)) { $0.reverseDirection(side, for: $1) }
    }

    func updateBounds(_ bounds: ClosedRange<Float>, for side: TrackingMappingEntry.Side, at index: Int) {
        update(at: adjustableIndices(IndexSet(integer: index), for: side)) { $0.updateBounds(bounds, for: side, mode: $1) }
    }

    private func adjustableIndices(_ indices: IndexSet, for side: TrackingMappingEntry.Side) -> IndexSet {
        guard side == .input else { return indices }
        let mappings = mappings
        return indices.filteredIndexSet { mappings.indices.contains($0) && isInputAdjustable(mappings[$0]) }
    }

    func resetToDefault(at indices: IndexSet) {
        update(at: indices) { $0.resetToDefault(for: $1) }
    }

    private func update(at indices: IndexSet, _ body: (inout TrackingMapping, TrackingMode) -> Void) {
        let ids = mappingIDs(at: indices)
        guard !ids.isEmpty else { return }
        updateMappings(ids: ids, body)
        mappingsRevision &+= 1
    }

    private func mappingIDs(at indices: IndexSet) -> Set<UUID> {
        let mappings = mappings
        return Set(indices.filter(mappings.indices.contains).map { mappings[$0].id })
    }

    /// A mapping is kept with the avatar exactly while it writes to an output only the avatar has.
    /// The avatar's mappings apply in every mode, and the user's own in the one they are made in.
    /// Returns whether a mapping moved between the two, which then is revealed where it went
    @discardableResult
    func updateMappings(ids: Set<UUID>, _ body: (inout TrackingMapping, TrackingMode) -> Void) -> Bool {
        let mode = selectedMode
        var own = tracking.mappings[mode]
        var saved: [TrackingMapping] = []
        var removedIDs: Set<UUID> = []
        var movedID: UUID?
        for original in mappings where ids.contains(original.id) {
            var mapping = original
            body(&mapping, mode)
            guard mapping != original else { continue }

            let ownIndex = own.firstIndex { $0.id == mapping.id }
            let isKept = mapping.outputKey == original.outputKey ? ownIndex == nil : mapping.outputKey.map(avatarMappings.keeps) ?? false
            switch (ownIndex, isKept) {
            case (let ownIndex?, false):
                own[ownIndex] = mapping
            case (let ownIndex?, true):
                own.remove(at: ownIndex)
                // The two files are saved apart, and a row in both must never share its ID
                mapping = mapping.duplicate()
                mapping.restrict(to: nil)
                saved.append(mapping)
                movedID = mapping.id
            case (nil, true):
                saved.append(mapping)
            case (nil, false):
                removedIDs.insert(mapping.id)
                // Another copy of the avatar can still have the row, which must not share its ID with the user's own.
                // The row keeps working with the input settings it worked with, now as its own
                mapping = mapping.calibrated(by: tracking.inputCalibration, for: mode).duplicate()
                mapping.restrict(to: mode)
                own.append(mapping)
                movedID = mapping.id
            }
        }
        if !removedIDs.isEmpty {
            avatarMappings.remove(removedIDs)
        }
        tracking.setMappings(own, for: mode)
        if !saved.isEmpty {
            avatarMappings.save(saved)
        }
        if let movedID {
            reveal(movedID)
        }
        return movedID != nil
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
        Tracking.shared.setMappings(TrackingMapping.defaultMappings(for: .perfectSync), for: .perfectSync)
    }

    var body: some View {
        VCamSettingTrackingMappingEditorView()
            .environment(UniState.preview(hasPerfectSyncBlendShape: true))
    }
}

#endif
