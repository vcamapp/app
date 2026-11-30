import Foundation
import Testing
@testable import VCamData

struct ModelsTests {
    @Test
    func aModelANewerVersionAddedIsKeptAndTheOthersStillRead() throws {
        let json = #"""
        {"models":[
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","type":"vrm","createdAt":0},
          {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","name":"b","type":"newType","createdAt":0}
        ],"lastModelId":"6F9619FF-8B86-D011-B42D-00C04FC964FF"}
        """#
        let models = try JSONDecoder().decode(Models.self, from: Data(json.utf8))
        #expect(models.models.map(\.name) == ["a"])
        #expect(models.lastModelId == models.models.first?.id)
        #expect(Models.directoryNames(of: models.unreadableModels) == ["b"])

        let written = try JSONDecoder().decode(Models.self, from: JSONEncoder().encode(models))
        #expect(written.models == models.models)
        #expect(written.unreadableModels == models.unreadableModels)
    }

    @Test
    func itemsANewerVersionAddedAreKept() throws {
        let json = #"""
        {"version":1,"folders":["Talk"],"models":[
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","type":"vrm","createdAt":0,"folder":"Talk"},
          {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","name":"b","type":"vrm","createdAt":0,"requires":["layers"]}
        ]}
        """#
        let models = try JSONDecoder().decode(Models.self, from: Data(json.utf8))
        #expect(models.models.map(\.name) == ["a"])
        #expect(Models.directoryNames(of: models.unreadableModels) == ["b"])

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(models)) as? NSDictionary)
        #expect(written["version"] as? Int == 1)
        #expect(written["folders"] as? [String] == ["Talk"])
        let writtenModels = try #require(written["models"] as? [NSDictionary])
        #expect(writtenModels.first?["folder"] as? String == "Talk")
        #expect(writtenModels.last?["requires"] as? [String] == ["layers"])
    }
}
