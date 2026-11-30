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
        let expected: NSDictionary = ["default": "eyeX", "mode": "blendShape", "isEnabled": false]
        #expect(written["mappings"] as? [NSDictionary] == [expected])
        #expect(written["removedDefaults"] == nil)
        #expect(try readBack(changes).mappings(for: .blendShape) == rows)
    }

    @Test
    func theRangesOfAnUnchangedSideFollowTheDefaults() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputKey(for: .blendShape) == "_blinkL" })
        rows[index].setOutputRange(min: 0.2, max: 1, for: .blendShape)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        #expect(written.first?["inputs"] == nil)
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
        added.setOutputRange(min: 0, max: 0.5, for: .perfectSync)
        rows.append(added)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .perfectSync)

        let removed: NSDictionary = ["perfectSync": ["TongueOut"]]
        #expect((try json(changes))["removedDefaults"] as? NSDictionary == removed)
        let read = try readBack(changes)
        #expect(read.mappings(for: .perfectSync) == rows)
        #expect(read.mappings(for: .blendShape) == TrackingMapping.defaultMappings(for: .blendShape))
    }

    @Test
    func aRowAddedLikeADefaultRowStaysApartFromIt() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        var added = TrackingMapping(inputKey: "_mouth", outputKey: "_mouth", mode: .blendShape)
        added.setInputRange(min: 0.5, max: 1, for: .blendShape)
        rows.append(added)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        #expect(try readBack(changes).mappings(for: .blendShape) == rows)
    }

    @Test
    func aDefaultRowWhoseInputOrOutputChangedStaysTheDefaultRow() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputName == "mouthOpen" })
        rows[index].setOutput("Joy")
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let written = try json(changes)
        let expected: NSDictionary = ["default": "mouthOpen", "mode": "blendShape", "output": ["type": "expression", "name": "Joy"]]
        #expect(written["mappings"] as? [NSDictionary] == [expected])
        #expect(written["removedDefaults"] == nil)
        #expect(try readBack(changes).mappings(for: .blendShape) == rows)
    }

    @Test
    func aChangedDefaultRowTakesWhatItLeavesOutFromTheDefault() throws {
        // A later version can change the default's input or output, and the user's change follows it
        let file = """
        {"version":1,"mappings":[{"default":"blinkLeft","mode":"blendShape","isEnabled":false}]}
        """
        let rows = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8)).mappings(for: .blendShape)
        let row = try #require(rows.first { $0.defaultID == "blinkLeft" })
        #expect(!row.isEnabled)
        #expect(row.inputName == "blinkLeft" && row.outputKey == "_blinkL")
    }

    @Test
    func whatANewerVersionWroteIsKept() throws {
        let file = """
        {"version":1,"theme":"dark","removedDefaults":{"blendShape":["newDefault","eyeX"]},"mappings":[
        {"default":"headX","mode":"blendShape","source":{"type":"shortcut"}},
        {"default":"headY","mode":"blendShape","source":{"type":"tracking","input":"headY","delay":0.1},"isEnabled":false},
        {"mode":"fullBody","source":{"type":"tracking","input":"headX"},"output":{"type":"standard","name":"headX"}},
        5,
        {"default":"newDefault","mode":"blendShape","isEnabled":false}]}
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
        #expect((written["removedDefaults"] as? NSDictionary)?["blendShape"] as? [String] == ["eyeX", "newDefault"])
        let mappings = try #require(written["mappings"] as? [Any])
        #expect(mappings.count == 5)
        let headY = try #require(mappings.compactMap { $0 as? NSDictionary }.first { $0["default"] as? String == "headY" })
        #expect(headY["source"] as? NSDictionary == ["type": "tracking", "input": "headY", "delay": 0.1])
        #expect(headY["isEnabled"] == nil)
        #expect(mappings.contains { ($0 as? NSDictionary)?["default"] as? String == "headX" })
        #expect(mappings.contains { ($0 as? NSDictionary)?["default"] as? String == "newDefault" })
    }

    @Test
    func aValueThatNeedsAnUnknownFeatureIsLeftUnusedAndKept() throws {
        let file = """
        {"version":1,"mappings":[
        {"default":"headX","mode":"blendShape","source":{"type":"tracking","input":"headX","requires":["condition"]}},
        {"default":"headY","mode":"blendShape","inputs":{"blendShape":{"smoothing":{"type":"oneEuro","minCutoff":0.5,"beta":0.5,"requires":["adaptive"]}}}}]}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        let rows = changes.mappings(for: .blendShape)
        #expect(!rows.contains { $0.defaultID == "headX" })
        let headY = try #require(rows.first { $0.defaultID == "headY" })
        #expect(headY.filter(for: .blendShape) == TrackingMappingEntry.DefaultMappingDefinition.headY.filter)

        changes.update(rows, for: .blendShape)
        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        #expect(written.count == 2)
        #expect(written.contains { (($0["source"] as? NSDictionary)?["requires"] as? [String]) == ["condition"] })
    }

    @Test
    func aRowThatCannotBeReadStillHidesTheDefaultRowItChanges() throws {
        let file = """
        {"version":1,"mappings":[
        {"default":"eyeX","mode":"blendShape","inputs":{"blendShape":{"requires":["deadZone"],"deadZone":0.1}}}]}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        #expect(!changes.mappings(for: .blendShape).contains { $0.defaultID == "eyeX" })
        #expect(!changes.defaultMappings(for: .blendShape).contains { $0.defaultID == "eyeX" })

        var rows = changes.defaultMappings(for: .blendShape)
        rows[0].isEnabled = false
        changes.update(rows, for: .blendShape)
        let written = try json(changes)
        #expect(written["removedDefaults"] == nil)
        let mappings = try #require(written["mappings"] as? [NSDictionary])
        #expect(mappings.filter { $0["default"] as? String == "eyeX" }.count == 1)
    }

    @Test
    func aSourceAndOutputWrittenOutStayWrittenWhenTheyEqualTheDefault() throws {
        // A later version whose default row takes another input writes the input the user chose, which can be the
        // input of this version's default
        let file = """
        {"version":1,"mappings":[{"default":"eyeX","mode":"blendShape",
         "source":{"type":"tracking","input":"eyeX"},"output":{"type":"standard","name":"eyeX"}}]}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        changes.update(changes.mappings(for: .blendShape), for: .blendShape)

        let expected: NSDictionary = ["default": "eyeX", "mode": "blendShape",
                                      "source": ["type": "tracking", "input": "eyeX"], "output": ["type": "standard", "name": "eyeX"]]
        #expect((try json(changes))["mappings"] as? [NSDictionary] == [expected])
    }

    @Test
    func resettingLeavesOutTheDefaultRowsWhoseChangesCannotBeUsed() throws {
        let file = """
        {"version":1,"mappings":[{"default":"headX","mode":"blendShape","source":{"type":"shortcut"}}],
         "removedDefaults":{"blendShape":["eyeY"]}}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        let rows = changes.defaultMappings(for: .blendShape)
        #expect(rows.compactMap(\.defaultID) == TrackingMapping.defaultMappings(for: .blendShape).compactMap(\.defaultID).filter { $0 != "headX" })

        changes.update(rows, for: .blendShape)
        let written = try json(changes)
        #expect(written["removedDefaults"] == nil)
        #expect((written["mappings"] as? [NSDictionary])?.count == 1)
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
        {"version":1,"mappings":[{"default":"headX","mode":"blendShape",
         "inputs":{"blendShape":{"smoothing":{"type":"oneEuro","minCutoff":0.5,"beta":0.5,"derivativeCutoff":0.7}}}}]}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        var rows = changes.mappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.defaultID == "headX" })
        rows[index].setFilter(.oneEuro(minCutoff: 0.4, beta: 0.5), for: .blendShape)
        changes.update(rows, for: .blendShape)

        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        let expected: NSDictionary = ["default": "headX", "mode": "blendShape", "inputs": [
            "blendShape": ["smoothing": ["type": "oneEuro", "minCutoff": 0.4, "beta": 0.5, "derivativeCutoff": 0.7]]]]
        #expect(written == [expected])
    }

    @Test
    func aChangedSmoothingKeepsTheRangeAtTheDefault() throws {
        var rows = TrackingMapping.defaultMappings(for: .blendShape)
        let index = try #require(rows.firstIndex { $0.inputKey(for: .blendShape) == "_headX" })
        rows[index].setFilter(.oneEuro(minCutoff: 0.5, beta: 0.25), for: .blendShape)
        rows[index].setInputRange(min: -1, max: rows[index].input(for: .blendShape)?.rangeMax ?? 0, for: .blendShape)
        var changes = TrackingMappingChanges()
        changes.update(rows, for: .blendShape)

        let written = try #require((try json(changes))["mappings"] as? [NSDictionary])
        let inputs: NSDictionary = ["blendShape": ["rangeMin": -1, "smoothing": ["type": "oneEuro", "minCutoff": 0.5, "beta": 0.25]]]
        #expect(written.first?["inputs"] as? NSDictionary == inputs)
        #expect(try readBack(changes).mappings(for: .blendShape) == rows)
    }

    @Test
    func aLeftOutSmoothingReadsAsTheDefaultOfTheMode() throws {
        let file = """
        {"version":1,"mappings":[
        {"default":"headX","mode":"blendShape","inputs":{"blendShape":{"rangeMax":0.5}}},
        {"default":"headY","mode":"blendShape","inputs":{"blendShape":{"smoothing":{"type":"none"}}}}]}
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
        {"version":1,"mappings":[
        {"default":"headX","mode":"blendShape",
         "inputs":{"blendShape":{"deadZone":0.1,"smoothing":{"type":"kalman","noise":0.2}},"fullBody":{"rangeMin":0.3}}}]}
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

        let written = try #require((try json(edited))["mappings"] as? [NSDictionary])
        // The ranges of the input left are dropped in every mode, and the reset brings back the default smoothing
        let inputs: NSDictionary = ["blendShape": ["deadZone": 0.1]]
        #expect(written.first?["inputs"] as? NSDictionary == inputs)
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
        #expect(Tracking(mappingsDirectory: directory).mappings.blendShape == rows)

        tracking.resetMappings(for: .blendShape)
        tracking.flushMappings()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
