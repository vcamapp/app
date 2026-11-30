import Foundation
import Testing
import VCamEntity

@Suite
struct SetupPreservedTests {
    private struct Value: Codable, Sendable {
        struct Item: Codable, Sendable {
            var id: Int?
            var amount: Int
        }

        var items: [Item]
    }

    private func written(_ value: SetupPreserved<Value>) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    @Test
    func itemsANewerVersionAddedInsideAListAreKept() throws {
        let json = #"{"items":[{"amount":1,"color":"red"},{"amount":2}]}"#
        var preserved = try JSONDecoder().decode(SetupPreserved<Value>.self, from: Data(json.utf8))
        preserved.value.items[1].amount = 3

        let items = try #require(try written(preserved)["items"] as? [NSDictionary])
        #expect(items == [["amount": 1, "color": "red"], ["amount": 3]])
    }

    @Test
    func anElementWithAnIDKeepsItsItemsWhenTheListChanges() throws {
        let json = #"{"items":[{"id":1,"amount":1},{"id":2,"amount":2,"color":"red"}]}"#
        var preserved = try JSONDecoder().decode(SetupPreserved<Value>.self, from: Data(json.utf8))
        preserved.value.items.removeFirst()
        preserved.value.items.append(.init(id: 3, amount: 3))

        let items = try #require(try written(preserved)["items"] as? [NSDictionary])
        #expect(items == [["id": 2, "amount": 2, "color": "red"], ["id": 3, "amount": 3]])
    }

    @Test
    func anElementWithoutAnIDLeavesItsItemsWhenTheListChangesLength() throws {
        // Without an ID, the place no longer tells which element the items belonged to
        let json = #"{"items":[{"amount":1,"color":"red"},{"amount":2}]}"#
        var preserved = try JSONDecoder().decode(SetupPreserved<Value>.self, from: Data(json.utf8))
        preserved.value.items.removeFirst()

        let items = try #require(try written(preserved)["items"] as? [NSDictionary])
        #expect(items == [["amount": 2]])
    }

    @Test
    func aRequirementInsideAListMakesTheValueUnreadable() {
        let json = #"{"items":[{"amount":1,"requires":["unit"]}]}"#
        #expect(throws: SetupRequirementError.self) {
            try JSONDecoder().decode(SetupPreserved<Value>.self, from: Data(json.utf8))
        }
    }
}
