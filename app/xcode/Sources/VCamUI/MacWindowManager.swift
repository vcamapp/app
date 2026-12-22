//
//  MacWindowManager.swift
//
//
//  Created by Tatsuya Tanaka on 2023/02/14.
//

@preconcurrency import AppKit
import SwiftUI
import VCamEntity
import VCamData

public protocol MacWindow: View {
    var windowTitle: String { get }
    /// The window chrome driven by the view's SwiftUI modifiers, such as `toolbar` and `navigationTitle`
    var sceneBridgingOptions: NSHostingSceneBridgingOptions { get }
    /// Animates the window frame along with the content when the content changes its own size, as a form does when rows come and go.
    /// The content must decide its own width and height
    var animatesContentSize: Bool { get }
    /// Keeps the window in front of the app's other windows
    var isFloating: Bool { get }
    func configureWindow(_ window: NSWindow) -> NSWindow
}

public extension MacWindow {
    /// `NSHostingView` bridges nothing by default, which silently drops every `toolbar`.
    /// A view without toolbar content gets no toolbar from this
    var sceneBridgingOptions: NSHostingSceneBridgingOptions { .toolbars }

    var animatesContentSize: Bool { false }

    var isFloating: Bool { false }

    func configureWindow(_ window: NSWindow) -> NSWindow {
        window
    }

    func configureAsFloatingTransparentPanel(_ window: NSWindow, contentSize: CGSize) -> NSWindow {
        window.level = .floating
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.setContentSize(contentSize)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        return window
    }
}

public extension View {
    func modifierOnMacWindow(@ViewBuilder content: @escaping (Self, NSWindow) -> some View) -> some View {
        MacWindowViewModifier(content: self, modifier: content)
    }

    func floatingTransparentPanelContent(topInset: CGFloat = 1) -> some View {
        modifierOnMacWindow { content, _ in
            content
                .padding(.top, topInset)
                .padding([.leading, .trailing, .bottom], 8)
                .frame(minWidth: 200, maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
                .background(.regularMaterial)
        }
    }
}

struct MacWindowViewModifier<Content: View, ModifiedContent: View>: View {
    let content: Content
    let modifier: (Content, NSWindow) -> ModifiedContent

    @Environment(\.nsWindow) var nsWindow

    var body: some View {
        if let nsWindow {
            modifier(content, nsWindow)
        } else {
            content
        }
    }
}

@MainActor
public final class MacWindowManager {
    public static let shared = MacWindowManager()

    private enum WindowKey: Hashable, Sendable {
        case type(ObjectIdentifier)
        case id(String)
    }

    private var openWindows: [WindowKey: NSWindow] = [:]

    public var openCredits: () -> Void = {}

    public var openAvatarEditor: () -> Void = {}

    public var openPoseEditor: () -> Void = {}

    /// Opens the pose editor on a still pose from the motion list so it can be edited in place
    public var editPoseMotion: (_ motionID: String) -> Void = { _ in }

    /// Closes any existing window of the same type and opens a fresh one,
    /// so the contents are rebuilt instead of just fronting the old window
    public func reopen<T: MacWindow>(_ windowView: T, onOpen: (@MainActor () -> Void)? = nil, onClose: (@MainActor () -> Void)? = nil) {
        close(T.self)
        onOpen?()
        open(windowView, onClose: onClose)
    }

    public func open<T: MacWindow>(_ windowView: T, onClose: (@MainActor () -> Void)? = nil) {
        open(windowView, key: .type(id(T.self)), onClose: onClose)
    }

    /// Opens a window keyed by an instance id, allowing multiple windows of the same view type
    public func open<T: MacWindow>(_ windowView: T, id: String, onClose: (@MainActor () -> Void)? = nil) {
        open(windowView, key: .id(id), onClose: onClose)
    }

    private func open<T: MacWindow>(_ windowView: T, key: WindowKey, onClose: (@MainActor () -> Void)?) {
        if let window = openWindows[key] {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = windowView.configureWindow({
            let window = NSWindow(
                contentRect: .init(origin: .zero, size: .init(width: 1, height: 400)),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )

            window.isReleasedWhenClosed = false
            let rootView = WindowContainer(content: windowView, nsWindow: window).rootView()
            if windowView.animatesContentSize {
                let contentView = ContentSizeHostingView(rootView: rootView, sceneBridgingOptions: windowView.sceneBridgingOptions)
                contentView.onContentSizeChange = { [weak window] in window?.followContentSize($0) }
                contentView.measure()
                window.contentView = contentView
            } else {
                let hostingView = NSHostingView(rootView: rootView)
                hostingView.sceneBridgingOptions = windowView.sceneBridgingOptions
                window.contentView = hostingView
            }
            window.title = windowView.windowTitle
            if windowView.isFloating {
                window.level = .floating
            }
            window.center()
            return window
        }())

        window.makeKeyAndOrderFront(nil)
        openWindows[key] = window

        let observer = NotificationObserver()
        observer.value = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                self?.openWindows.removeValue(forKey: key)
                if let token = observer.value {
                    NotificationCenter.default.removeObserver(token)
                }
                onClose?()
                // The content holds its window through the environment, and AppKit can keep a closed window with its toolbar,
                // so what the content runs would go on. Both are let go of later because the content itself may be what is
                // closing the window
                Task {
                    window?.contentView = nil
                    window?.toolbar = nil
                }
            }
        }
    }

    public func close<T: MacWindow>(_ window: T.Type) {
        close(key: .type(id(T.self)))
    }

    public func close(id: String) {
        close(key: .id(id))
    }

    private func close(key: WindowKey) {
        guard let window = openWindows[key] else { return }
        window.close()
        openWindows.removeValue(forKey: key)
    }

    private func id<T: MacWindow>(_ window: T.Type) -> ObjectIdentifier {
        ObjectIdentifier(T.self)
    }
}

private struct WindowContainer<Content: View>: View {
    let content: Content
    let nsWindow: NSWindow

    var body: some View {
        content
            .environment(\.nsWindow, nsWindow)
    }
}

@MainActor
private final class NotificationObserver {
    var value: (any NSObjectProtocol)?
}

private extension NSWindow {
    /// Moves the bottom edge to fit the content, keeping the top edge in place
    func followContentSize(_ size: CGSize) {
        // The content sits below the title bar, which the full size content view covers too
        let titleBarHeight = frame.height - contentLayoutRect.maxY
        var newFrame = frameRect(forContentRect: CGRect(origin: .zero, size: CGSize(width: size.width, height: size.height + titleBarHeight)))
        newFrame.origin = CGPoint(x: frame.minX, y: frame.maxY - newFrame.height)
        guard newFrame != frame else { return }

        if isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.animate(.default) {
                animator().setFrame(newFrame, display: true)
            }
        } else {
            setFrame(newFrame, display: true)
        }
    }
}
