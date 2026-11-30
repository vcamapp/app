import Foundation
import Testing
import VCamTrackingCore

@Suite
struct TrackingInputCalibrationTests {
    private let avatarRow = TrackingMapping(input: TrackingMapping.InputName.blinkLeft, output: .part("ear"))

    private func defaultRow(_ id: String, of mode: TrackingMode) throws -> TrackingMapping {
        try #require(TrackingMapping.defaultMappings(for: mode).first { $0.defaultID == id })
    }

    @Test
    func anAvatarRowWorksWithTheInputSettingsOfTheDefaultRowOfItsInput() throws {
        var blink = try defaultRow("blinkLeft", of: .blendShape)
        blink.setInputRange(min: 0.1, max: 0.5, for: .blendShape)
        blink.setFilter(.none, for: .blendShape)
        var calibration = TrackingInputCalibration()
        calibration.update([blink], for: .blendShape)

        let entry = try #require(avatarRow.calibrated(by: calibration, for: .blendShape).entry(for: .blendShape))
        #expect((entry.input.rangeMin, entry.input.rangeMax) == (0.1, 0.5))
        #expect(entry.filter == .none)
        // Perfect Sync reads the blink from another default row, which keeps its own defaults
        let perfectSync = try #require(avatarRow.calibrated(by: calibration, for: .perfectSync).entry(for: .perfectSync))
        #expect(perfectSync.input.key == TrackingMappingEntry.DefaultMappingDefinition.eyeBlinkLeft.key)
        #expect(perfectSync.filter == TrackingMappingEntry.DefaultMappingDefinition.eyeBlinkLeft.filter)
    }

    @Test
    func theRowsOwnInputSettingsAreNeverUsed() throws {
        // Such as ones written by a build before the avatar's rows left them out
        var row = avatarRow
        row.setInputRange(min: 0.4, max: 0.6, for: .blendShape)
        let entry = try #require(row.calibrated(by: TrackingInputCalibration(), for: .blendShape).entry(for: .blendShape))
        let blink = TrackingMappingEntry.DefaultMappingDefinition.blinkL.inputKey
        #expect((entry.input.rangeMin, entry.input.rangeMax) == (blink.rangeMin, blink.rangeMax))
    }

    @Test
    func onlyADefaultRowThatStillReadsItsInputFitsIt() throws {
        var moved = try defaultRow("blinkLeft", of: .blendShape)
        moved.setInput(TrackingMappingEntry.DefaultMappingDefinition.blinkR.key, for: .blendShape)
        moved.setInputRange(min: 0.1, max: 0.5, for: .blendShape)
        var added = TrackingMapping(input: TrackingMapping.InputName.blinkLeft, output: .expression("Joy"), mode: .blendShape)
        added.setInputRange(min: 0.3, max: 0.4, for: .blendShape)
        var calibration = TrackingInputCalibration()
        calibration.update([moved, added], for: .blendShape)
        #expect(calibration == TrackingInputCalibration())
    }

    @Test
    func aRowMadeTheAvatarsLeavesTheInputSettingsOfTheModes() throws {
        var row = try defaultRow("blinkLeft", of: .blendShape)
        row.setInputRange(min: 0.1, max: 0.5, for: .blendShape)
        row.restrict(to: nil)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? NSDictionary)
        #expect(object["inputs"] == nil)
    }
}
