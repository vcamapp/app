import AVFoundation
import CoreImage
import VCamEntity

/// Plays a video file into an object's texture. The sound goes to the system's default output.
@MainActor
public final class VideoFileRenderer {
    public enum LoadError: Error {
        case unplayable
    }

    /// Often enough for any frame rate; a poll that finds no new frame costs next to nothing
    private static let pollInterval = Duration.milliseconds(8)
    private static let unwatchedPollInterval = Duration.seconds(1) / RenderTextureManager.unwatchedFPS

    /// The size frames come out at, after the rotation the file asks for.
    /// AVFoundation goes by the file extension, so `url` must have one.
    public static func size(of url: URL) async throws -> CGSize {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (naturalSize, transform) = try? await track.load(.naturalSize, .preferredTransform),
              (try? await asset.load(.isPlayable)) == true
        else {
            throw LoadError.unplayable
        }
        let rotated = CGRect(origin: .zero, size: naturalSize).applying(transform).size
        return CGSize(width: abs(rotated.width), height: abs(rotated.height))
    }

    public let size: CGSize
    public let cropRect: CGRect
    public var filter: ImageFilter? {
        didSet {
            updateOutput()
            outputLastFrame()
        }
    }

    public var outputPixelWidth: CGFloat? {
        didSet { updateOutput() }
    }

    public var isLooping: Bool
    public var isMuted: Bool {
        didSet { player.isMuted = isMuted }
    }
    /// A hidden video pauses, so that nothing unseen keeps sounding
    private var isObjectHidden: Bool {
        didSet {
            applyPlayback()
            applyPolling()
        }
    }
    private var isOutputWatched = true

    public private(set) var isPlaying = true
    public var time: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    private let asset: AVURLAsset
    private let player: AVPlayer
    private let item: AVPlayerItem
    /// nil until the rotation is applied, since frames would come at the size stored before it
    private var output: (video: AVPlayerItemVideoOutput, frameSize: CGSize)?
    private var isRotationApplied = false
    private var hasReachedEnd = false
    private var isSystemPaused = false
    private var lastFrame = CIImage.empty()
    private var didFrameOutput: ((CIImage) -> Void)?
    private var pollTask: Task<Void, Never>?
    private var endObserver: (any NSObjectProtocol)?

    public init(url: URL, size: CGSize, cropRect: CGRect = .unit, isLooping: Bool, isMuted: Bool, isObjectHidden: Bool = false, filter: ImageFilter? = nil) {
        self.size = size
        self.cropRect = cropRect
        self.isLooping = isLooping
        self.isMuted = isMuted
        self.isObjectHidden = isObjectHidden
        self.filter = filter
        asset = AVURLAsset(url: url)
        item = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: item)
        player.isMuted = isMuted
        player.actionAtItemEnd = .pause
        player.preventsDisplaySleepDuringVideoPlayback = false
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didReachEnd() }
        }
        Task { [weak self] in
            await self?.applyRotation()
            self?.isRotationApplied = true
            self?.updateOutput()
        }
        applyPlayback()
    }

    public func duration() async -> Double {
        guard let duration = try? await asset.load(.duration), duration.seconds.isFinite else { return 0 }
        return duration.seconds
    }

    public func setPlaying(_ isPlaying: Bool) {
        if isPlaying, hasReachedEnd {
            seek(to: 0)
        }
        self.isPlaying = isPlaying
        applyPlayback()
    }

    public func seek(to seconds: Double) {
        hasReachedEnd = false
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func didReachEnd() {
        if isLooping {
            seek(to: 0)
            applyPlayback()
        } else {
            hasReachedEnd = true
            isPlaying = false
        }
    }

    private func applyPlayback() {
        if isPlaying, !isObjectHidden, !isSystemPaused {
            player.play()
        } else {
            player.pause()
        }
    }

    /// The video output hands out frames as they are stored, without the rotation a phone records
    private func applyRotation() async {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let transform = try? await track.load(.preferredTransform), !transform.isIdentity,
              let composition = try? await AVVideoComposition.videoComposition(withPropertiesOf: asset)
        else { return }
        item.videoComposition = composition
    }

    private var frameSize: CGSize {
        // A blur's radius is in image pixels, so a smaller frame would make it look stronger
        guard filter == nil, let outputPixelWidth, cropRect.width > 0, size.width > 0 else { return size }
        let scale = outputPixelWidth / (size.width * cropRect.width)
        guard scale > 0, scale < 1 else { return size }
        return CGSize(width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up))
    }

    /// Has the frames delivered at `frameSize`. The size of an output is fixed, so a new one replaces it
    private func updateOutput() {
        let frameSize = frameSize
        guard isRotationApplied, output?.frameSize != frameSize else { return }
        if let output {
            item.remove(output.video)
        }
        let video = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferWidthKey as String: Int(frameSize.width),
            kCVPixelBufferHeightKey as String: Int(frameSize.height),
        ])
        item.add(video)
        output = (video, frameSize)
        if player.rate == 0 {
            // A paused item hands the new output no frame on its own
            player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    /// Polling goes on while paused by the user, so that a seek still shows its frame
    private func applyPolling() {
        if didFrameOutput != nil, !isObjectHidden, !isSystemPaused {
            guard pollTask == nil else { return }
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    self?.outputNewFrame()
                    try? await Task.sleep(for: self?.isOutputWatched == false ? Self.unwatchedPollInterval : Self.pollInterval)
                }
            }
        } else {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    private func outputNewFrame() {
        guard let output = output?.video else { return }
        let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: itemTime),
              let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil)
        else { return }
        lastFrame = CIImage(cvPixelBuffer: pixelBuffer)
        outputLastFrame()
    }

    private func outputLastFrame() {
        guard !lastFrame.extent.isEmpty else { return }
        didFrameOutput?(filtered(lastFrame))
    }
}

extension VideoFileRenderer: OutputFittedRenderer {
    public func setRenderTexture(updator: @escaping (CIImage) -> Void) {
        didFrameOutput = updator
        outputLastFrame()
        applyPolling()
    }

    public func snapshot() -> CIImage {
        lastFrame
    }

    public func disableRenderTexture() {
        didFrameOutput = nil
        applyPolling()
    }

    public func setObjectHidden(_ isHidden: Bool) {
        guard isHidden != isObjectHidden else { return }
        isObjectHidden = isHidden
    }

    public func setOutputWatched(_ isWatched: Bool) {
        guard isWatched != isOutputWatched else { return }
        isOutputWatched = isWatched
        // The poll that waits the longer interval is replaced, so that the video is smooth at once
        pollTask?.cancel()
        pollTask = nil
        applyPolling()
    }

    public func pauseRendering() {
        isSystemPaused = true
        applyPlayback()
        applyPolling()
    }

    public func resumeRendering() {
        isSystemPaused = false
        applyPlayback()
        applyPolling()
    }

    public func stopRendering() {
        disableRenderTexture()
        player.pause()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
    }
}
