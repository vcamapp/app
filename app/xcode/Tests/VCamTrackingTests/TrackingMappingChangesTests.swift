import Foundation
import Testing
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
        #expect(written["inputs"] == nil)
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
    func whatANewerVersionWroteIsKept() throws {
        let file = """
        {"version":1,"theme":"dark","defaults":{"blendShape":{
         "newDefault":{"removed":true},"eyeX":{"removed":true},"headX":{"source":{"type":"shortcut"}},
         "headY":{"source":{"type":"tracking","input":"headY","delay":0.1},"isEnabled":false},"otherDefault":{"isEnabled":false}},
         "fullBody":{"headX":{"isEnabled":false}}},
         "mappings":[{"mode":"fullBody","source":{"type":"tracking","input":"headX"},"output":{"type":"standard","name":"headX"}},5]}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        let defaults = TrackingMapping.defaultMappings(for: .blendShape)
        var rows = changes.mappings(for: .blendShape)
        // A change this version cannot use leaves the default row out instead of moving the output in another way
        #expect(rows.compactMap(\.defaultID) == defaults.compactMap(\.defaultID).filter { $0 != "eyeX" && $0 != "headX" })

        let index = try #require(rows.firstIndex { $0.defaultID == "headY" })
        rows[index].isEnabled = true
        rows[index].setInputRange(min: -30, max: 30, for: .blendShape)
        changes.update(rows, for: .blendShape)

        let written = try json(changes)
        #expect(written["theme"] as? String == "dark")
        let blendShape = try #require(try defaultChanges(changes))
        #expect(blendShape["eyeX"] as? NSDictionary == ["removed": true])
        #expect(blendShape["newDefault"] as? NSDictionary == ["removed": true])
        #expect(blendShape["otherDefault"] as? NSDictionary == ["isEnabled": false])
        #expect(blendShape["headX"] as? NSDictionary == ["source": ["type": "shortcut"]])
        let headY = try #require(blendShape["headY"] as? NSDictionary)
        #expect(headY["source"] as? NSDictionary == ["type": "tracking", "input": "headY", "delay": 0.1])
        #expect(headY["isEnabled"] == nil)
        #expect(try defaultChanges(changes, "fullBody") == ["headX": ["isEnabled": false]])
        #expect((written["mappings"] as? [Any])?.count == 2)
    }

    @Test
    func aValueThatNeedsAnUnknownFeatureIsLeftUnusedAndKept() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{
         "headX":{"source":{"type":"tracking","input":"headX","requires":["condition"]}},
         "headY":{"inputs":{"blendShape":{"smoothing":{"type":"oneEuro","smoothness":0.5,"response":0.5,"requires":["adaptive"]}}}}}}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        let rows = changes.mappings(for: .blendShape)
        #expect(!rows.contains { $0.defaultID == "headX" })
        let headY = try #require(rows.first { $0.defaultID == "headY" })
        #expect(headY.filter(for: .blendShape) == TrackingMappingEntry.DefaultMappingDefinition.headY.filter)

        changes.update(rows, for: .blendShape)
        let written = try #require(try defaultChanges(changes))
        #expect(written.count == 2)
        #expect(((written["headX"] as? NSDictionary)?["source"] as? NSDictionary)?["requires"] as? [String] == ["condition"])
    }

    @Test
    func aRowThatCannotBeReadStillHidesTheDefaultRowItChanges() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{
         "eyeX":{"inputs":{"blendShape":{"requires":["deadZone"],"deadZone":0.1}}},"eyeY":{"removed":"later"}}}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        for id in ["eyeX", "eyeY"] {
            #expect(!changes.mappings(for: .blendShape).contains { $0.defaultID == id })
            #expect(!changes.defaultMappings(for: .blendShape).contains { $0.defaultID == id })
        }

        var rows = changes.defaultMappings(for: .blendShape)
        rows[0].isEnabled = false
        changes.update(rows, for: .blendShape)
        let written = try #require(try defaultChanges(changes))
        #expect(written.count == 3)
        #expect(written["eyeX"] as? NSDictionary == ["inputs": ["blendShape": ["requires": ["deadZone"], "deadZone": 0.1]]])
        #expect(written["eyeY"] as? NSDictionary == ["removed": "later"])
    }

    @Test
    func aSourceAndOutputWrittenOutStayWrittenWhenTheyEqualTheDefault() throws {
        // A later version whose default row takes another input writes the input the user chose, which can be the
        // input of this version's default
        let file = """
        {"version":1,"defaults":{"blendShape":{"eyeX":{
         "source":{"type":"tracking","input":"eyeX"},"output":{"type":"standard","name":"eyeX"}}}}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        changes.update(changes.mappings(for: .blendShape), for: .blendShape)

        let expected: NSDictionary = ["eyeX": ["source": ["type": "tracking", "input": "eyeX"], "output": ["type": "standard", "name": "eyeX"]]]
        #expect(try defaultChanges(changes) == expected)
    }

    @Test
    func resettingLeavesOutTheDefaultRowsWhoseChangesCannotBeUsed() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{"headX":{"source":{"type":"shortcut"}},"eyeY":{"removed":true}}}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        let rows = changes.defaultMappings(for: .blendShape)
        #expect(rows.compactMap(\.defaultID) == TrackingMapping.defaultMappings(for: .blendShape).compactMap(\.defaultID).filter { $0 != "headX" })

        changes.update(rows, for: .blendShape)
        #expect(try defaultChanges(changes) == ["headX": ["source": ["type": "shortcut"]]])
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
        {"version":1,"defaults":{"blendShape":{"headX":{
         "inputs":{"blendShape":{"smoothing":{"type":"oneEuro","smoothness":0.5,"response":0.5,"derivativeCutoff":0.7}}}}}}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        var rows = changes.mappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "headX" })
        rows[index].setFilter(.oneEuro(minCutoff: 0.4, beta: 0.5), for: .blendShape)
        changes.update(rows, for: .blendShape)

        let expected: NSDictionary = ["headX": ["inputs": [
            "blendShape": ["smoothing": ["type": "oneEuro", "smoothness": 0.4, "response": 0.5, "derivativeCutoff": 0.7]]]]]
        #expect(try defaultChanges(changes) == expected)
    }

    @Test
    func aChosenSmoothingLeavesTheRangeToTheDefault() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputKey(for: .blendShape) == "_headX" })
        rows[index].setFilter(.oneEuro(minCutoff: 0.5, beta: 0.25), for: .blendShape)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let inputs: NSDictionary = ["blendShape": ["smoothing": ["type": "oneEuro", "smoothness": 0.5, "response": 0.25]]]
        #expect((try defaultChanges(changes)?["headX"] as? NSDictionary)?["inputs"] as? NSDictionary == inputs)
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
            "output": ["rangeMin": 0, "rangeMax": 1],
            "inputs": ["blendShape": ["rangeMin": 0.2, "rangeMax": 0.8, "smoothing": ["type": "oneEuro", "smoothness": 0.3, "response": 1]]],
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
        #expect(try written(reset) == ["mode": "blendShape"])

        var otherInput = mapping
        otherInput.setInput("_mouth", for: .blendShape)
        #expect((try written(otherInput))["inputs"] as? NSDictionary == ["blendShape": ["smoothing": ["type": "none"]]])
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
        #expect(written["inputs"] as? NSDictionary == ["blendShape": ["rangeMin": -30, "rangeMax": 90]])
        #expect((written["output"] as? NSDictionary)?["rangeMin"] as? Float == -45)
        #expect((written["output"] as? NSDictionary)?["rangeMax"] as? Float == 90)
    }

    @Test
    func aRangeReadWithOneEndTakesTheOtherFromThisVersion() throws {
        // Both ends are written from then on, so that a later default never meets the chosen end and reverses the range
        var changes = try decode("""
        {"version":1,"defaults":{"blendShape":{"blinkLeft":{"output":{"rangeMax":0.7},"inputs":{"blendShape":{"rangeMin":0.5}}}}}}
        """)
        let rows = changes.mappings(for: .blendShape)
        let entry = try #require(rows.first { $0.defaultID == "blinkLeft" }?.entry(for: .blendShape))
        #expect(entry.input.rangeMin == 0.5 && entry.input.rangeMax == 0.8)
        #expect(entry.outputKey.rangeMin == 0 && entry.outputKey.rangeMax == 0.7)

        changes.update(rows, for: .blendShape)
        let expected: NSDictionary = ["blinkLeft": ["output": ["rangeMin": 0, "rangeMax": 0.7],
                                                     "inputs": ["blendShape": ["rangeMin": 0.5, "rangeMax": 0.8]]]]
        #expect(try defaultChanges(changes) == expected)
    }

    @Test
    func aRangeReadFromSomeoneElseIsNeitherClampedNorTurned() throws {
        let changes = try decode("""
        {"version":1,"defaults":{"blendShape":{"headX":{"output":{"rangeMin":120,"rangeMax":-120},
         "inputs":{"blendShape":{"rangeMin":45,"rangeMax":-45}}}}}}
        """)
        let entry = try #require(changes.mappings(for: .blendShape).first { $0.defaultID == "headX" }?.entry(for: .blendShape))
        #expect(entry.input.rangeMin == 45 && entry.input.rangeMax == -45)
        #expect(entry.outputKey.rangeMin == 120 && entry.outputKey.rangeMax == -120 && entry.outputKey.bounds == -120...120)
    }

    // MARK: - IDs

    @Test
    func aNumberBeyondAFloatReadsAsItsLargestValue() throws {
        // A row from someone else's file stays usable, and an infinite value is never written
        let changes = try decode("""
        {"version":1,"defaults":{"blendShape":{"headX":{"inputs":{"blendShape":{"rangeMin":-1e40,"rangeMax":1e40}}}}}}
        """)
        let input = try #require(changes.mappings(for: .blendShape).first { $0.defaultID == "headX" }?.input(for: .blendShape))
        #expect(input.rangeMin == -.greatestFiniteMagnitude && input.rangeMax == .greatestFiniteMagnitude)
        #expect(throws: Never.self) { try JSONEncoder().encode(changes) }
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

        changes.update(changes.defaultMappings(for: .blendShape), for: .blendShape)
        #expect(changes.isEmpty)
    }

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
    func aRowReadWithoutAnIDGetsOneAndRowsSharingOneAreToldApart() throws {
        let id = UUID().uuidString
        let row = #"{"mode":"blendShape","source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"expression","name":"Joy"}"#
        var changes = try decode("""
        {"version":1,"mappings":[\(row)},\(row),"id":"\(id)"},\(row),"id":"\(id)"}]}
        """)
        let rows = changes.mappings(for: .blendShape).filter { $0.defaultID == nil }
        #expect(rows.count == 3 && Set(rows.map(\.id)).count == 3)
        #expect(rows[1].id.uuidString == id)

        changes.update(changes.mappings(for: .blendShape), for: .blendShape)
        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        #expect(written.map { $0["id"] as? String } == rows.map(\.id.uuidString))
        #expect(try readBack(changes).mappings(for: .blendShape).filter { $0.defaultID == nil }.map(\.id) == rows.map(\.id))
    }

    // MARK: - Rows without a mode

    @Test
    func anAddedRowWithoutAModeWorksInEachModeThatHasItsInput() throws {
        var changes = try decode("""
        {"version":1,"mappings":[
        {"source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"expression","name":"Joy"}},
        {"source":{"type":"tracking","input":"BrowInnerUp"},"output":{"type":"expression","name":"Surprised"}},
        {"mode":"blendShape","source":{"type":"tracking","input":"headX"},"output":{"type":"expression","name":"Angry"}}]}
        """)
        #expect(changes.mappings(for: .blendShape).compactMap { $0.defaultID == nil ? $0.outputKey : nil } == ["Joy", "Angry"])
        #expect(changes.mappings(for: .perfectSync).compactMap { $0.defaultID == nil ? $0.outputKey : nil } == ["Joy", "Surprised"])
        #expect(changes.mappings(for: .perfectSync).first { $0.outputKey == "Joy" }?.entry(for: .perfectSync)?.input.key == "JawOpen")

        // An edit in one mode keeps the row in every mode and in its place
        var rows = changes.mappings(for: .perfectSync)
        let index = try #require(rows.firstIndex { $0.outputKey == "Joy" })
        rows[index].isEnabled = false
        changes.update(rows, for: .perfectSync)
        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        #expect(written.map { ($0["output"] as? NSDictionary)?["name"] as? String } == ["Joy", "Surprised", "Angry"])
        #expect(written[0]["mode"] == nil && written[0]["isEnabled"] as? Bool == false)
        #expect(changes.mappings(for: .blendShape).first { $0.outputKey == "Joy" }?.isEnabled == false)

        // Deleting it in one mode deletes the row
        changes.update(changes.mappings(for: .blendShape).filter { $0.outputKey != "Joy" }, for: .blendShape)
        #expect(!changes.mappings(for: .perfectSync).contains { $0.outputKey == "Joy" })
        #expect(changes.mappings(for: .perfectSync).contains { $0.outputKey == "Surprised" })
    }

    @Test
    @MainActor
    func anEditOfARowWithoutAModeReachesTheTableOfTheOtherMode() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = """
        {"version":1,"mappings":[{"source":{"type":"tracking","input":"mouthOpen"},"output":{"type":"expression","name":"Joy"}}]}
        """
        try Data(file.utf8).write(to: directory.appending(path: TrackingMappingChanges.fileName))
        let tracking = Tracking(mappingsDirectory: directory)
        let changes = try #require(try TrackingMappingChanges.read(in: directory))
        tracking.setMappings(changes.mappings(for: .perfectSync), for: .perfectSync)

        var rows = tracking.mappings.blendShape
        let index = try #require(rows.firstIndex { $0.outputKey == "Joy" })
        rows[index].isEnabled = false
        tracking.setMappings(rows, for: .blendShape)
        #expect(tracking.mappings.perfectSync.first { $0.outputKey == "Joy" }?.isEnabled == false)
    }

    // MARK: - Removed default rows

    @Test
    func removalsOfANewerFormAreKept() throws {
        var changes = try decode("""
        {"version":1,"defaults":{"blendShape":{"eyeX":{"removed":true},"headX":{"removed":true,"since":2}},"fullBody":{"rows":["headX"]}}}
        """)
        var rows = changes.mappings(for: .blendShape)
        #expect(!rows.contains { $0.defaultID == "eyeX" } && !rows.contains { $0.defaultID == "headX" })

        rows.removeAll { $0.defaultID == "headY" }
        changes.update(rows, for: .blendShape)
        let expected: NSDictionary = ["eyeX": ["removed": true], "headX": ["removed": true, "since": 2], "headY": ["removed": true]]
        #expect(try defaultChanges(changes) == expected)
        #expect(((try json(changes))["defaults"] as? NSDictionary)?["fullBody"] as? NSDictionary == ["rows": ["headX"]])
    }

    @Test
    func theChangesOfAModeThatAreNotAnObjectMakeTheFileUnreadable() {
        // The changes of the mode could not be kept apart from what this version cannot read
        #expect(throws: (any Error).self) {
            try decode(#"{"version":1,"defaults":{"blendShape":["eyeX"]}}"#)
        }
    }

    @Test
    func aLeftOutSmoothingReadsAsTheDefaultOfTheMode() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{
         "headX":{"inputs":{"blendShape":{"rangeMax":0.5}}},"headY":{"inputs":{"blendShape":{"smoothing":{"type":"none"}}}}}}}
        """
        let rows = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8)).mappings(for: .blendShape)
        let headX = try #require(rows.first { $0.inputName == "headX" })
        let headY = try #require(rows.first { $0.inputName == "headY" })
        #expect(headX.filter(for: .blendShape) == TrackingMappingEntry.DefaultMappingDefinition.headX.filter)
        #expect(headX.input(for: .blendShape)?.rangeMax == 0.5)
        #expect(headY.filter(for: .blendShape) == .none)
    }

    @Test
    func editingARowKeepsWhatANewerVersionWrote() throws {
        let file = """
        {"version":1,"defaults":{"blendShape":{"headX":{
         "inputs":{"blendShape":{"deadZone":0.1,"smoothing":{"type":"kalman","noise":0.2}},"fullBody":{"rangeMin":0.3}}}}}}
        """
        let changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        var rows = changes.mappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputName == "headX" })
        #expect(rows[index].filter(for: .blendShape) == TrackingMappingEntry.DefaultMappingDefinition.headX.filter)

        rows[index].setInputRange(min: -0.5, max: 0.5, for: .blendShape)
        rows[index].setInput("_headY", for: .blendShape)
        rows[index].resetToDefault(for: .blendShape)
        var edited = changes
        edited.update(rows, for: .blendShape)

        // The ranges of the input left are dropped in every mode, and the reset brings back the default smoothing
        let inputs: NSDictionary = ["blendShape": ["deadZone": 0.1]]
        #expect((try defaultChanges(edited)?["headX"] as? NSDictionary)?["inputs"] as? NSDictionary == inputs)
    }

    @Test
    func anUnknownSmoothingStaysWhenTheInputChanges() throws {
        let file = """
        {"mode":"blendShape","source":{"type":"tracking","input":"headX"},"output":{"type":"standard","name":"headX"},
         "inputs":{"blendShape":{"smoothing":{"type":"kalman","noise":0.2}}}}
        """
        var row = try JSONDecoder().decode(TrackingMapping.self, from: Data(file.utf8))
        row.setInput("_headY", for: .blendShape)

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? NSDictionary)
        let inputs: NSDictionary = ["blendShape": ["smoothing": ["type": "kalman", "noise": 0.2]]]
        #expect(written["inputs"] as? NSDictionary == inputs)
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
