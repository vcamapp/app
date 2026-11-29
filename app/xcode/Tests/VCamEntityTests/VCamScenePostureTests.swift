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
    func postureRoundTrips() throws {
        let posture = VCamScene.Posture(isSeated: true, sittingStyle: "open", seat: "officeChair", seatColor: "gray", showsCushions: false)
        let object = VCamScene.Object(id: 0, name: "", type: .avatar(state: .zero, zoom: nil, posture: posture), isHidden: false, isLocked: false)

        let decoded = try JSONDecoder().decode(VCamScene.Object.self, from: JSONEncoder().encode(object))

        guard case let .avatar(_, _, decodedPosture) = decoded.type else {
            Issue.record("Not an avatar")
            return
        }
        #expect(decodedPosture == posture)
    }
}
