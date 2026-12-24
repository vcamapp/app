import SwiftUI

/// What the 3D preview asks its renderer to show
public struct VRoidPreviewConfiguration {
    /// The VRM, held in memory only: a model from VRoid Hub must not be written to a file in plaintext
    public let modelData: Data
    /// How far the model is turned around its vertical axis, in radians. At zero it faces the viewer
    public let yaw: Float
    /// Called when the model cannot be shown
    public let onLoadFailed: () -> Void
}

/// Makes the view that draws the model of a 3D preview. The app provides it, as no renderer is part of this package
public typealias VRoidPreviewRenderer = @MainActor (VRoidPreviewConfiguration) -> AnyView

/// A 3D preview of a VRM that turns as it is dragged, for choosing a model
struct VRoidPreviewView: View {
    let modelData: Data
    let renderer: VRoidPreviewRenderer
    let onLoadFailed: () -> Void

    @State private var yaw: Float = 0
    @State private var dragStartYaw: Float?

    var body: some View {
        renderer(VRoidPreviewConfiguration(modelData: modelData, yaw: yaw, onLoadFailed: onLoadFailed))
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let startYaw = dragStartYaw ?? yaw
                        dragStartYaw = startYaw
                        yaw = startYaw + Float(value.translation.width) * .pi / 180
                    }
                    .onEnded { _ in
                        dragStartYaw = nil
                    }
            )
            // The rendered model is never mirrored, so a right-to-left layout must not mirror the drag either
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement()
            .accessibilityLabel(String(localized: .preview3D))
            .accessibilityHint(String(localized: .preview3Dhint))
    }
}
