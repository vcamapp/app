import Foundation
import Testing
import VCamEntity
import VCamTracking
import VCamTrackingCore

@Suite
struct TrackingMappingChangesTests {
    private func readBack(_ changes: TrackingMappingChanges) throws -> TrackingMappingChanges {
        try JSONDecoder().decode(TrackingMappingChanges.self, from: JSONEncoder().encode(changes))
    }

    private func json(_ changes: TrackingMappingChanges) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(changes)) as? NSDictionary)
    }

    private func decode(_ file: String) throws -> TrackingMappingChanges {
        try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
    }

    /// The rows as they are saved. A default row is made again on each read with a new ID, which it does not save
    private func saved(_ rows: [TrackingMapping]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(rows)
    }

    /// The changes of the default rows of `mode`, by the IDs of the rows
    private func defaultChanges(_ changes: TrackingMappingChanges, _ mode: String = "blendShape") throws -> NSDictionary? {
        ((try json(changes))["defaults"] as? NSDictionary)?[mode] as? NSDictionary
    }

    private func written(_ mapping: TrackingMapping) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(mapping)) as? NSDictionary)
    }

    @Test
    func theDefaultsAloneKeepNothing() {
        var changes = TrackingMappingChanges()
        changes.update(TrackingMapping.defaultMappings(for: .blendShape), for: .blendShape)
        #expect(changes.isEmpty)
    }

    @Test
    func aChangedDefaultRowKeepsOnlyWhatChanged() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputKey(for: .blendShape) == "_eyeX" })
        rows[index].isEnabled = false
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let written = try json(changes)
        #expect(written["defaults"] as? NSDictionary == ["blendShape": ["eyeX": ["isEnabled": false]]])
        #expect(written["mappings"] == nil)
        #expect(try saved(readBack(changes).mappings(for: .blendShape)) == saved(rows))
    }

    @Test
    func theRangesOfAnUnchangedSideFollowTheDefaults() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputKey(for: .blendShape) == "_blinkL" })
        rows[index].setOutputRange(min: 0.2, max: 1)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let written = try #require(try defaultChanges(changes)?["blinkLeft"] as? NSDictionary)
        #expect(written["source"] == nil)
        let entry = try #require(try readBack(changes).mappings(for: .blendShape)[index].entry(for: .blendShape))
        let definition = TrackingMappingEntry.DefaultMappingDefinition.blinkL
        #expect(entry.input.rangeMin == definition.inputKey.rangeMin && entry.filter == definition.filter)
        #expect(entry.outputKey.rangeMin == 0.2)
    }

    @Test
    func removedAndAddedRowsComeBack() throws {
        var rows = TrackingMapping.defaultMappings(for: .perfectSync)
        rows.removeAll { $0.inputKey(for: .perfectSync) == "TongueOut" }
        var added = TrackingMapping(inputKey: "JawOpen", outputKey: "Joy", mode: .perfectSync)
        added.setOutputRange(min: 0, max: 0.5)
        rows.append(added)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .perfectSync)

        #expect((try json(changes))["defaults"] as? NSDictionary == ["perfectSync": ["TongueOut": ["removed": true]]])
        let read = try readBack(changes)
        #expect(try saved(read.mappings(for: .perfectSync)) == saved(rows))
        #expect(read.mappings(for: .perfectSync).last == added)
        #expect(try saved(read.mappings(for: .blendShape)) == saved(TrackingMapping.defaultMappings(for: .blendShape)))
    }

    @Test
    func aRowAddedLikeADefaultRowStaysApartFromIt() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        var added = TrackingMapping(inputKey: "_mouth", outputKey: "_mouth", mode: .blendShape)
        added.setInputRange(min: 0.5, max: 1, for: .blendShape)
        rows.append(added)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        #expect(try saved(readBack(changes).mappings(for: .blendShape)) == saved(rows))
    }

    @Test
    func aDefaultRowWhoseInputOrOutputChangedStaysTheDefaultRow() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputName == "mouthOpen" })
        rows[index].setOutput("Joy")
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let expected: NSDictionary = ["mouthOpen": ["output": ["type": "expression", "name": "Joy"]]]
        #expect(try defaultChanges(changes) == expected)
        #expect((try json(changes))["mappings"] == nil)
        #expect(try saved(readBack(changes).mappings(for: .blendShape)) == saved(rows))
    }

    @Test
    func aChangedDefaultRowTakesWhatItLeavesOutFromTheDefault() throws {
        // A later version can change the default's input or output, and the user's change follows it
        let file = """
        {"version":1,"defaults":{"blendShape":{"blinkLeft":{"isEnabled":false}}}}
        """
        let rows = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8)).mappings(for: .blendShape)
        let row = try #require(rows.first { $0.defaultID == "blinkLeft" })
        #expect(!row.isEnabled)
        #expect(row.inputName == "blinkLeft" && row.outputKey == "_blinkL")
    }

    @Test
    func theItemsThisVersionSkipsAreKept() throws {
        let file = """
        {"version":1,"theme":"dark","defaults":{"blendShape":{
         "headY":{"source":{"type":"tracking","input":"headY","delay":0.1},"isEnabled":false}}}}
        """
        var changes = try decode(file)
        var rows = changes.mappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "headY" })
        rows[index].isEnabled = true
        rows[index].setInputRange(min: -30, max: 30, for: .blendShape)
        changes.update(rows, for: .blendShape)

        #expect(try json(changes)["theme"] as? String == "dark")
        let expected: NSDictionary = ["headY": ["source": ["type": "tracking", "input": "headY", "delay": 0.1, "rangeMin": -30, "rangeMax": 30]]]
        #expect(try defaultChanges(changes) == expected)
    }

    @Test(arguments: [
        #"{"defaults":{"fullBody":{"headX":{"isEnabled":false}}}}"#,
        #"{"defaults":{"blendShape":["eyeX"]}}"#,
        #"{"defaults":{"blendShape":{"eyeX":5}}}"#,
        #"{"defaults":{"blendShape":{"newDefault":{"isEnabled":false}}}}"#,
        #"{"defaults":{"blendShape":{"newDefault":{"removed":true}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"removed":true,"since":2}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"removed":"later"}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"isEnabled":false,"requires":["condition"]}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"source":{"type":"shortcut"}}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"tail"}}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"headX","requires":["condition"]}}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"headX","smoothing":{"type":"kalman"}}}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"headX","smoothing":{"type":"none","requires":["adaptive"]}}}}}}"#,
        #"{"defaults":{"blendShape":{"headX":{"output":{"type":"bone","name":"neck"}}}}}"#,
        #"{"mappings":[5]}"#,
        #"{"mappings":[{"source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"expression","name":"Joy"}}]}"#,
        #"{"mappings":[{"mode":"fullBody","source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"expression","name":"Joy"}}]}"#,
        #"{"mappings":[{"mode":"blendShape","source":{"type":"tracking","input":"BrowInnerUp"},"output":{"type":"expression","name":"Joy"}}]}"#,
        #"{"mappings":[{"mode":"blendShape","source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"bone","name":"neck"}}]}"#,
    ])
    func aFileHoldingWhatThisVersionCannotUseCannotBeRead(file: String) {
        #expect(throws: (any Error).self) {
            try decode(file)
        }
    }

    @Test
    @MainActor
    func aFileThatCannotBeReadIsNeitherUsedNorWritten() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: TrackingMappingChanges.fileName)
        let contents = Data(#"{"version":1,"defaults":{"fullBody":{"headX":{"isEnabled":false}}}}"#.utf8)
        try contents.write(to: file)

        let tracking = Tracking(mappingsDirectory: directory)
        #expect(tracking.isMappingsFileUnreadable)
        #expect(try saved(tracking.mappings.blendShape) == saved(TrackingMapping.defaultMappings(for: .blendShape)))
        var rows = tracking.mappings.blendShape
        rows[0].isEnabled = false
        tracking.setMappings(rows, for: .blendShape)
        tracking.flushMappings()
        #expect(try Data(contentsOf: file) == contents)
    }

    @Test
    func aSourceAndOutputEqualToTheDefaultAreLeftOut() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{"eyeX":{
         "source":{"type":"tracking","input":"eyeX"},"output":{"type":"standard","name":"eyeX"}},"eyeY":{"isEnabled":false}}}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        changes.update(changes.mappings(for: .blendShape), for: .blendShape)

        #expect(try defaultChanges(changes) == ["eyeY": ["isEnabled": false]])
    }

    @Test
    func theIDsOfTheDefaultRowsNeverChange() {
        // Saved changes point at the default rows by these IDs, so a later version keeps them whatever the rows become
        #expect(TrackingMapping.defaultMappings(for: .blendShape).compactMap(\.defaultID) == [
            "positionX", "positionY", "positionZ", "headX", "headY", "headZ", "blinkLeft", "blinkRight", "mouthOpen", "eyeX", "eyeY",
        ])
        #expect(TrackingMapping.defaultMappings(for: .perfectSync).compactMap(\.defaultID) == [
            "positionX", "positionY", "positionZ", "headX", "headY", "headZ", "eyeX", "eyeY",
            "BrowDownLeft", "BrowDownRight", "BrowInnerUp", "BrowOuterUpLeft", "BrowOuterUpRight", "CheekPuff", "CheekSquintLeft",
            "CheekSquintRight", "blinkLeft", "blinkRight", "EyeLookDownLeft", "EyeLookDownRight", "EyeLookInLeft", "EyeLookInRight",
            "EyeLookOutLeft", "EyeLookOutRight", "EyeLookUpLeft", "EyeLookUpRight", "EyeSquintLeft", "EyeSquintRight", "EyeWideLeft",
            "EyeWideRight", "JawForward", "JawLeft", "mouthOpen", "JawRight", "MouthClose", "MouthDimpleLeft", "MouthDimpleRight",
            "MouthFrownLeft", "MouthFrownRight", "MouthFunnel", "MouthLeft", "MouthLowerDownLeft", "MouthLowerDownRight",
            "MouthPressLeft", "MouthPressRight", "MouthPucker", "MouthRight", "MouthRollLower", "MouthRollUpper", "MouthShrugLower",
            "MouthShrugUpper", "MouthSmileLeft", "MouthSmileRight", "MouthStretchLeft", "MouthStretchRight", "MouthUpperUpLeft",
            "MouthUpperUpRight", "NoseSneerLeft", "NoseSneerRight", "TongueOut",
        ])
    }

    @Test
    func editingTheSmoothingKeepsWhatANewerVersionAddedToIt() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"headX",
         "smoothing":{"type":"oneEuro","smoothness":0.5,"response":0.5,"derivativeCutoff":0.7}}}}}}
        """
        var changes = try decode(file)
        var rows = changes.mappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "headX" })
        rows[index].setFilter(.oneEuro(minCutoff: 0.4, beta: 0.5), for: .blendShape)
        changes.update(rows, for: .blendShape)

        let expected: NSDictionary = ["headX": ["source": ["type": "tracking", "input": "headX",
            "smoothing": ["type": "oneEuro", "smoothness": 0.4, "response": 0.5, "derivativeCutoff": 0.7]]]]
        #expect(try defaultChanges(changes) == expected)
    }

    @Test
    func aChosenRangeIsWrittenWithItsInputAndOutput() throws {
        // A later version may give the default row another input or output, which the range must not move to
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "headX" })
        rows[index].setInputRange(min: -30, max: 30, for: .blendShape)
        rows[index].setOutputRange(min: -45, max: 45)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let written = try #require(try defaultChanges(changes)?["headX"] as? NSDictionary)
        #expect(written["source"] as? NSDictionary == ["type": "tracking", "input": "headX", "rangeMin": -30, "rangeMax": 30])
        #expect(written["output"] as? NSDictionary == ["type": "standard", "name": "headX", "rangeMin": -45, "rangeMax": 45])
    }

    @Test
    func aChosenSmoothingLeavesTheRangeToTheDefault() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputKey(for: .blendShape) == "_headX" })
        rows[index].setFilter(.oneEuro(minCutoff: 0.5, beta: 0.25), for: .blendShape)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let source: NSDictionary = ["type": "tracking", "input": "headX", "smoothing": ["type": "oneEuro", "smoothness": 0.5, "response": 0.25]]
        #expect(try defaultChanges(changes)?["headX"] as? NSDictionary == ["source": source])
        #expect(try saved(readBack(changes).mappings(for: .blendShape)) == saved(rows))
    }

    @Test
    func valuesChosenEqualToTheDefaultsAreKept() throws {
        // A later version can have other defaults, and the user chose these
        let definition = TrackingMappingEntry.DefaultMappingDefinition.blinkL
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "blinkLeft" })
        rows[index].setInputRange(min: definition.inputKey.rangeMin, max: definition.inputKey.rangeMax, for: .blendShape)
        rows[index].setFilter(definition.filter, for: .blendShape)
        rows[index].setOutputRange(min: definition.outputKey.rangeMin, max: definition.outputKey.rangeMax)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let expected: NSDictionary = ["blinkLeft": [
            "source": ["type": "tracking", "input": "blinkLeft", "rangeMin": 0.2, "rangeMax": 0.8,
                       "smoothing": ["type": "oneEuro", "smoothness": 0.3, "response": 1]],
            "output": ["type": "standard", "name": "blinkLeft", "rangeMin": 0, "rangeMax": 1],
        ]]
        #expect(try defaultChanges(changes) == expected)

        // Read and saved again unchanged, as a file a later version wrote
        var read = try readBack(changes)
        read.update(read.mappings(for: .blendShape), for: .blendShape)
        #expect(try defaultChanges(read) == expected)
    }

    @Test
    func onlyTheResetAndAnotherInputOrOutputTakeTheChosenValuesBack() throws {
        var mapping = try #require(TrackingMapping.defaultMappings(for: .blendShape).first { $0.defaultID == "blinkLeft" })
        mapping.setInputRange(min: 0.3, max: 0.7, for: .blendShape)
        mapping.setFilter(.none, for: .blendShape)
        mapping.setOutputRange(min: 0, max: 0.5)

        var reset = mapping
        reset.resetToDefault(for: .blendShape)
        // The input and the output are the default's again, which a later version can change
        #expect(try written(reset) == ["mode": "blendShape"])

        var otherInput = mapping
        otherInput.setInput("_mouth", for: .blendShape)
        #expect((try written(otherInput))["source"] as? NSDictionary == ["type": "tracking", "input": "mouthOpen", "smoothing": ["type": "none"]])
        #expect(((try written(otherInput))["output"] as? NSDictionary)?["rangeMax"] as? Float == 0.5)

        var otherOutput = mapping
        otherOutput.setOutput("Joy")
        #expect(try written(otherOutput)["output"] as? NSDictionary == ["type": "expression", "name": "Joy"])
    }

    @Test
    func aRangeIsWrittenWithBothEnds() throws {
        var mapping = TrackingMapping(inputKey: "_headX", outputKey: "_headX", mode: .blendShape)
        mapping.setInputRange(min: -30, max: 90, for: .blendShape)
        mapping.setOutputRange(min: -45, max: 90)
        let written = try written(mapping)
        #expect(written["source"] as? NSDictionary == ["type": "tracking", "input": "headX", "rangeMin": -30, "rangeMax": 90])
        #expect((written["output"] as? NSDictionary)?["rangeMin"] as? Float == -45)
        #expect((written["output"] as? NSDictionary)?["rangeMax"] as? Float == 90)
    }

    @Test
    func aRangeReadWithOneEndTakesTheOtherFromThisVersion() throws {
        let changes = try decode("""
        {"version":1,"defaults":{"blendShape":{"blinkLeft":{"output":{"rangeMax":0.7},"source":{"type":"tracking","input":"blinkLeft","rangeMin":0.5}}}}}
        """)
        let entry = try #require(changes.mappings(for: .blendShape).first { $0.defaultID == "blinkLeft" }?.entry(for: .blendShape))
        #expect(entry.input.rangeMin == 0.5 && entry.input.rangeMax == 0.8)
        #expect(entry.outputKey.rangeMin == 0 && entry.outputKey.rangeMax == 0.7)
    }

    @Test
    func aRangeReadFromSomeoneElseIsNeitherClampedNorTurned() throws {
        let changes = try decode("""
        {"version":1,"defaults":{"blendShape":{"headX":{"output":{"rangeMin":120,"rangeMax":-120},
         "source":{"type":"tracking","input":"headX","rangeMin":45,"rangeMax":-45}}}}}
        """)
        let entry = try #require(changes.mappings(for: .blendShape).first { $0.defaultID == "headX" }?.entry(for: .blendShape))
        #expect(entry.input.rangeMin == 45 && entry.input.rangeMax == -45)
        #expect(entry.outputKey.rangeMin == 120 && entry.outputKey.rangeMax == -120 && entry.outputKey.bounds == -120...120)
    }

    @Test
    func aRemovedDefaultRowDropsItsChanges() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "eyeX" })
        rows[index].isEnabled = false
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)
        rows.remove(at: index)
        changes.update(rows, for: .blendShape)
        #expect(try defaultChanges(changes) == ["eyeX": ["removed": true]])

        changes.update(TrackingMapping.defaultMappings(for: .blendShape), for: .blendShape)
        #expect(changes.isEmpty)
    }

    // MARK: - IDs

    @Test
    func anAddedRowKeepsItsIDAndADefaultRowIsPointedAtByItsDefault() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        rows[0].isEnabled = false
        let added = TrackingMapping(inputKey: "_mouth", outputKey: "Joy", mode: .blendShape)
        rows.append(added)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        #expect((try defaultChanges(changes)?["positionX"] as? NSDictionary)?["id"] == nil)
        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        #expect(written.map { $0["id"] as? String } == [added.id.uuidString])
        #expect(try readBack(changes).mappings(for: .blendShape).last?.id == added.id)
    }

    @Test
    func aCopyIsAnotherRow() throws {
        let row = TrackingMapping(input: "blinkLeft", output: .part("ear"))
        let copy = row.duplicate()
        #expect(copy.id != row.id)
        #expect(try written(copy)["id"] as? String == copy.id.uuidString)
    }

    @Test
    func aRowReadWithoutAnIDGetsOne() throws {
        let id = UUID().uuidString
        let row = #"{"mode":"blendShape","source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"expression","name":"Joy"}"#
        var changes = try decode("""
        {"version":1,"mappings":[\(row)},\(row),"id":"\(id)"}]}
        """)
        let rows = changes.mappings(for: .blendShape).filter { $0.defaultID == nil }
        #expect(rows.count == 2 && rows[0].id.uuidString != id)
        #expect(rows[1].id.uuidString == id)

        changes.update(changes.mappings(for: .blendShape), for: .blendShape)
        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        #expect(written.map { $0["id"] as? String } == rows.map(\.id.uuidString))
        #expect(try readBack(changes).mappings(for: .blendShape).filter { $0.defaultID == nil }.map(\.id) == rows.map(\.id))
    }

    @Test
    func aLeftOutSmoothingReadsAsTheDefaultOfTheMode() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"headX","rangeMax":0.5}},
         "headY":{"source":{"type":"tracking","input":"headY","smoothing":{"type":"none"}}}}}}
        """
        let rows = try decode(file).mappings(for: .blendShape)
        let headX = try #require(rows.first { $0.inputName == "headX" })
        let headY = try #require(rows.first { $0.inputName == "headY" })
        #expect(headX.filter(for: .blendShape) == TrackingMappingEntry.DefaultMappingDefinition.headX.filter)
        #expect(headX.input(for: .blendShape)?.rangeMax == 0.5)
        #expect(headY.filter(for: .blendShape) == .none)
    }

    @Test
    func anotherInputAndTheResetKeepTheItemsThisVersionSkips() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{"headX":{"source":{"type":"tracking","input":"headX","deadZone":0.1,
         "rangeMin":-0.5,"rangeMax":0.5,"smoothing":{"type":"none"}}}}}}
        """
        var changes = try decode(file)
        var rows = changes.mappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "headX" })
        rows[index].setInput("_headY", for: .blendShape)
        rows[index].resetToDefault(for: .blendShape)
        changes.update(rows, for: .blendShape)

        #expect(try defaultChanges(changes) == ["headX": ["source": ["type": "tracking", "input": "headY", "deadZone": 0.1]]])
    }

    @Test
    func anAvatarRowOfAKindThisVersionDoesNotKnowIsKeptUnread() throws {
        // The avatar's file travels between versions, and its list keeps such a row where it was
        let file = """
        [{"source":{"type":"tracking","input":"headX","smoothing":{"type":"kalman"}},"output":{"type":"part","id":"ear"}},
         {"source":{"type":"shortcut"},"output":{"type":"part","id":"ear"}}]
        """
        let rows = try JSONDecoder().decode(SetupArray<TrackingMapping>.self, from: Data(file.utf8))
        #expect(rows.elements.isEmpty && rows.unreadableElements.count == 2)
    }

    @Test
    @MainActor
    func theMappingsOfTheAppSurviveARestart() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: TrackingMappingChanges.fileName)
        let tracking = Tracking(mappingsDirectory: directory)
        var rows = tracking.mappings.blendShape
        rows[0].isEnabled = false
        tracking.setMappings(rows, for: .blendShape)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        tracking.flushMappings()
        #expect(try saved(Tracking(mappingsDirectory: directory).mappings.blendShape) == saved(rows))

        tracking.resetMappings(for: .blendShape)
        tracking.flushMappings()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
