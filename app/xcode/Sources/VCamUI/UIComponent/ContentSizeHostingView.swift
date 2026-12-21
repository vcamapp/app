import AppKit
import SwiftUI

/// Hosts content that decides its own size and reports it, so the window or popover around it can follow the size with an animation.
/// A hosting view that sizes its window snaps the window to the new size while the content is still animating, which pushes the content
/// out of view for a moment
@MainActor
final class ContentSizeHostingView: NSView {
    private let hostingView: NSHostingView<AnyView>
    private let receiver: SizeReceiver

    var onContentSizeChange: (CGSize) -> Void {
        get { receiver.receive }
        set { receiver.receive = newValue }
    }

    init(rootView: some View, sceneBridgingOptions: NSHostingSceneBridgingOptions = []) {
        let receiver = SizeReceiver()
        let hostingView = NSHostingView(
            rootView: AnyView(
                rootView
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { receiver.receive($0) }
                    .frame(maxHeight: .infinity, alignment: .top)
            )
        )
        hostingView.sizingOptions = []
        hostingView.sceneBridgingOptions = sceneBridgingOptions
        // Resizing the hosting view draws the content shifted for a few frames, so it stays as tall as any screen,
        // pinned to the top, and the window or popover only clips it
        let height = NSScreen.screens.map(\.frame.height).max() ?? 2000
        hostingView.frame = CGRect(x: 0, y: -height, width: 0, height: height)
        hostingView.autoresizingMask = [.width, .minYMargin]
        self.hostingView = hostingView
        self.receiver = receiver
        super.init(frame: .zero)
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Reports the content's size now, so the window or popover is shown at it. SwiftUI reports the size only after
    /// the update that opens the window or popover, such as a button's action, has ended
    func measure() {
        hostingView.sizingOptions = .intrinsicContentSize
        let size = hostingView.intrinsicContentSize
        hostingView.sizingOptions = []
        receiver.receive(size)
    }
}

@MainActor
private final class SizeReceiver {
    var receive: (CGSize) -> Void = { _ in }
}
