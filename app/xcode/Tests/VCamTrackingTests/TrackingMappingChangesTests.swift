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
        let expected: NSDictionary = [
            "mode": "blendShape", "isEnabled": false,
            "source": ["type": "tracking", "input": "eyeX"], "output": ["type": "standard", "name": "eyeX"],
        ]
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

        let removed: NSDictionary = ["perfectSync": [
            ["source": ["type": "tracking", "input": "TongueOut"], "output": ["type": "expression", "name": "TongueOut"]],
        ]]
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
    func whatANewerVersionWroteIsKept() throws {
        let file = """
        {"version":1,"theme":"dark","removedDefaults":{"blendShape":[
        {"source":{"type":"tracking","input":"newInput"},"output":{"type":"standard","name":"newOutput"}},
        {"source":{"type":"tracking","input":"eyeX"},"output":{"type":"standard","name":"eyeX"}},
        {"source":{"type":"tracking","input":"eyeY"},"output":{"type":"standard","name":"eyeY"},"requires":["condition"]}
        ]},"mappings":[
        {"mode":"blendShape","source":{"type":"shortcut"},"output":{"type":"standard","name":"headX"}},
        {"mode":"fullBody","source":{"type":"tracking","input":"headX"},"output":{"type":"standard","name":"headX"}},
        5]}
        """
        var changes = try JSONDecoder().decode(TrackingMappingChanges.self, from: Data(file.utf8))
        let defaults = TrackingMapping.defaultMappings(for: .blendShape)
        #expect(changes.mappings(for: .blendShape) == defaults.filter { $0.inputName != "eyeX" })

        changes.update(defaults, for: .blendShape)

        let written = try json(changes)
        #expect(written["theme"] as? String == "dark")
        let removed = try #require((written["removedDefaults"] as? NSDictionary)?["blendShape"] as? [NSDictionary])
        #expect(removed.map { ($0["source"] as? NSDictionary)?["input"] as? String } == ["newInput", "eyeY"])
        #expect((written["mappings"] as? [Any])?.count == 3)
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
        {"mode":"blendShape","source":{"type":"tracking","input":"headX"},"output":{"type":"standard","name":"headX"},
         "inputs":{"blendShape":{"rangeMax":0.5}}},
        {"mode":"blendShape","source":{"type":"tracking","input":"headY"},"output":{"type":"standard","name":"headY"},
         "inputs":{"blendShape":{"smoothing":{"type":"none"}}}}]}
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
        {"mode":"blendShape","source":{"type":"tracking","input":"headX"},"output":{"type":"standard","name":"headX"},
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
