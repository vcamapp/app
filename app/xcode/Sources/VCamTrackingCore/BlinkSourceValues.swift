import VCamEntity

/// Rewrites the blink pair of the face arrays (`FacePresentation`)
enum BlinkSourceValues {
    /// `values` is laid out in `TrackingMappingEntry.trackingValueKeys(for:)` order with the subject's own sides
    static func applying(_ source: BlinkSource, to values: [Float], mode: TrackingMode) -> [Float] {
        let slots = blinkSlots(for: mode)
        var values = values
        switch source {
        case .both:
            break
        case .left, .right:
            let blink = values[source == .left ? slots.left : slots.right]
            values[slots.left] = blink
            values[slots.right] = blink
        case .auto:
            // The engine blinks on its own while the tracked pair stays open
            values[slots.left] = 0
            values[slots.right] = 0
        }
        return values
    }

    private struct BlinkSlots {
        let left: Int
        let right: Int

        init(left: TrackingMappingEntry.DefaultMappingDefinition, right: TrackingMappingEntry.DefaultMappingDefinition, mode: TrackingMode) {
            let keys = TrackingMappingEntry.trackingValueKeys(for: mode)
            self.left = keys.firstIndex(of: left.key)!
            self.right = keys.firstIndex(of: right.key)!
        }
    }

    private static let blendShapeSlots = BlinkSlots(left: .blinkL, right: .blinkR, mode: .blendShape)
    private static let perfectSyncSlots = BlinkSlots(left: .eyeBlinkLeft, right: .eyeBlinkRight, mode: .perfectSync)

    private static func blinkSlots(for mode: TrackingMode) -> BlinkSlots {
        switch mode {
        case .blendShape: blendShapeSlots
        case .perfectSync: perfectSyncSlots
        }
    }
}
