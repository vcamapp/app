import simd

/// The head position a network source's calibration made the origin. Such a source reports the head
/// relative to its own camera, so until the user calibrates, x and y pass through as they are. The depth
/// is the distance from that camera, which means nothing as a movement, so the first sample's is the origin
struct HeadPositionOrigin {
    /// The user's, so it outlives a stop
    private var calibrated: SIMD3<Float>?
    /// The stream's: the person may sit elsewhere when it connects again
    private var startDepth: Float?
    private var latest: SIMD3<Float>?

    /// Makes the latest head position the origin
    mutating func calibrate() {
        calibrated = latest ?? calibrated
    }

    /// The source stopped, so its next sample starts the depth again
    mutating func restart() {
        startDepth = nil
        latest = nil
    }

    /// Moves the head position at the start of `values` (x, y, z, in `trackingValueKeys(for:)` order, with the
    /// subject's own sides so that a position stays comparable across the mirroring setting) to the origin
    mutating func rebase(_ values: inout [Float]) {
        guard values.count >= 3 else { return }
        let position = SIMD3(values[0], values[1], values[2])
        latest = position
        if startDepth == nil {
            startDepth = position.z
        }
        let origin = calibrated ?? SIMD3(0, 0, startDepth ?? position.z)
        let rebased = position - origin
        (values[0], values[1], values[2]) = (rebased.x, rebased.y, rebased.z)
    }
}
