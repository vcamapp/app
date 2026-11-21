import RealityKit
import SwiftUI
import VRMKit
import VRMRealityKit

/// A lightweight 3D preview of a VRM: a standing pose with drag-to-rotate and
/// spring bone simulation. Rendering fidelity intentionally differs from the
/// app's runtime renderer; this is only for choosing a model
public struct VRoidPreviewView: View {
    /// The pane keeps this aspect ratio; the camera distance is derived from it
    public static let aspectRatio: Float = 3 / 4

    let modelData: Data
    let onLoadFailed: () -> Void

    @State private var model = VRoidPreviewModel()
    @State private var dragStartYaw: Float?

    public init(modelData: Data, onLoadFailed: @escaping () -> Void) {
        self.modelData = modelData
        self.onLoadFailed = onLoadFailed
    }

    public var body: some View {
        RealityView { content in
            content.add(model.rootEntity)
        }
        .gesture(
            DragGesture()
                .onChanged { value in
                    let startYaw = dragStartYaw ?? model.yaw
                    dragStartYaw = startYaw
                    model.yaw = startYaw + Float(value.translation.width) * .pi / 180
                }
                .onEnded { _ in
                    dragStartYaw = nil
                }
        )
        // The rendered model is never mirrored, so a right-to-left layout must not mirror the drag either
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(String(localized: .preview3D))
        .accessibilityHint(String(localized: .preview3Dhint))
        .task {
            do {
                try await model.load(data: modelData)
            } catch {
                onLoadFailed()
            }
        }
    }
}

@MainActor
final class VRoidPreviewModel {
    let rootEntity = Entity()

    var yaw: Float = 0 {
        didSet { applyRotation() }
    }

    private let modelPivot = Entity()
    private var initialYaw: Float = 0

    func load(data: Data) async throws {
        // Parsing a model of tens of megabytes must not block the UI;
        // only the entity construction needs the main actor
        let vrm = try await Self.parse(data)
        // The pane is a few hundred points, so textures are shrunk before they
        // reach the GPU; the app's own renderer may load the same model right after
        let vrmEntity = try await VRMEntityLoader(vrm: vrm, maxTextureDimension: 1024, preparesFirstPerson: false).loadEntity()

        // Turn the model so it faces the camera, whichever way its version faces
        let forward = vrmEntity.vrm.forwardDirection
        initialYaw = -atan2(forward.x, forward.z)

        applyAPose(to: vrmEntity)

        // A key light from the viewer's side keeps the toon textures from looking
        // dim under the default environment lighting. MToon shades from its own
        // light rather than from the scene's, so both are set
        let keyDirection = SIMD3<Float>(0, sin(20 * .pi / 180), cos(20 * .pi / 180))
        vrmEntity.setMToonLightDirection(keyDirection)
        let keyLight = Entity()
        keyLight.components.set(DirectionalLightComponent(color: .white, intensity: 1000))
        keyLight.orientation = simd_quatf(angle: -20 * .pi / 180, axis: SIMD3<Float>(1, 0, 0))
        rootEntity.addChild(keyLight)

        // Rotate around the center of the model, not its root bone, so
        // off-center or non-humanoid shapes stay in place while dragging
        let bounds = vrmEntity.visualBounds(relativeTo: vrmEntity)
        let center = (bounds.min + bounds.max) / 2
        vrmEntity.position = SIMD3<Float>(-center.x, 0, -center.z)
        modelPivot.addChild(vrmEntity)
        rootEntity.addChild(modelPivot)

        // The vertical fit uses the height (fieldOfViewInDegrees is vertical) and the horizontal
        // fit the largest radius around the rotation axis, so wide models stay inside at any angle
        let camera = PerspectiveCamera()
        let fieldOfView: Float = 30
        let margin: Float = 1.05
        let halfVertical = tan(fieldOfView / 2 * .pi / 180)
        let halfHorizontal = halfVertical * VRoidPreviewView.aspectRatio
        let radius = simd_length(SIMD2<Float>(bounds.max.x - bounds.min.x, bounds.max.z - bounds.min.z)) / 2
        let verticalDistance = (bounds.max.y - bounds.min.y) / 2 * margin / halfVertical
        let horizontalDistance = radius * margin / halfHorizontal
        // The model's nearest point comes `radius` closer while rotating
        let distance = max(verticalDistance, horizontalDistance) + radius
        camera.camera.fieldOfViewInDegrees = fieldOfView
        camera.position = SIMD3<Float>(0, (bounds.max.y + bounds.min.y) / 2, distance)
        rootEntity.addChild(camera)

        applyRotation()
    }

    @concurrent
    private nonisolated static func parse(_ data: Data) async throws -> sending VRM {
        try VRM(data: data)
    }

    private func applyAPose(to vrmEntity: VRMEntity) {
        if let upperArm = vrmEntity.humanoid.node(for: .leftUpperArm),
           let lowerArm = vrmEntity.humanoid.node(for: .leftLowerArm) {
            lowerArmFromTPose(upperArm: upperArm, lowerArm: lowerArm)
        }
        if let upperArm = vrmEntity.humanoid.node(for: .rightUpperArm),
           let lowerArm = vrmEntity.humanoid.node(for: .rightLowerArm) {
            lowerArmFromTPose(upperArm: upperArm, lowerArm: lowerArm)
        }
        // Skinning re-solves only joints the runtime moved itself, so bones posed
        // from outside stay in the T-pose until the skin pose is invalidated
        vrmEntity.invalidateSkinPose()
    }

    private func lowerArmFromTPose(upperArm: Entity, lowerArm: Entity) {
        // The rotation direction that moves the arm downward depends on which
        // way the arm extends; bone axes differ between VRM 0.x and 1.0 skeletons
        let armDirection = upperArm.convert(position: .zero, from: lowerArm)
        let sign: Float = armDirection.x >= 0 ? -1 : 1
        let rotation = simd_quatf(angle: sign * 60 * .pi / 180, axis: SIMD3<Float>(0, 0, 1))
        upperArm.transform.rotation = upperArm.transform.rotation * rotation
    }

    private func applyRotation() {
        modelPivot.transform.rotation = simd_quatf(angle: initialYaw + yaw, axis: SIMD3<Float>(0, 1, 0))
    }
}
