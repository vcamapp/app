import Testing
import Foundation
@testable import VCamEntity

@Suite
struct VCamScenePostureTests {
    @Test
    func avatarSavedBeforePostureDecodesWithoutIt() throws {
        let json = #"{"id":0,"name":"","type":{"avatar":{"state":{"position":{"x":0,"y":1,"z":2},"rotation":{"x":0,"y":0,"z":0}},"zoom":1.5}}}"#

        let object = try JSONDecoder().decode(VCamScene.Object.self, from: Data(json.utf8))

        guard case let .avatar(state, zoom, posture) = object.type else {
            Issue.record("Not an avatar")
            return
        }
        #expect(state.position.y == 1)
        #expect(zoom == 1.5)
        #expect(posture == nil)
    }

    @Test
    func avatarWithoutPostureKeepsTheFormatOlderVersionsWrote() throws {
        let object = VCamScene.Object(id: 0, name: "", type: .avatar(state: .zero, zoom: nil, posture: nil), isHidden: false, isLocked: false)

        let json = try #require(String(data: JSONEncoder().encode(object), encoding: .utf8))

        #expect(!json.contains("posture"))
    }

    @Test
    func onlyTheChosenItemsAreWrittenAndReadBack() throws {
        var posture = VCamScene.Posture()
        posture.kind = "seated"
        posture.seat = "officeChair"
        let object = VCamScene.Object(id: 0, name: "", type: .avatar(state: .zero, zoom: nil, posture: posture), isHidden: false, isLocked: false)

        let data = try JSONEncoder().encode(object)
        let decoded = try JSONDecoder().decode(VCamScene.Object.self, from: data)

        guard case let .avatar(_, _, decodedPosture) = decoded.type else {
            Issue.record("Not an avatar")
            return
        }
        #expect(decodedPosture == posture)
        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(posture)) as? NSDictionary)
        #expect(written == ["kind": "seated", "seat": "officeChair"])
    }

    @Test(arguments: [
        #"{"kind":"seated","sittingStyle":{"legs":"crossed"}}"#,
        #"{"kind":"lying","requires":["lying"]}"#,
        #""seated""#,
    ])
    func aPostureThisVersionCannotReadStandsAndIsWrittenBack(posture: String) throws {
        let json = #"{"id":0,"name":"","type":{"avatar":{"state":{"position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0}},"posture":\#(posture)}}}"#

        let object = try JSONDecoder().decode(VCamScene.Object.self, from: Data(json.utf8))

        guard case let .avatar(_, _, decodedPosture) = object.type, let decodedPosture else {
            Issue.record("No posture")
            return
        }
        #expect(decodedPosture.kind == nil)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decodedPosture), options: .fragmentsAllowed) as? NSObject
        #expect(written == (try JSONSerialization.jsonObject(with: Data(posture.utf8), options: .fragmentsAllowed) as? NSObject))
    }

    @Test
    func choosingOnAPostureThisVersionCannotReadStartsAfresh() throws {
        var posture = try JSONDecoder().decode(VCamScene.Posture.self, from: Data(#"{"kind":"lying","requires":["lying"]}"#.utf8))
        posture.kind = "seated"
        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(posture)) as? NSDictionary)
        #expect(written == ["kind": "seated"])
    }
}
