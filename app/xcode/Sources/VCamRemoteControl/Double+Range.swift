extension Double {
    static let apiLimit = 1_000_000.0
    static let apiRangeExpectation = "from -1000000 to 1000000"

    /// Scenes keep their values as 32-bit floats, and one that overflows those can be neither saved
    /// nor sent back, which would break every method that returns it. The limit is far beyond any
    /// visible value and leaves room for the math done on it. False for NaN
    var isInAPIRange: Bool {
        abs(self) <= Self.apiLimit
    }
}
