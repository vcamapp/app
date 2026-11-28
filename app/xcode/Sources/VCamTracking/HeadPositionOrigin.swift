import simd

/// The head position a network source's calibration made the origin. Such a source reports the head
/// relative to its own camera, so until the user calibrates, x and y pass through as they are. The depth
/// is the distance from that camera, which means nothing as a movement, so the first sample's is the origin
struct HeadPositionOrigin {
    private struct Position {
        var value: SIMD3<Float>
        /// The x of a mirrored sample is negated, so a position is only comparable under the same setting
        var isMirrored: Bool

        func value(mirrored: Bool) -> SIMD3<Float> {
            mirrored == isMirrored ? value : SIMD3(-value.x, value.y, value.z)
        }
    }

    private var origin: Position?
    private var latest: Position?

    /// Makes the latest head position the origin
    mutating func calibrate() {
        origin = latest ?? origin
    }

    /// Moves the head position at the start of `values` (x, y, z, in `trackingValueKeys(for:)` order) to the origin
    mutating func rebase(_ values: inout [Float], mirrored: Bool) {
        guard values.count >= 3 else { return }
        let position = SIMD3(values[0], values[1], values[2])
        latest = Position(value: position, isMirrored: mirrored)
        let origin = origin ?? Position(value: SIMD3(0, 0, position.z), isMirrored: mirrored)
        self.origin = origin
        let rebased = position - origin.value(mirrored: mirrored)
        values.replaceSubrange(0..<3, with: [rebased.x, rebased.y, rebased.z])
    }
}
