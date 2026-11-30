import Testing
import Foundation
@testable import VCamEntity

@Suite
struct VCamSceneFormatTests {
    /// The shapes earlier versions saved, items left out where they had not been added yet
    private static let earlierScene = #"""
    {"id":1,"name":"Talk","aspectRatio":0.5625,"objects":[
      {"id":-123,"name":"Avatar","type":{"avatar":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}}}}},
      {"id":2,"name":"Photo","type":{"image":{"id":"95F2553F-B269-4D6D-8E74-E073EBC53551","state":{"y":0,"x":0,"width":0.3,"height":0.8,
       "filter":{"filters":[{"id":"8F2A3C4E-0000-0000-0000-000000000001","type":{"blur":{"_0":{"radius":4}}}}]}}}}},
      {"id":3,"name":"Capture","type":{"captureDevice":{"id":"00008101","state":{"width":512,"height":512,
       "region":{"x":0,"y":0.37,"width":1,"height":0.26},"crop":{"x":0,"y":0,"width":1,"height":0.46}}}},"isHidden":false},
      {"id":4,"name":"Web","type":{"web":{"state":{"url":"https://vcamapp.github.io/widget/sns/twitter.html","fps":6,"css":"","js":"",
       "texture":{"width":340,"height":80,"region":{"x":0,"y":0,"width":0.5,"height":0.2},"crop":{"x":0,"y":0,"width":1,"height":1}}}}},
       "isHidden":false,"isLocked":false},
      {"id":5,"name":"hello","type":{"text":{"state":{"region":{"x":0,"y":0,"width":0.1,"height":0.1},"configuration":{
       "text":"hello","fontName":"HelveticaNeue-Bold","fontSize":256,"fill":{"solid":{"_0":{"red":1,"green":1,"blue":1,"alpha":1}}},
       "alignment":"leading","textTransform":"none","lineHeight":1,"letterSpacing":0,"isUnderlined":false,"hasStrikethrough":false,
       "isVertical":false,"outlines":[],"effects":[{"id":"8F2A3C4E-0000-0000-0000-000000000002","kind":{"blur":{"_0":{"radius":3}}}}]}}}},
       "isHidden":true,"isLocked":false},
      {"id":6,"name":"Rain","type":{"wind":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0.5,"y":0.2,"z":-0.8}}}},
       "isHidden":false,"isLocked":true}
    ]}
    """#

    @Test
    func aSceneEarlierVersionsSavedReadsAndIsWrittenWithTheSameItems() throws {
        var scene = try JSONDecoder().decode(VCamScene.self, from: Data(Self.earlierScene.utf8))
        scene.migrateToCurrentVersion()

        #expect(scene.objects.map(\.id) == [-123, 2, 3, 4, 5, 6])
        guard case let .image(_, image) = scene.objects[1].type, case let .text(text) = scene.objects[4].type else {
            Issue.record("The objects were not read")
            return
        }
        #expect(image.filter?.filters.map(\.type) == [.blur(.init(radius: 4))])
        #expect(text.configuration.blurs == [.init(radius: 3)])
        #expect(scene.lighting == nil)
        #expect(scene.version == VCamScene.currentVersion)

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scene)) as? NSDictionary)
        let original = try #require(try JSONSerialization.jsonObject(with: Data(Self.earlierScene.utf8)) as? NSDictionary)
        let writtenKeys = Set(written.allKeys as? [String] ?? []).subtracting([SetupGenerator.key])
        #expect(writtenKeys == Set(original.allKeys as? [String] ?? []).union(["version"]))
        #expect((written["objects"] as? [NSDictionary])?.count == 6)
    }

    @Test
    func anObjectOfAKindThisVersionDoesNotKnowMakesTheSceneUnreadable() {
        let json = #"""
        {"id":1,"name":"Talk","version":2,"objects":[{"id":7,"name":"Second","type":{"avatar2":{"model":"a"}},"isHidden":false}]}
        """#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(VCamScene.self, from: Data(json.utf8))
        }
    }
}
