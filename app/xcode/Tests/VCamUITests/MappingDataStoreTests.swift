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
    private let earKey = TrackingMapping.Output.Destination.partKey(of: "ear")
    private let avatarMapping = TrackingMapping(input: TrackingMapping.InputName.blinkLeft, output: .part("ear"))

    init() {
        store = MappingDataStore(tracking: tracking, avatarMappings: avatarMappings)
        avatarMappings.update(outputs: [.init(key: earKey, title: "Left Ear")], mappings: [avatarMapping])
    }

    @Test
    func theMappingsOfTheAvatarComeFirst() {
        #expect(store.mappings.map(\.id) == [avatarMapping.id] + tracking.mappings.blendShape.map(\.id))
        #expect(store.isKeptWithAvatar(avatarMapping.id))
        #expect(!store.isKeptWithAvatar(store.mappings[1].id))
    }

    @Test
    func aMappingPointedAtAnAvatarOutputMovesToTheAvatarAndAppliesInBothModes() throws {
        var saved: [TrackingMapping] = []
        avatarMappings.save = { saved += $0 }
        let own = try #require(tracking.mappings.blendShape.first)
        store.updateMappings(ids: [own.id]) { mapping, _ in mapping.setOutput(earKey) }
        let moved = try #require(saved.first)
        #expect(saved.count == 1 && moved.outputKey == earKey)
        #expect(moved.applies(in: .perfectSync))
        // The two files are saved apart, so the row never shares its ID with the user's own
        #expect(moved.id != own.id)
        #expect(store.revealedID == moved.id)
        #expect(!tracking.mappings.blendShape.contains { $0.id == own.id })
    }

    @Test
    func aMappingPointedAwayFromTheAvatarBecomesTheUsersOwnInTheMode() throws {
        var removed: Set<UUID> = []
        avatarMappings.remove = { removed = $0 }
        #expect(store.updateMappings(ids: [avatarMapping.id]) { mapping, _ in mapping.setOutput("_mouth") })
        #expect(removed == [avatarMapping.id])
        let own = try #require(tracking.mappings.blendShape.last)
        #expect(own.outputKey == "_mouth")
        #expect(own.applies(in: .perfectSync) == false)
        // Another copy of the avatar can still have the row
        #expect(own.id != avatarMapping.id)
        #expect(store.revealedID == own.id)
    }

    @Test
    func aUserRowSharingTheAvatarRowIDGetsAnotherOne() throws {
        // Such as a row copied by hand between the files
        let file = #"{"id":"\#(avatarMapping.id.uuidString)","mode":"blendShape","source":{"type":"tracking","input":"blinkLeft"},"output":{"type":"expression","name":"Joy"}}"#
        tracking.addMapping(try JSONDecoder().decode(TrackingMapping.self, from: Data(file.utf8)), for: .blendShape)
        #expect(store.mappings.filter { $0.id == avatarMapping.id }.count == 1)

        store.separateRowIDs()
        #expect(!tracking.mappings.blendShape.contains { $0.id == avatarMapping.id })
        #expect(tracking.mappings.blendShape.contains { $0.outputKey == "Joy" })
    }

    @Test
    func anEditThatChangesNothingIsNotPassedOn() {
        var saved: [TrackingMapping] = []
        avatarMappings.save = { saved += $0 }
        let own = tracking.mappings.blendShape
        #expect(!store.updateMappings(ids: [avatarMapping.id, own[0].id]) { mapping, _ in mapping.isEnabled = true })
        #expect(saved.isEmpty)
        #expect(tracking.mappings.blendShape == own)
    }

    @Test
    func theRowsOfAnotherAvatarReplaceTheOnesWithTheSameContents() {
        let other = TrackingMapping(input: TrackingMapping.InputName.blinkLeft, output: .part("ear"))
        avatarMappings.update(outputs: avatarMappings.outputs, mappings: [other])
        #expect(store.mappings.first?.id == other.id)
        #expect(store.isKeptWithAvatar(other.id) && !store.isKeptWithAvatar(avatarMapping.id))
    }

    @Test
    func editingEachKindLeavesTheOtherAlone() throws {
        var saved: [TrackingMapping] = []
        avatarMappings.save = { saved += $0 }
        store.updateMappings(ids: [avatarMapping.id]) { mapping, _ in mapping.isEnabled = false }
        #expect(saved.map(\.isEnabled) == [false])

        let own = try #require(tracking.mappings.blendShape.first)
        store.updateMappings(ids: [own.id]) { mapping, _ in mapping.isEnabled = false }
        #expect(tracking.mappings.blendShape.first?.isEnabled == false)
        #expect(saved.count == 1)
    }

    @Test
    func deletingRowsOfBothKindsRemovesEachFromItsOwner() {
        var removed: Set<UUID> = []
        avatarMappings.remove = { removed = $0 }
        let own = tracking.mappings.blendShape
        store.deleteMapping(at: [0, 1])
        #expect(removed == [avatarMapping.id])
        #expect(tracking.mappings.blendShape == Array(own.dropFirst()))
    }

    @Test
    func resettingRestoresTheAvatarOutputRange() throws {
        var edited = avatarMapping
        edited.setOutputRange(min: 0.2, max: 0.6)
        avatarMappings.update(outputs: avatarMappings.outputs, mappings: [edited])
        var saved: TrackingMapping?
        avatarMappings.save = { saved = $0.first }
        store.resetToDefault(at: [0])
        let output = try #require(saved?.output(for: .blendShape))
        #expect(output.bounds == 0...1 && output.rangeMin == 0 && output.rangeMax == 1)
    }

    private func fitBlink(min: Float, max: Float) throws {
        var rows = tracking.mappings.blendShape
        let index = try #require(rows.firstIndex { $0.defaultID == "blinkLeft" })
        rows[index].setInputRange(min: min, max: max, for: .blendShape)
        tracking.setMappings(rows, for: .blendShape)
    }

    @Test
    func theAvatarRowsShowTheInputSettingsOfTheDefaultRowAndCannotChangeThem() throws {
        try fitBlink(min: 0.1, max: 0.5)
        let input = try #require(store.shown(avatarMapping).input(for: .blendShape))
        #expect((input.rangeMin, input.rangeMax) == (0.1, 0.5))
        #expect(!store.isInputAdjustable(avatarMapping) && !store.isInputAdjustable(at: [0]))

        var saved: [TrackingMapping] = []
        avatarMappings.save = { saved += $0 }
        store.reverseDirection(.input, at: [0])
        store.updateBounds(-1...2, for: .input, at: 0)
        #expect(saved.isEmpty)
    }

    @Test
    func anAvatarRowMadeTheUsersOwnKeepsTheInputSettingsItWorkedWith() throws {
        try fitBlink(min: 0.1, max: 0.5)
        store.updateMappings(ids: [avatarMapping.id]) { mapping, _ in mapping.setOutput("_mouth") }
        let own = try #require(tracking.mappings.blendShape.last)
        let input = try #require(own.input(for: .blendShape))
        #expect(own.outputKey == "_mouth" && (input.rangeMin, input.rangeMax) == (0.1, 0.5))
    }

    @Test
    func aRowMadeTheAvatarsCarriesNoInputSettings() throws {
        var saved: [TrackingMapping] = []
        avatarMappings.save = { saved += $0 }
        try fitBlink(min: 0.1, max: 0.5)
        let blink = try #require(tracking.mappings.blendShape.first { $0.defaultID == "blinkLeft" })
        store.updateMappings(ids: [blink.id]) { mapping, _ in mapping.setOutput(earKey) }
        let moved = try #require(saved.first)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(moved)) as? NSDictionary)
        #expect(object["inputs"] == nil)
    }

    @Test
    func revealingAMappingThatTheOtherModeHasSwitchesTheMode() {
        let perfectSyncOnly = TrackingMapping(input: "BrowInnerUp", output: .part("ear"))
        avatarMappings.update(outputs: avatarMappings.outputs, mappings: [perfectSyncOnly])
        store.reveal(perfectSyncOnly.id)
        #expect(store.selectedMode == .perfectSync)
        #expect(store.revealedID == perfectSyncOnly.id)
    }
}
