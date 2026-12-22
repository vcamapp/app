import Testing
@testable import VCamRemoteControl

/// Pins the messages, which clients show as they are
@Suite
struct APIParameterTests {
    private func message(_ body: () throws -> Void) -> String? {
        do {
            try body()
            return nil
        } catch {
            return (error as? JSONRPCErrorObject)?.message
        }
    }

    @Test
    func valuesInRangePassThrough() throws {
        #expect(try APIParameter.finite(-1_000_000, of: "x") == -1_000_000)
        #expect(try APIParameter.positive(0.5, of: "width") == 0.5)
        #expect(try APIParameter.nonNegative(0, of: "blur") == 0)
        #expect(try APIParameter.fraction(1, of: "weight") == 1)
        #expect(try APIParameter.ranged(60, in: 1...60, of: "fps", "") == 60)
        #expect(try APIParameter.vector([1, 2, 3], of: "position") == SIMD3(1, 2, 3))
        try APIParameter.requireFinite([nil, 0, 1_000_000], of: "placement")
    }

    @Test
    func wrongValuesAreNamedWithWhatIsExpected() {
        #expect(message { _ = try APIParameter.finite(1e300, of: "x") }
            == #"Invalid parameter "x": expected a number from -1000000 to 1000000"#)
        #expect(message { _ = try APIParameter.positive(0, of: "width") } == #"Invalid parameter "width": expected a positive number"#)
        #expect(message { _ = try APIParameter.nonNegative(-1, of: "blur") }
            == #"Invalid parameter "blur": expected a non-negative number"#)
        #expect(message { _ = try APIParameter.fraction(1.1, of: "weight") }
            == #"Invalid parameter "weight": expected a number from 0 to 1"#)
        #expect(message { try APIParameter.requireFinite([0, 1e300], of: "camera") }
            == #"Invalid parameter "camera": expected numbers from -1000000 to 1000000"#)
        #expect(message { _ = try APIParameter.vector([0, 1], of: "position") }
            == #"Invalid parameter "position": expected three numbers from -1000000 to 1000000"#)
    }

    @Test
    func notANumberIsRejected() {
        #expect(message { _ = try APIParameter.finite(.nan, of: "x") } != nil)
        #expect(message { _ = try APIParameter.fraction(.nan, of: "weight") } != nil)
        #expect(message { try APIParameter.requireFinite([.nan], of: "camera") } != nil)
    }
}
