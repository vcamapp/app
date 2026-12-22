import AppKit
import SwiftUI

public extension View {
    /// A popover that follows its content's size with an animation, for content that grows and shrinks, such as a form whose rows
    /// come and go. A SwiftUI popover snaps to the new size while the content is still animating. The content must decide its own size.
    /// It opens toward the leading side
    func contentSizedPopover(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        background(ContentSizedPopoverAnchor(isPresented: isPresented, content: content))
    }
}

private struct ContentSizedPopoverAnchor<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let content: () -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onClose = { isPresented = false }
        if isPresented {
            coordinator.show(content().rootView(), from: view)
        } else {
            coordinator.close()
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        private var popover: NSPopover?
        var onClose: () -> Void = {}

        func show(_ content: some View, from view: NSView) {
            guard popover == nil else { return }
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            let contentView = ContentSizeHostingView(rootView: content)
            contentView.onContentSizeChange = { [weak popover] size in
                guard let popover else { return }
                guard popover.isShown, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                    popover.contentSize = size
                    return
                }
                // A size set while SwiftUI updates the content snaps; set after it, the popover animates the change
                DispatchQueue.main.async {
                    NSAnimationContext.animate(.default) {
                        popover.contentSize = size
                    }
                }
            }
            let controller = NSViewController()
            controller.view = contentView
            popover.contentViewController = controller
            contentView.measure()
            self.popover = popover
            popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minX)
        }

        func close() {
            popover?.close()
        }

        func popoverDidClose(_ notification: Notification) {
            popover = nil
            onClose()
        }
    }
}
