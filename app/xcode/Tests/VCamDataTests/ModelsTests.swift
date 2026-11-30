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

        let data = try JSONEncoder().encode(models)
        let written = try JSONDecoder().decode(Models.self, from: data)
        #expect(written.models == models.models)
        #expect(written.unreadableModels == models.unreadableModels)
        #expect((try JSONSerialization.jsonObject(with: data) as? NSDictionary)?["version"] as? Int == Models.currentVersion)
    }
}
