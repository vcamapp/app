import SwiftUI
import VCamEntity
import VCamData

public struct VCamMainToolbar: View {
    public init() {}

    /// Set only by renderers that let the user light the avatar per scene; the button is hidden otherwise
    @MainActor public static var makeAvatarLightingPopover: (() -> AnyView)?
    /// Set only by renderers that pose the avatar's body per scene; the button is hidden otherwise
    @MainActor public static var makeAvatarPosturePopover: (() -> AnyView)?
    /// Set only by renderers that put accessories on the avatar; the button is hidden otherwise
    @MainActor public static var makeAvatarAccessoryPopover: (() -> AnyView)?

    @State private var isPhotoPopover = false
    @State private var isLightingPopover = false
    @State private var isPosturePopover = false
    @State private var isAccessoryPopover = false
    @State private var isEmojiPickerPopover = false
    @State private var isMotionPickerPopover = false
    @State private var isBlendShapePickerPopover = false

    @Environment(UniState.self) var uniState

    public var body: some View {
        VStack(spacing: 2) {
            Item(.background) {
                isPhotoPopover.toggle()
            } label: {
                Image(systemName: "paintpalette.fill")
            }
            .popover(isPresented: $isPhotoPopover) {
                VCamPopoverContainer(.background) {
                    VCamMainToolbarBackgroundColorPicker()
                }
            }

            if let makeAvatarLightingPopover = Self.makeAvatarLightingPopover {
                Item(.lighting) {
                    isLightingPopover.toggle()
                } label: {
                    Image(systemName: "sun.max.fill")
                }
                // Opens toward the sidebar so the preview stays visible while the light is matched to it
                .contentSizedPopover(isPresented: $isLightingPopover, arrowEdge: .leading) {
                    makeAvatarLightingPopover()
                }
            }

            if let makeAvatarPosturePopover = Self.makeAvatarPosturePopover {
                Item(.posture) {
                    isPosturePopover.toggle()
                } label: {
                    Image(systemName: "chair.fill")
                }
                .contentSizedPopover(isPresented: $isPosturePopover, arrowEdge: .leading) {
                    makeAvatarPosturePopover()
                }
            }

            if let makeAvatarAccessoryPopover = Self.makeAvatarAccessoryPopover {
                Item(.accessories) {
                    isAccessoryPopover.toggle()
                } label: {
                    Image(systemName: "eyeglasses")
                }
                .contentSizedPopover(isPresented: $isAccessoryPopover, arrowEdge: .leading) {
                    makeAvatarAccessoryPopover()
                }
            }

            Item(.emoji) {
                isEmojiPickerPopover.toggle()
            } label: {
                Text(verbatim: "👍")
            }
            .popover(isPresented: $isEmojiPickerPopover) {
                VCamPopoverContainer(.emoji) {
                    VCamMainToolbarEmojiPicker()
                }
                .frame(width: 240)
            }

            Item(.motion) {
                isMotionPickerPopover.toggle()
            } label: {
                Image(systemName: "figure.wave")
            }
            .popover(isPresented: $isMotionPickerPopover) {
                VCamPopoverContainerWithWindow(.motion) {
                    VCamMainToolbarMotionPicker()
                }
                .frame(width: 240)
            }

            Item(.facialExpression) {
                isBlendShapePickerPopover.toggle()
            } label: {
                Image(systemName: "face.smiling")
            }
            .popover(isPresented: $isBlendShapePickerPopover) {
                VCamPopoverContainerWithWindow(.facialExpression) {
                    VCamMainToolbarExpressionPicker()
                }
                .frame(width: 280, height: 150)
            }
            .disabled(uniState.expressions.isEmpty)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .background(.thinMaterial)
    }

    private struct Item<Label: View>: View {
        init(_ title: LocalizedStringResource, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
            self.title = title
            self.action = action
            self.label = label()
        }

        let title: LocalizedStringResource
        let action: () -> Void
        let label: Label

        private let size: CGFloat = 18

        var body: some View {
            Button(action: action) {
                label
                    .frame(width: size, height: size)
                    .macHoverEffect()
            }
            .buttonStyle(.plain)
            .help(Text(title))
            .accessibilityLabel(Text(title))
        }
    }
}

#Preview {
    VCamMainToolbar()
        .environment(UniState())
}
