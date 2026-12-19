import AppKit
import VCamLogger
import VCamCamera
import VCamBridge
import VCamData
import VCamEntity

@MainActor
@Observable
public final class WindowManager {
    public private(set) var size = NSSize(width: 1280, height: 720)

    @ObservationIgnored public private(set) var window: NSWindow?
    @ObservationIgnored public private(set) var isConfigured = false
    @ObservationIgnored public fileprivate(set) var isWindowClosed = false

    private let containerView = VCamRootContainerView()
    @ObservationIgnored private var statusItem: NSStatusItem?
    @ObservationIgnored private var closeInterceptor: WindowCloseInterceptor?

    @ObservationIgnored public var isMacOSMenubarVisible: Bool {
        get { statusItem?.isVisible ?? false }
        set { statusItem?.isVisible = newValue }
    }

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            // Display the window when launching the app while it's stored in the menu bar.
            // Use Task instead of assumeIsolated; the synchronous executor check of
            // assumeIsolated can crash in the runtime when activation races with app termination
            Task { @MainActor in
                self?.unhide()
            }
        }
    }

    public func setUpWindow() {
        Logger.log("")

        switch AppHost.current {
        case .engineEditor:
            uniDebugLog("WindowManager.setUpWindow()")
            window = makeFloatingWindow()
        case .enginePlayer:
            window = NSApp.mainOrFirstWindow.map(styledAsAppWindow)
        case .standalone:
            window = styledAsAppWindow(makeAppWindow())
        }

        if let window {
            observeResize(of: window)
        }
    }

    private func makeFloatingWindow() -> NSWindow {
        let window = NSWindow()
        window.title = "VCam"
        window.styleMask = [.titled, .closable, .resizable]
        window.backingType = .buffered
        window.level = .floating
        window.isReleasedWhenClosed = false
        // Persisted autosave key; renaming it would reset users' saved window frames
        window.setFrameAutosaveName("UnityPlayerVCamUI")
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func styledAsAppWindow(_ window: NSWindow) -> NSWindow {
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = Bundle.main.displayName
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Self.appWindowBackgroundColor
        window.styleMask = Self.appWindowStyle
        window.collectionBehavior = [.fullScreenNone]
        window.titleVisibility = .visible
        window.minSize = .init(width: 800, height: 450)
        window.contentAspectRatio = NSSize(width: 1280, height: 720)
        return window
    }

    /// Behind a translucent window, the window server blurs the desktop again for every frame the preview shows,
    /// which costs more GPU time than drawing the frame
    static var appWindowBackgroundColor: NSColor {
        UserDefaults.standard.value(for: .useTranslucentWindow) ? .clear : .windowBackgroundColor
    }

    private static let appWindowStyle: NSWindow.StyleMask = [
        .titled,
        .closable,
        .miniaturizable,
        .resizable,
        .fullSizeContentView,
    ]

    private func makeAppWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: Self.appWindowStyle,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.center()
        let frameName = "VCamMainWindow"
        window.setFrameUsingName(frameName)
        window.setFrameAutosaveName(frameName)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func observeResize(of window: NSWindow) {
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let size = self.window?.contentView?.frame.size else { return }
                self.size = size
            }
        }
    }

    /// Builds the preview area from the engine's drawing view, or from nothing for a standalone host
    public static var makeEngineDisplayView: (NSView?) -> NSView = { $0 ?? NSView() }

    public func setUpView() {
        Logger.log("")

        guard !isConfigured, containerView.subviews.isEmpty, let window, let contentView = window.contentView else {
            return
        }

        containerView.addFilledView(RootView(engineView: Self.makeEngineDisplayView({
            switch AppHost.current {
            case .engineEditor:
                return NSView()
            case .enginePlayer:
                NSLayoutConstraint.deactivate(contentView.constraints)
                contentView.removeFromSuperview()
                contentView.translatesAutoresizingMaskIntoConstraints = false
                return contentView
            case .standalone:
                return nil
            }
        }())))
        window.contentView = containerView

        switch AppHost.current {
        case .engineEditor:
            uniDebugLog("WindowManager.setUpView()")
            window.setContentSize(containerView.fittingSize)
        case .enginePlayer:
            setUpAppWindowControls()
        case .standalone:
            setUpAppWindowControls()
            installCloseInterceptor(on: window)
        }

        isConfigured = true
    }

    private func setUpAppWindowControls() {
        setupMenuBar()
        setAlwaysOnTopEnabled(UserDefaults.standard.value(for: .alwaysOnTopEnabled))
    }

    public func setupMenuBar() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = statusItem
        statusItem.button?.image = Bundle.module.image(forResource: "StatusItemIcon")
        let menu = NSMenu()
        let unhideMenu = NSMenuItem(title: "\(String(localized: .openVCam(Bundle.main.displayName)))...", action: #selector(unhide), keyEquivalent: "")
        unhideMenu.target = self
        menu.addItem(unhideMenu)
        let preferenceMenu = NSMenuItem(title: "\(String(localized: .settings))...", action: #selector(openPreferences), keyEquivalent: "")
        preferenceMenu.target = self
        menu.addItem(preferenceMenu)
        menu.addItem(NSMenuItem.separator())
        let quitMenu = NSMenuItem(title: String(localized: .quitVCam(Bundle.main.displayName)), action: #selector(quit), keyEquivalent: "q")
        quitMenu.target = self
        menu.addItem(quitMenu)

        statusItem.menu = menu

        statusItem.isVisible = UniState.shared.useAddToMacOSMenuBar
    }

    @objc public func hide() {
        guard !isWindowClosed else { return }
        isWindowClosed = true
        window?.setIsVisible(false)
        NSApp.setActivationPolicy(.accessory)
        if (VirtualCamera.backend?.consumerCount ?? 0) == 0 {
            VCamSystem.shared.stopSystem()
        }
    }

    @objc public func unhide() {
        guard isWindowClosed else { return }
        isWindowClosed = false
        NSApp.setActivationPolicy(.regular)
        window?.setIsVisible(true)
        NSApp.activate()
        VCamSystem.shared.startSystem()
    }

    public func dispose() {
        Logger.log("")
        VCamSystem.shared.dispose()
        isConfigured = false

        if AppHost.current == .engineEditor {
            uniDebugLog("WindowManager.dispose()")
            SceneObjectManager.shared.dispose()
            window?.orderOut(nil)
        } else {
            NSApp.stop(nil)
        }
    }

    public func setAlwaysOnTopEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, for: .alwaysOnTopEnabled)
        window?.level = enabled ? .floating : .normal
    }

    public func resetWindowSize() {
        guard let window else { return }
        let defaultSize = window.minSize
        window.setContentSize(defaultSize)
        size = defaultSize
    }

    @objc public func quit() {
        VCamSystem.shared.quit()
    }

    /// Only for a standalone host; an engine handles the close button on its side
    private func installCloseInterceptor(on window: NSWindow) {
        closeInterceptor = WindowCloseInterceptor { [weak self] in
            guard let self else { return }
            // The menu bar item is the only way back, so without it closing means quitting
            if UniState.shared.useAddToMacOSMenuBar {
                hide()
            } else {
                quit()
            }
        }
        window.delegate = closeInterceptor
    }

    @objc private func openPreferences() {
        MacWindowManager.shared.open(VCamSettingView())
    }
}

/// Turns the close button into "hide to the menu bar"
@MainActor
private final class WindowCloseInterceptor: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onClose()
        return false
    }
}
