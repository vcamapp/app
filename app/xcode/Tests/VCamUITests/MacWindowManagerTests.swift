import AppKit
import SwiftUI
import Testing
@testable import VCamUI

@MainActor
@Suite
struct MacWindowManagerTests {
    @Test
    func aClosedWindowLetsGoOfItsContent() async {
        let manager = MacWindowManager()
        weak var window: NSWindow?
        weak var model: WindowModel?
        var isClosed = false

        autoreleasepool {
            let opened = WindowModel()
            model = opened
            manager.open(ModelWindow(model: opened) { window = $0 }) { isClosed = true }
        }
        #expect(window?.isVisible == true)
        #expect(model != nil)

        autoreleasepool {
            manager.close(ModelWindow.self)
        }
        #expect(isClosed)
        await waitUntil { window == nil && model == nil }
    }
}

@MainActor
private final class WindowModel {
    func act() {}
}

private struct ModelWindow: MacWindow {
    let model: WindowModel
    let onConfigure: (NSWindow) -> Void

    var windowTitle: String { "" }

    func configureWindow(_ window: NSWindow) -> NSWindow {
        window.alphaValue = 0
        onConfigure(window)
        return window
    }

    var body: some View {
        Color.clear
            .modifierOnMacWindow { content, _ in content }
            .toolbar {
                Button {
                    model.act()
                } label: {
                    Text(verbatim: "Act")
                }
            }
    }
}
