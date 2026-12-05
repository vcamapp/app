import Foundation

/// Where the camera is, in the engine's scene space: the position in meters and Euler angles in
/// degrees applied in z, x, y order for 3D, and the orthographic zoom for 2D. The scene stores the same values
public struct CameraView: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var rotation: SIMD3<Float>
    public var zoom: Float

    public init(position: SIMD3<Float>, rotation: SIMD3<Float>, zoom: Float) {
        self.position = position
        self.rotation = rotation
        self.zoom = zoom
    }

    /// Each angle turns the short way round, and the zoom changes by a steady ratio as an adjustment does
    public func interpolated(to target: Self, progress: Float) -> Self {
        let turn = target.rotation - rotation
        return .init(
            position: position + (target.position - position) * progress,
            rotation: rotation + SIMD3(Self.shortTurn(turn.x), Self.shortTurn(turn.y), Self.shortTurn(turn.z)) * progress,
            zoom: zoom * pow(target.zoom / zoom, progress)
        )
    }

    /// Moves as `interpolated(to:progress:)` does, but when both views look at one point, swings around it at a
    /// distance that changes by a steady ratio. A turn then keeps that point in frame instead of cutting through it
    public func swung(to target: Self, progress: Float) -> Self {
        var view = interpolated(to: target, progress: progress)
        guard let distances = distancesToSharedFocus(with: target) else { return view }
        let focus = position + forward * distances.own
        let targetFocus = target.position + target.forward * distances.target
        let distance = distances.own * pow(distances.target / distances.own, progress)
        view.position = focus + (targetFocus - focus) * progress - view.forward * distance
        return view
    }

    /// The engine's camera looks along +z, turned by the pitch around x and then the yaw around y
    private var forward: SIMD3<Float> {
        let pitch = rotation.x * .pi / 180
        let yaw = rotation.y * .pi / 180
        return SIMD3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
    }

    /// How far along each line of sight the two come closest, or nil when they run side by side or
    /// meet behind either camera
    private func distancesToSharedFocus(with target: Self) -> (own: Float, target: Float)? {
        let alignment = (forward * target.forward).sum()
        let divergence = 1 - alignment * alignment
        guard divergence > 1e-4 else { return nil }
        let offset = position - target.position
        let along = (forward * offset).sum()
        let alongTarget = (target.forward * offset).sum()
        let own = (alignment * alongTarget - along) / divergence
        let other = (alongTarget - alignment * along) / divergence
        return own > 0 && other > 0 ? (own, other) : nil
    }

    private static func shortTurn(_ degrees: Float) -> Float {
        let turn = (degrees + 180).truncatingRemainder(dividingBy: 360)
        return (turn < 0 ? turn + 360 : turn) - 180
    }
}
