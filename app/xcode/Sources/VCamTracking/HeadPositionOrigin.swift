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

    /// The user's, so it outlives a stop
    private var calibrated: Position?
    /// The stream's: the person may sit elsewhere when it connects again
    private var startDepth: Float?
    private var latest: Position?

    /// Makes the latest head position the origin
    mutating func calibrate() {
        calibrated = latest ?? calibrated
    }

    /// The source stopped, so its next sample starts the depth again
    mutating func restart() {
        startDepth = nil
        latest = nil
    }

    /// Moves the head position at the start of `values` (x, y, z, in `trackingValueKeys(for:)` order) to the origin
    mutating func rebase(_ values: inout [Float], mirrored: Bool) {
        guard values.count >= 3 else { return }
        let position = SIMD3(values[0], values[1], values[2])
        latest = Position(value: position, isMirrored: mirrored)
        if startDepth == nil {
            startDepth = position.z
        }
        let origin = calibrated?.value(mirrored: mirrored) ?? SIMD3(0, 0, startDepth ?? position.z)
        let rebased = position - origin
        values.replaceSubrange(0..<3, with: [rebased.x, rebased.y, rebased.z])
    }
}
