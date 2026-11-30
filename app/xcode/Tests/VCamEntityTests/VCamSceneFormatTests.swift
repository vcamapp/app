import Testing
import Foundation
@testable import VCamEntity

@Suite
struct VCamSceneFormatTests {
    @Test
    func objectsAndItemsOfANewerVersionAreKeptAndTheOthersStillRead() throws {
        let json = #"""
        {"id":1,"name":"Talk","version":2,"aspectRatio":1.5,"theme":{"dark":true},"objects":[
          {"id":-123,"name":"","type":{"avatar":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}}}},"isHidden":false},
          {"id":7,"name":"Second","type":{"avatar2":{"model":"a"}},"isHidden":false},
          {"id":8,"name":"Rain","type":{"wind":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}}}},"isHidden":true}
        ]}
        """#

        let scene = try JSONDecoder().decode(VCamScene.self, from: Data(json.utf8))

        #expect(scene.objects.map(\.id) == [-123, 8])
        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scene)) as? NSDictionary)
        #expect(written["theme"] as? NSDictionary == ["dark": true])
        let objects = try #require(written["objects"] as? [NSDictionary])
        #expect(objects.map { $0["id"] as? Int } == [-123, 8, 7])
        #expect(objects[2]["type"] as? NSDictionary == ["avatar2": ["model": "a"]])
    }
}
