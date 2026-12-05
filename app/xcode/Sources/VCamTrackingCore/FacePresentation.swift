import VCamEntity

/// The last step of every face array before it leaves for the avatar, so the blink and mirroring
/// settings apply the same way to every tracking source and mode
public enum FacePresentation {
    /// - Parameter values: laid out in `TrackingMappingEntry.trackingValueKeys(for: mode)` order with the subject's own
    ///   sides, as the builders make them. The blink setting picks an eye before mirroring, so "left" is always the subject's
    public static func presenting(_ values: [Float], mode: TrackingMode, blinkSource: BlinkSource, mirrored: Bool) -> [Float] {
        let values = BlinkSourceValues.applying(blinkSource, to: values, mode: mode)
        return mirrored ? FaceTransformValues.mirrored(values, mode: mode) : values
    }
}
