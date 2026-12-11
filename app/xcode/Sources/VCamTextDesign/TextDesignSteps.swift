/// The steps the adjustment controls move a text design by. The controls stop on these values.
public enum TextDesignSteps {
    public static let width = steps(in: TextDesign.widthRange, by: 0.05)
    public static let tracking = steps(in: TextDesign.trackingRange, by: 0.02)
    public static let lineSpacing = steps(in: TextDesign.lineSpacingRange, by: 0.05)
    /// How much a thin typeface is emboldened. Beyond this the counters of the letters close up.
    public static let emboldening = steps(in: 0...0.08, by: 0.005)
    /// The width of an outline. 0 is left out because removing an outline is done by their count.
    public static let outlineWidth = steps(in: 0.01...0.3, by: 0.01)
    public static let shadowBlur = steps(in: 0...0.3, by: 0.01)
    /// How far the edge of the shadow offset pad reaches (a fraction of the font size, in every direction)
    public static let shadowOffsetReach: Float = 0.2
    /// The direction of a linear gradient (degrees). 360 is the same as 0, so it is left out.
    public static let gradientAngle = steps(in: 0...345, by: 15)
    public static let plateCornerRadius = steps(in: 0...1, by: 0.05)
    public static let platePadding = steps(in: TextDesign.Plate.paddingRange, by: 0.05)

    /// Accumulating the step loses the upper end to rounding, so decide the count first
    private static func steps(in range: ClosedRange<Double>, by step: Double) -> [Float] {
        let count = Int(((range.upperBound - range.lowerBound) / step).rounded())
        return (0...count).map { Float(range.lowerBound + Double($0) * step) }
    }
}
