/// Checks on the values in a request. JSON-RPC reports a wrong one as invalid params rather than as an application error
enum APIParameter {
    static func invalid(_ name: String, _ expectation: String) -> JSONRPCErrorObject {
        JSONRPCErrorObject(code: -32602, message: "Invalid parameter \"\(name)\": \(expectation)")
    }

    static func finite(_ value: Double, of name: String) throws -> Double {
        guard value.isInAPIRange else { throw invalid(name, "expected a number \(Double.apiRangeExpectation)") }
        return value
    }

    static func positive(_ value: Double, of name: String) throws -> Double {
        guard value.isInAPIRange, value > 0 else { throw invalid(name, "expected a positive number") }
        return value
    }

    static func nonNegative(_ value: Double, of name: String, _ expectation: String = "expected a non-negative number") throws -> Double {
        guard value.isInAPIRange, value >= 0 else { throw invalid(name, expectation) }
        return value
    }

    static func fraction(_ value: Double, of name: String) throws -> Double {
        try ranged(value, in: 0...1, of: name, "expected a number from 0 to 1")
    }

    static func ranged<Value: Comparable>(
        _ value: Value, in range: ClosedRange<Value>, of name: String, _ expectation: String
    ) throws -> Value {
        guard range.contains(value) else { throw invalid(name, expectation) }
        return value
    }

    /// - Parameter name: The name of the object that holds the values, which the error reports instead of each of theirs
    static func requireFinite(_ values: [Double?], of name: String) throws {
        guard values.allSatisfy({ $0?.isInAPIRange ?? true }) else {
            throw invalid(name, "expected numbers \(Double.apiRangeExpectation)")
        }
    }

    static func vector(
        _ values: [Double], of name: String, _ expectation: String = "expected three numbers \(Double.apiRangeExpectation)"
    ) throws -> SIMD3<Float> {
        guard values.count == 3, values.allSatisfy(\.isInAPIRange) else { throw invalid(name, expectation) }
        return SIMD3(Float(values[0]), Float(values[1]), Float(values[2]))
    }
}
