import AVFoundation
import CoreImage
import VCamBridge
import VCamCamera
import VCamEntity
import VCamTracking

@MainActor
public final class CaptureDeviceRenderer {
    private let previewer: CaptureDevicePreviewer

    public let id: String
    public private(set) var size: CGSize
    public let cropRect: CGRect

    public var filter: ImageFilter?

    /// The session keeps running while hidden, because a camera takes a moment to start again
    private var isObjectHidden = false
    private let frameThrottle = FrameThrottle()
    private var lastFrame = CIImage.empty()
    private var didFrameOutput: ((CIImage) -> Void)?

    // CIImage is immutable, so it is safe to hand across threads
    private struct PendingFrame: @unchecked Sendable {
        let image: CIImage
    }

    // Frames arrive on the capture queue; the relay keeps all mutable state on the main actor
    private let frameRelay = LatestValueMainActorRelay<PendingFrame>()

    public init(device: AVCaptureDevice, cropRect: CGRect) throws {
        previewer = try CaptureDevicePreviewer(device: device)
        id = device.id
        let width = CGFloat(device.activeFormat.formatDescription.dimensions.width)
        let height = CGFloat(device.activeFormat.formatDescription.dimensions.height)

        size = CGSize(
            // iPhone's screen size is zero, so temporarily fix the size.
            width: width == 0 ? 512 : width,
            height: height == 0 ? 512 : height
        )
        self.cropRect = cropRect
    }

    private func outputLastFrame() {
        guard !isObjectHidden, !lastFrame.extent.isEmpty else { return }
        didFrameOutput?(filtered(lastFrame))
    }
}

extension CaptureDeviceRenderer: RenderTextureRenderer {
    public func setRenderTexture(updator: @escaping (CIImage) -> Void) {
        didFrameOutput = updator
        previewer.didOutput = { [weak self] pixelBuffer in
            guard let self else { return }
            frameRelay.send(PendingFrame(image: CIImage(cvPixelBuffer: pixelBuffer))) { frame in
                self.lastFrame = frame.image
                guard self.frameThrottle.passes(frameAt: ProcessInfo.processInfo.systemUptime) else { return }
                self.outputLastFrame()
            }
        }
    }

    public func snapshot() -> CIImage {
        lastFrame
    }

    public func updateTextureSizeIfNeeded(imageWidth width: CGFloat, imageHeight height: CGFloat) -> Bool {
        guard width != size.width || height != size.height else { return false }

        // Update the size for the iPhone screen; the crop is a unit rect,
        // so it stays valid even when the screen rotates
        size = .init(width: width, height: height)
        return true
    }

    public func disableRenderTexture() {
        didFrameOutput = nil
        previewer.didOutput = nil
    }

    public func setObjectHidden(_ isHidden: Bool) {
        isObjectHidden = isHidden
    }

    public func setOutputWatched(_ isWatched: Bool) {
        frameThrottle.setMinimumInterval(isWatched ? nil : 1 / TimeInterval(RenderTextureManager.unwatchedFPS))
        if isWatched {
            outputLastFrame()
        }
    }

    public func pauseRendering() {
        previewer.stop()
    }

    public func resumeRendering() {
        previewer.start()
    }

    public func stopRendering() {
        didFrameOutput = nil
        previewer.dispose()
    }
}
