/// Paces the face landmarks that run only to anchor the alternative hand backend. The anchor follows
/// the head, which moves little within a few frames: on recordings, refreshing it every third frame
/// cut the Vision cost by about 60% and moved wrists by about 2 mm (median).
struct HandAnchorCadence {
    static let framesBetweenRefreshes = 3

    private var framesSinceRefresh = 0

    /// Whether this frame refreshes the anchor
    mutating func refreshesAnchor() -> Bool {
        defer { framesSinceRefresh = (framesSinceRefresh + 1) % Self.framesBetweenRefreshes }
        return framesSinceRefresh == 0
    }
}
