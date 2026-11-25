import Foundation
import Testing
import VCamTracking
import VCamTrackingCore
@testable import VCamUI

@Suite
@MainActor
struct MappingDataStoreTests {
    private let tracking = Tracking()
    private let avatarMappings = AvatarTrackingMappings()
    private let store: MappingDataStore
    private let avatarEntry = TrackingMappingEntry(
        input: TrackingMappingEntry.DefaultMappingDefinition.blinkL.inputKey,
        outputKey: .init(key: "Ear", bounds: 0...1)
    )

    init() {
        store = MappingDataStore(tracking: tracking, avatarMappings: avatarMappings)
        avatarMappings.update(
            outputs: [.init(key: "Ear", title: "Left Ear")],
            mappings: TrackingMappings(blendShape: [avatarEntry], perfectSync: [avatarEntry])
        )
    }

    @Test
    func theMappingsOfTheAvatarComeFirst() {
        #expect(store.mappings == [avatarEntry] + tracking.mappings.blendShape)
        #expect(store.isKeptWithAvatar(avatarEntry.id))
        #expect(!store.isKeptWithAvatar(store.mappings[1].id))
    }

    @Test
    func aMappingPointedAtAnAvatarOutputMovesToTheAvatar() throws {
        var saved: [TrackingMappingEntry] = []
        avatarMappings.save = { entries, _ in saved += entries }
        let own = try #require(tracking.mappings.blendShape.first)
        store.updateMappings(ids: [own.id]) { $0.outputKey = .init(key: "Ear", bounds: 0...1) }
        #expect(saved.map(\.id) == [own.id])
        #expect(!tracking.mappings.blendShape.contains { $0.id == own.id })
    }

    @Test
    func aMappingPointedAwayFromTheAvatarBecomesTheUsersOwn() {
        var removed: Set<UUID> = []
        avatarMappings.remove = { removed = $0 }
        store.updateMappings(ids: [avatarEntry.id]) { $0.outputKey = .init(key: "_mouth") }
        #expect(removed == [avatarEntry.id])
        #expect(tracking.mappings.blendShape.last?.outputKey.key == "_mouth")
    }

    @Test
    func editingEachKindLeavesTheOtherAlone() throws {
        var saved: [TrackingMappingEntry] = []
        avatarMappings.save = { entries, _ in saved += entries }
        store.updateMappings(ids: [avatarEntry.id]) { $0.isEnabled = false }
        #expect(saved.map(\.isEnabled) == [false])

        let own = try #require(tracking.mappings.blendShape.first)
        store.updateMappings(ids: [own.id]) { $0.isEnabled = false }
        #expect(tracking.mappings.blendShape.first?.isEnabled == false)
        #expect(saved.count == 1)
    }

    @Test
    func deletingRowsOfBothKindsRemovesEachFromItsOwner() {
        var removed: Set<UUID> = []
        avatarMappings.remove = { removed = $0 }
        let own = tracking.mappings.blendShape
        store.deleteMapping(at: [0, 1])
        #expect(removed == [avatarEntry.id])
        #expect(tracking.mappings.blendShape == Array(own.dropFirst()))
    }

    @Test
    func resettingRestoresTheSmoothingAndTheAvatarOutputRange() throws {
        var saved: TrackingMappingEntry?
        avatarMappings.save = { entries, _ in saved = entries.first }
        store.resetToDefault(at: [0])
        #expect(saved?.filter == TrackingMappingEntry.DefaultMappingDefinition.blinkL.filter)
        #expect(saved?.outputKey.bounds == 0...1)
    }

    @Test
    func revealingAMappingThatTheOtherModeHasSwitchesTheMode() {
        let perfectSyncOnly = TrackingMappingEntry(
            input: TrackingMappingEntry.DefaultMappingDefinition.browInnerUp.inputKey, outputKey: .init(key: "Ear", bounds: 0...1))
        avatarMappings.update(
            outputs: [.init(key: "Ear", title: "Left Ear")], mappings: TrackingMappings(blendShape: [], perfectSync: [perfectSyncOnly]))
        store.reveal(perfectSyncOnly.id)
        #expect(store.selectedMode == .perfectSync)
        #expect(store.revealedID == perfectSyncOnly.id)
    }
}
