import AppKit
import VCamBridge
import VCamControl
import VCamRemoteControl
import VCamTracking
import VCamLogger
import VCamCamera
import VCamData
import VCamEntity

@MainActor
public final class VCamSystem {
    public static let shared = VCamSystem()
    public static var initializeToEngine: (() -> Void)?

    /// Whether this build is the distributed product. A build that only hosts the UI sets it to
    /// false so that it does not act on behalf of the installed app.
    /// Must be set before the first access to `shared`
    public static var isDistributedApp = true

    public let windowManager = WindowManager()

    public private(set) var isStarted = false
    public var isUniVCamSystemEnabled = false {
        didSet {
            updateWindowBackground()
        }
    }

    private init() {
        SceneControl.provider = SceneManager.shared
        TrackingControl.provider = TrackingSourceProvider()
        SceneObjectControl.provider = SceneObjectControlProvider()
        ShortcutControl.provider = VCamShortcutManager.shared
        RecordingControl.provider = RecordingControlProvider()

        VirtualCamera.onConsumersChanged = { [weak self] hasConsumers in
            Task { @MainActor in
                FrameOutputActivity.shared.isVirtualCameraStreaming = hasConsumers
                if hasConsumers {
                    self?.startSystem()
                } else {
                    self?.stopSystem()
                }
            }
        }

        UniState.shared.initializeToEngine()
        Self.initializeToEngine?()
        Workaround.fixColorPickerOpacity()
        windowManager.setUpWindow()
        windowManager.setUpView()
        AppMenu.shared.configure()

        if Self.isDistributedApp, AppHost.current != .engineEditor {
            AppUpdater.vcam.presentUpdateAlertIfAvailable()
        }

        Camera.configure()
        AudioDevice.configure()

        Task { @MainActor in
            if Self.isDistributedApp {
                await Migration.migrate()
            }
            // Runs for every build: connecting only requires an already installed virtual camera
            VirtualCamera.backend?.start()
            // Only changes are told, and an app may have been reading the camera since before this one launched
            if let backend = VirtualCamera.backend, backend.consumerCount > 0 {
                FrameOutputActivity.shared.isVirtualCameraStreaming = true
            }
        }
    }

    public func configure() {
        guard AppHost.current == .engineEditor else { return }
        windowManager.window?.orderFront(nil)
    }

    public func startSystem() {
        Logger.log("\(isStarted)")
        guard !isStarted else { return }
        isStarted = true
        Tracking.shared.configure()
        RenderTextureManager.shared.resume()
        PasteboardObserver.shared.observe()
        VCamShortcutManager.shared.startHotKeys()
        if RenderingFeature.supported.contains(.externalControl) {
            ExternalControlServer.shared.startIfEnabled()
        }
        AvatarBackends.current.resume()
    }

    public func stopSystem() {
        Logger.log("\(isStarted), \(windowManager.isWindowClosed)")
        guard isStarted, windowManager.isWindowClosed else { return }
        stopSubsystems()
        AvatarBackends.current.pause()
    }

    /// A stopped app never lets the desktop through
    func updateWindowBackground() {
        windowManager.window?.backgroundColor = isUniVCamSystemEnabled ? WindowManager.appWindowBackgroundColor : .windowBackgroundColor
    }

    public func dispose() {
        stopSubsystems()
        AvatarBackends.detach()
    }

    /// Quitting in the middle of writing a recording leaves a broken file, so the teardown waits for it
    public func prepareForTermination() async {
        ModelManager.writePendingSetup()
        stopSubsystems()
        await VideoRecorder.shared.waitUntilFinished()
    }

    public func relaunch() {
        // Launch the new instance after this instance has exited to avoid conflicts over the virtual camera
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; sleep 0.5; open -n \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        quit()
    }

    /// The renderer may end the process without the app hearing of it, so what still waits to be saved is written first,
    /// a recording included
    public func quit() {
        SceneManager.shared.saveLoggingError()
        VideoRecorder.shared.stop()
        Task {
            await VideoRecorder.shared.waitUntilFinished()
            // `NSApplication.terminate` waits in a nested run loop for the reply to `applicationShouldTerminate`. Called from
            // a task it would keep the main actor, and the task that sends the reply could never run
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    AvatarBackends.current.quit()
                }
            }
        }
    }

    private func stopSubsystems() {
        isStarted = false
        Tracking.shared.stop()
        Tracking.shared.flushMappings()
        AvatarAudioManager.shared.stop(usage: .all)
        VideoRecorder.shared.stop()
        RenderTextureManager.shared.pause()
        PasteboardObserver.shared.dispose()
        VCamShortcutManager.shared.stopHotKeys()
        ExternalControlServer.shared.stop()
    }
}
