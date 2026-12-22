import ScreenCaptureKit
import VCamBridge
import VCamEntity
import VCamLogger

@MainActor
@Observable
public final class ScreenRecorder: NSObject {
    public struct CaptureConfiguration: Equatable {
        public init(
            captureType: VCamScene.ScreenCapture.CaptureType = .display,
            display: SCDisplay? = nil,
            window: SCWindow? = nil,
            capturesVideo: Bool = true,
            capturesAudio: Bool = false,
            minimumFrameInterval: CMTime? = nil
        ) {
            self.captureType = captureType
            self.display = display
            self.window = window
            self.capturesVideo = capturesVideo
            self.capturesAudio = capturesAudio
            self.minimumFrameInterval = minimumFrameInterval
        }

        public var captureType: VCamScene.ScreenCapture.CaptureType
        public var display: SCDisplay?
        public var window: SCWindow?
        public var capturesVideo: Bool
        public var capturesAudio: Bool
        public var minimumFrameInterval: CMTime?

        public var id: String? {
            switch captureType {
            case .window:
                return window?.persistentID
            case .display:
                return display?.id
            }
        }
    }

    struct CapturedFrame: @unchecked Sendable {
        // surfaceRef is unretained, so keep the sample buffer to extend the IOSurface's lifetime
        let retainedSampleBuffer: CMSampleBuffer
        var surfaceRef: IOSurfaceRef
        var contentRect: CGRect
        var scaleFactor: Double

        var croppedCIImage: CIImage {
            CIImage(ioSurface: surfaceRef).cropped(to: contentRect.applying(.init(scaleX: scaleFactor, y: scaleFactor)))
        }

        /// The same pixels as `croppedCIImage` cropped to `crop`, as a part of the surface
        func surfaceFrame(crop: CGRect) -> SurfaceFrame? {
            guard let pixelBuffer = retainedSampleBuffer.imageBuffer else { return nil }
            let content = contentRect.applying(.init(scaleX: scaleFactor, y: scaleFactor))
            let surfaceHeight = CGFloat(IOSurfaceGetHeight(surfaceRef))
            // Core Image counts rows from the bottom of the surface, and the crop from the top of the content
            let region = CGRect(
                x: crop.minX * content.width,
                y: surfaceHeight - content.height + crop.minY * content.height,
                width: crop.width * content.width,
                height: crop.height * content.height
            )
            return SurfaceFrame(pixelBuffer: pixelBuffer, region: region, contentSize: content.size, owner: retainedSampleBuffer)
        }
    }

    struct ScreenRecorderError: LocalizedError {
        let errorDescription: String?

        init(_ description: String) {
            errorDescription = description
        }
    }

    @ObservationIgnored private var didVideoOutput: (@MainActor (CapturedFrame) -> Void)?
    @ObservationIgnored private var surfaceOutput: ((SurfaceFrame) -> Void)?
    @ObservationIgnored private var didAudioOutput: (@MainActor (CMSampleBuffer) -> Void)?
    /// Frames for a live preview are delivered through a callback rather than an observable
    /// property, so that the preview doesn't re-render its SwiftUI hierarchy at capture rate
    @ObservationIgnored var didOutputPreviewFrame: (@MainActor (CapturedFrame) -> Void)?

    // Stale frames have no value for rendering, so only the newest one reaches the main actor
    private let videoFrameRelay = LatestValueMainActorRelay<CapturedFrame>()

    @ObservationIgnored public var size: CGSize {
        guard let config = captureConfig else {
            return .init(width: 1024, height: 640)
        }
        if config.captureType == .display, let display = config.display {
            // SCDisplay's width/height are in points; match the pixel size requested in streamConfiguration
            return .init(width: display.width * 2, height: display.height * 2)
        } else if let window = config.window {
            let scale = NSApp.window(withWindowNumber: Int(window.windowID))?.backingScaleFactor ?? 2
            let frame = window.frame
            return .init(width: Int(frame.width * scale), height: Int(frame.height * scale))
        }
        return .init(width: 1024, height: 640)
    }

    @ObservationIgnored public var cropRect = CGRect.unit

    @ObservationIgnored public var filter: ImageFilter?

    @ObservationIgnored private(set) var latestFrame: CapturedFrame?
    private(set) var error: (any Error)?
    private(set) var isRecording = false

    @ObservationIgnored public private(set) var captureConfig: CaptureConfiguration?
    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var lastStreamOperation: Task<Void, any Error>?
    @ObservationIgnored private var isObjectHidden = false
    @ObservationIgnored private var isOutputWatched = true
    private let videoSampleBufferQueue = DispatchQueue(label: "com.github.tattn.vcam.queue.screenrecorder.video")
    private let audioSampleBufferQueue = DispatchQueue(label: "com.github.tattn.vcam.queue.screenrecorder.audio")

    /// Runs after every operation asked for before. Overlapping ones could reach the stream while it starts over, or leave
    /// it with an older configuration than the last one asked for
    private func performOnStream(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        let previous = lastStreamOperation
        let task = Task {
            _ = await previous?.result
            try await operation()
        }
        lastStreamOperation = task
        try await task.value
    }

    /// - Parameter availableContent: The content the caller has just fetched, which saves fetching it again
    public func startCapture(with captureConfig: CaptureConfiguration, availableContent: SCShareableContent? = nil) async throws {
        self.captureConfig = captureConfig
        try await performOnStream {
            try await self.startStream(with: captureConfig, availableContent: availableContent)
        }
    }

    private func startStream(with captureConfig: CaptureConfiguration, availableContent: SCShareableContent?) async throws {
        error = nil
        isRecording = false

        do {
            let filter = try await contentFilter(for: captureConfig, availableContent: availableContent)
            let streamConfig = streamConfiguration(for: captureConfig)
            let stream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
            self.stream = stream

            if captureConfig.capturesVideo {
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoSampleBufferQueue)
            }
            if captureConfig.capturesAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioSampleBufferQueue)
            }

            try await stream.startCapture()

            isRecording = true
        } catch {
            uniDebugLog("ScreenCapture error: \(error)")
            self.error = error
            try? await stream?.stopCapture()
            stream = nil
            throw error
        }
    }

    public func update(with captureConfig: CaptureConfiguration) async {
        self.captureConfig = captureConfig
        do {
            try await performOnStream {
                let filter = try await self.contentFilter(for: captureConfig)
                let streamConfig = self.streamConfiguration(for: captureConfig)
                try await self.stream?.updateConfiguration(streamConfig)
                try await self.stream?.updateContentFilter(filter)
            }
        } catch {
            self.error = error
        }
    }

    func refreshScreen() async {
        try? await performOnStream {
            try? await self.stream?.stopCapture()
            try? await self.stream?.startCapture()
        }
    }

    public func stopCapture() async {
        do {
            try await performOnStream {
                self.isRecording = false
                try await self.stream?.stopCapture()
            }
        } catch {
            self.error = error
        }
    }

    /// The capture goes on while nobody sees it, since stopping it would leave the object transparent when it starts again
    private func updateFrameInterval() {
        Task {
            do {
                try await performOnStream {
                    // A stopped capture takes the interval when it starts
                    guard self.isRecording, let captureConfig = self.captureConfig else { return }
                    try await self.stream?.updateConfiguration(self.streamConfiguration(for: captureConfig))
                }
            } catch {
                Logger.log("Failed to change the frame interval of a screen capture: \(error.localizedDescription)")
            }
        }
    }

    private func contentFilter(for config: CaptureConfiguration, availableContent: SCShareableContent? = nil) async throws -> SCContentFilter {
        switch config.captureType {
        case .display:
            if let display = config.display {
                let content: SCShareableContent
                if let availableContent {
                    content = availableContent
                } else {
                    content = try await Self.availableContent()
                }

                // Exclude VCam's own windows so the capture doesn't show the app itself
                let excludedApps = content.applications.filter { app in
                    Bundle.main.bundleIdentifier == app.bundleIdentifier
                }

                return SCContentFilter(display: display,
                                       excludingApplications: excludedApps,
                                       exceptingWindows: [])
            }
        case .window:
            if let window = config.window {
                return SCContentFilter(desktopIndependentWindow: window)
            }
        }
        throw ScreenRecorderError("The configuration doesn't provide a display or window.")
    }

    func streamConfiguration(for captureConfig: CaptureConfiguration) -> SCStreamConfiguration {
        let streamConfig = SCStreamConfiguration()

        streamConfig.capturesAudio = captureConfig.capturesAudio
        streamConfig.sampleRate = 48000
        streamConfig.channelCount = 1

        let frameInterval = captureConfig.minimumFrameInterval ?? CMTime(value: 1, timescale: CMTimeScale(60))
        let isSeen = !isObjectHidden && isOutputWatched
        streamConfig.minimumFrameInterval = isSeen
            ? frameInterval
            : max(frameInterval, CMTime(value: 1, timescale: CMTimeScale(RenderTextureManager.unwatchedFPS)))

        // Set the capture size to twice the display size to support retina displays.
        if let display = captureConfig.display, captureConfig.captureType == .display {
            streamConfig.width = display.width * 2
            streamConfig.height = display.height * 2
        }

        // The compositor reads the surface as sRGB without a conversion of its own
        if let name = CGColorSpace.sRGB.name {
            streamConfig.colorSpaceName = name
        }

        // Increase the depth of the frame queue to ensure high fps at the expense of increasing
        // the memory footprint of WindowServer.
        streamConfig.queueDepth = 5

        return streamConfig
    }
}

extension ScreenRecorder: SCStreamOutput {
    nonisolated
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else {
            return
        }

        if type == .screen {
            guard let frame = createCapturedFrame(for: sampleBuffer) else {
                return
            }
            videoFrameRelay.send(frame) { frame in
                self.latestFrame = frame
                self.didVideoOutput?(frame)
                self.didOutputPreviewFrame?(frame)
            }
        } else if type == .audio {
            // The buffer is handed over to the main actor as is; nothing here touches it afterwards
            nonisolated(unsafe) let buffer = sampleBuffer
            DispatchQueue.runOnMain {
                self.didAudioOutput?(buffer)
            }
        }
    }

    nonisolated private func createCapturedFrame(for sampleBuffer: CMSampleBuffer) -> CapturedFrame? {
        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first else {
            return nil
        }

        guard let statusRawValue = attachments[SCStreamFrameInfo.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRawValue),
              status == .complete else {
            return nil
        }

        guard let pixelBuffer = sampleBuffer.imageBuffer else {
            return nil
        }

        guard let surfaceRef = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else {
            return nil
        }

        guard let contentRectDict = attachments[.contentRect] as? NSDictionary,
              let contentRect = CGRect(dictionaryRepresentation: contentRectDict as CFDictionary) else {
            return nil
        }

        guard let scaleFactor = attachments[.scaleFactor] as? Double else {
            return nil
        }

        return CapturedFrame(retainedSampleBuffer: sampleBuffer,
                             surfaceRef: surfaceRef,
                             contentRect: contentRect,
                             scaleFactor: scaleFactor)
    }
}

extension ScreenRecorder: SCStreamDelegate {
    nonisolated
    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in
            self.error = error
            self.isRecording = false
        }
    }
}

extension ScreenRecorder: SurfaceFrameSource {
    public func setSurfaceOutput(_ output: @escaping (SurfaceFrame) -> Void) {
        surfaceOutput = output
    }

    public func setRenderTexture(updator: @escaping (CIImage) -> Void) {
        didVideoOutput = { [weak self] frame in
            guard let self = self else { return }
            if filter == nil, let surfaceOutput, let surfaceFrame = frame.surfaceFrame(crop: cropRect) {
                surfaceOutput(surfaceFrame)
            } else {
                updator(filtered(frame.croppedCIImage))
            }
        }
        Task {
            await refreshScreen() // Call this because if not updated, the screen may become transparent when added.
        }
    }

    public func snapshot() async -> CIImage {
        let frame = latestFrame
        guard let frame else { return .init() }
        return frame.croppedCIImage
    }

    public func disableRenderTexture() {
        didVideoOutput = nil
        surfaceOutput = nil
    }

    public func setObjectHidden(_ isHidden: Bool) {
        guard isHidden != isObjectHidden else { return }
        isObjectHidden = isHidden
        updateFrameInterval()
    }

    public func setOutputWatched(_ isWatched: Bool) {
        guard isWatched != isOutputWatched else { return }
        isOutputWatched = isWatched
        updateFrameInterval()
    }

    public func pauseRendering() {
        Task {
            await stopCapture()
        }
    }

    public func resumeRendering() {
        guard let captureConfig = captureConfig else { return }
        Task {
            // Failures are kept in self.error for the UI
            try? await startCapture(with: captureConfig)
        }
    }

    public func stopRendering() {
        disableRenderTexture()
        Task {
            await stopCapture()
        }
    }
}

public extension ScreenRecorder {
    static func availableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )
    }

    static func create(id: String, screenCapture: VCamScene.ScreenCapture) async throws -> ScreenRecorder {
        let availableContent = try await ScreenRecorder.availableContent()
        return try await create(id: id, screenCapture: screenCapture, availableContent: availableContent)
    }

    static func create(
        id: String,
        screenCapture: VCamScene.ScreenCapture,
        availableContent: SCShareableContent
    ) async throws -> ScreenRecorder {
        uniDebugLog("ScreenRecorder.create: \(availableContent)")
        let configuration = CaptureConfiguration(
            captureType: screenCapture.captureType,
            display: availableContent.displays.first { $0.id == id },
            window: availableContent.windows.first { $0.persistentID == id }
        )

        let screenRecorder = ScreenRecorder()
        screenRecorder.cropRect = screenCapture.texture.crop.rect
        screenRecorder.filter = ImageFilter(applying: screenCapture.texture.filter)
        try await screenRecorder.startCapture(with: configuration, availableContent: availableContent)
        uniDebugLog("ScreenRecorder.create: \(screenRecorder)")
        return screenRecorder
    }

    static func audioOnly(
        output: @escaping @MainActor (CMSampleBuffer) -> Void,
        onStartFailure: @escaping @MainActor (any Error) -> Void
    ) -> ScreenRecorder {
        let audioCapture = ScreenRecorder()
        Task {
            do {
                let availableContent = try await ScreenRecorder.availableContent()
                let configuration = ScreenRecorder.CaptureConfiguration(
                    captureType: .display,
                    display: availableContent.displays.first, // If not set to display, sound will not be recorded.
                    capturesVideo: false,
                    capturesAudio: true,
                    minimumFrameInterval: .init(value: 1, timescale: 10) // https://developer.apple.com/forums/thread/718279
                )
                try await audioCapture.startCapture(with: configuration, availableContent: availableContent)
            } catch {
                onStartFailure(error)
            }
        }
        audioCapture.didAudioOutput = output
        return audioCapture
    }
}

extension SCDisplay: @retroactive Identifiable {
    public var id: String {
        return String(CGDisplaySerialNumber(displayID))
    }
}

extension SCWindow: @retroactive Identifiable  {
    public var id: CGWindowID {
        windowID
    }
}

extension SCWindow {
    /// Identity used to find the same window again when restoring a scene after a relaunch.
    /// windowID doesn't survive a relaunch, so the owner name and title are used instead;
    /// the format must stay stable because it is persisted in scenes.
    public var persistentID: String {
        guard let infoList = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [NSDictionary],
              let info = infoList.first,
              let ownerName = info[kCGWindowOwnerName] as? String,
              let title = info[kCGWindowName] as? String else {
            return ""
        }
        return "\(ownerName)-\(title)"
    }
}
