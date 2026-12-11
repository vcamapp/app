import AppKit

enum Workaround {
    @MainActor
    static func fixColorPickerOpacity() {
        if #unavailable(macOS 26) {
            // Under specific conditions before macOS 26, opacity changes of SwiftUI's ColorPicker
            // might not be reflected otherwise (root cause unknown).
            // Creating the shared panel takes ~100ms, so it waits until the window is up
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                NSColorPanel.shared.showsAlpha = true
            }
        }
    }
}
