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
        #expect(objects.map { $0["id"] as? Int } == [-123, 7, 8])
        #expect(objects[1]["type"] as? NSDictionary == ["avatar2": ["model": "a"]])
    }

    @Test
    func anObjectANewerVersionAddedStaysWhereItWasWhenTheOthersChange() throws {
        let json = #"""
        {"id":1,"name":"Talk","version":2,"objects":[
          {"id":1,"name":"Back","type":{"wind":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}}}},"isHidden":false},
          {"id":2,"name":"Stage","type":{"stage":{"model":"a"}},"isHidden":false},
          {"id":3,"name":"Avatar","type":{"avatar":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}}}},"isHidden":false}
        ]}
        """#
        var scene = try JSONDecoder().decode(VCamScene.self, from: Data(json.utf8))
        scene.objects.removeFirst()
        scene.objects.append(.init(id: 4, name: "Front", type: .wind(state: .zero), isHidden: false, isLocked: false))

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scene)) as? NSDictionary)
        #expect((written["objects"] as? [NSDictionary])?.map { $0["id"] as? Int } == [2, 3, 4])
    }

    @Test
    func itemsANewerVersionAddedInsideAnObjectAreKept() throws {
        let json = #"""
        {"id":1,"name":"Talk","version":2,"objects":[
          {"id":3,"name":"Avatar","opacity":0.5,"isHidden":false,"type":{"avatar":{"outline":true,
           "state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0},"scale":2}}}}
        ],"lighting":{"azimuth":0,"elevation":30,"shadow":0.5,"shadowColor":{"red":0,"green":0,"blue":0,"alpha":1},"softness":0.2}}
        """#
        var scene = try JSONDecoder().decode(VCamScene.self, from: Data(json.utf8))
        scene.objects[0].name = "Me"
        scene.objects[0].type = .avatar(state: .init(position: .init(vector: .one), rotation: .zero), zoom: nil, posture: nil)
        scene.lighting?.elevation = 45

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scene)) as? NSDictionary)
        let object = try #require((written["objects"] as? [NSDictionary])?.first)
        #expect(object["name"] as? String == "Me")
        #expect(object["opacity"] as? Double == 0.5)
        let avatar = try #require((object["type"] as? NSDictionary)?["avatar"] as? NSDictionary)
        #expect(avatar["outline"] as? Bool == true)
        #expect((avatar["state"] as? NSDictionary)?["scale"] as? Int == 2)
        #expect(((avatar["state"] as? NSDictionary)?["position"] as? NSDictionary)?["x"] as? Int == 1)
        let lighting = try #require(written["lighting"] as? NSDictionary)
        #expect(lighting["softness"] as? Double == 0.2 && lighting["elevation"] as? Int == 45)
    }

    @Test
    func anObjectThatNeedsAnUnknownFeatureIsLeftOutAndKept() throws {
        let json = #"""
        {"id":1,"name":"Talk","version":2,"objects":[
          {"id":3,"name":"Avatar","isHidden":false,"type":{"avatar":{
           "state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}},"requires":["layers"]}}}
        ],"lighting":{"azimuth":0,"elevation":30,"shadow":0.5,"shadowColor":{"red":0,"green":0,"blue":0,"alpha":1},"requires":["areaLight"]}}
        """#
        let scene = try JSONDecoder().decode(VCamScene.self, from: Data(json.utf8))
        #expect(scene.objects.isEmpty)
        #expect(scene.lighting == nil)
        #expect(!scene.isWrittenByNewerVersion)

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scene)) as? NSDictionary)
        #expect((written["objects"] as? [NSDictionary])?.count == 1)
        #expect((written["lighting"] as? NSDictionary)?["requires"] as? [String] == ["areaLight"])
    }

    @Test
    func aSceneOfANewerVersionIsMarkedAndKeepsItsVersion() throws {
        var scene = try JSONDecoder().decode(VCamScene.self, from: Data(#"{"id":1,"name":"Talk","version":3,"objects":[]}"#.utf8))
        scene.migrateToCurrentVersion()
        #expect(scene.isWrittenByNewerVersion)
        #expect(scene.version == 3)
    }

    @Test
    func aSceneThatNeedsAnUnknownFeatureIsMarked() throws {
        let json = #"{"id":1,"name":"Talk","version":2,"requires":["layers"],"objects":[]}"#
        let scene = try JSONDecoder().decode(VCamScene.self, from: Data(json.utf8))
        #expect(scene.isWrittenByNewerVersion)
    }
}

@Suite
struct VCamSceneListFormatTests {
    private static let image = #"""
    {"id":1,"name":"Talk","version":2,"objects":[
      {"id":5,"name":"Photo","isHidden":false,"type":{"image":{"id":"a.png","state":{"x":0,"y":0,"width":1,"height":1,
       "filter":{"filters":[
         {"id":"8F2A3C4E-0000-0000-0000-000000000001","type":{"blur":{"_0":{"radius":4}}}},
         {"id":"8F2A3C4E-0000-0000-0000-000000000002","type":{"glow":{"_0":{"radius":2}}}},
         {"id":"8F2A3C4E-0000-0000-0000-000000000003","type":{"blur":{"_0":{"radius":8}}},"requires":["mask"]}
       ]}}}}}
    ]}
    """#

    private func filters(of scene: VCamScene) -> [ImageFilterConfiguration.Filter] {
        guard case let .image(_, state) = scene.objects.first?.type else { return [] }
        return state.filter?.filters ?? []
    }

    @Test
    func aFilterOfANewerKindIsSkippedAndTheImageStillShows() throws {
        let scene = try JSONDecoder().decode(VCamScene.self, from: Data(Self.image.utf8))

        #expect(filters(of: scene).map(\.type) == [.blur(.init(radius: 4))])
    }

    @Test
    func filtersThisVersionCannotUseAreWrittenBackInTheirPlaceAfterAnEdit() throws {
        var scene = try JSONDecoder().decode(VCamScene.self, from: Data(Self.image.utf8))
        guard case .image(let id, var state) = scene.objects[0].type, var filter = state.filter else {
            Issue.record("The image was not read")
            return
        }
        filter.filters.append(.init(id: UUID(uuidString: "8F2A3C4E-0000-0000-0000-000000000004")!, type: .blur(.init(radius: 1))))
        state.filter = filter
        scene.objects[0].type = .image(id: id, state: state)

        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scene)) as? NSDictionary)
        let objects = try #require(written["objects"] as? [NSDictionary])
        let image = try #require((objects[0]["type"] as? NSDictionary)?["image"] as? NSDictionary)
        let writtenFilters = try #require(((image["state"] as? NSDictionary)?["filter"] as? NSDictionary)?["filters"] as? [NSDictionary])
        #expect(writtenFilters.map { ($0["id"] as? String)?.suffix(1) } == ["1", "2", "3", "4"])
        #expect(writtenFilters[2]["requires"] as? [String] == ["mask"])
    }

    @Test
    func anEffectOfANewerKindIsSkippedAndTheTextStillShows() throws {
        let json = #"""
        {"text":"Hi","fontName":"HelveticaNeue","fontSize":256,"fill":{"solid":{"_0":{"red":1,"green":1,"blue":1,"alpha":1}}},
         "alignment":"center","textTransform":"none","lineHeight":1,"letterSpacing":0,"isUnderlined":false,
         "hasStrikethrough":false,"isVertical":false,"outlines":[],"effects":[
           {"id":"8F2A3C4E-0000-0000-0000-000000000001","kind":{"glow":{"_0":{"radius":2}}}},
           {"id":"8F2A3C4E-0000-0000-0000-000000000002","kind":{"blur":{"_0":{"radius":3}}}}
         ]}
        """#
        var configuration = try JSONDecoder().decode(TextObjectConfiguration.self, from: Data(json.utf8))
        #expect(configuration.blurs == [.init(radius: 3)])

        configuration.effects.removeAll()
        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(configuration)) as? NSDictionary)
        let effects = try #require(written["effects"] as? [NSDictionary])
        #expect(effects.map { ($0["id"] as? String)?.suffix(1) } == ["1"])
    }
}
