import SwiftUI

public struct ColorEditField: View {
    public init(_ label: LocalizedStringResource, value: Binding<Color>) {
        self.label = label
        self._value = value
    }

    let label: LocalizedStringResource
    @Binding var value: Color

    public var body: some View {
        LabeledContent {
            // Forms line up the label with the control's first text baseline, which a color well puts
            // at its bottom edge, so a line of hidden text gives the well a baseline at its center
            ZStack {
                Text(verbatim: " ").bold()
                    .hidden()
                ColorPicker(selection: $value) {
                    Text(label)
                }
                .labelsHidden()
            }
        } label: {
            Text(label).bold()
                .lineLimit(1)
        }
    }
}

extension ColorEditField: @MainActor Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.value == rhs.value && lhs.label == rhs.label
    }
}


#Preview {
    @Previewable @State var color: Color = .red
    ColorEditField("Preview Color", value: $color)
}
