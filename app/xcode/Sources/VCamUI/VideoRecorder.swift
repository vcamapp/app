import Foundation
import AVFoundation
import Metal
import AppKit
import Synchronization
import VCamBridge
import VCamEntity
import VCamMedia
import VCamTracking
import VCamTrackingCore
import VCamLogger

public enum RecordingState: Equatable {
    case idle
    case preparing
    case recording
    case finishing
}

private enum RecordingError: LocalizedError {
    case appendFailed(AVMediaType)
    case cannotAddInput(AVMediaType)
    case cannotStartWriting
    case cannotCreatePixelBuffer(CVReturn)
    case cannotFinishWriting

    var errorDescription: String? {
        switch self {
        case let .appendFailed(mediaType): "Failed to append \(mediaType.rawValue) media."
        case let .cannotAddInput(mediaType): "Failed to add the \(mediaType.rawValue) input."
        case .cannotStartWriting: "Failed to start writing."
        case let .cannotCreatePixelBuffer(status): "Failed to create a pixel buffer. (\(status))"
        case .cannotFinishWriting: "Failed to finish writing."
        }
    }
}

/// The video frames of a recording. They are encoded on whichever thread renders them and
/// appended on a GPU thread once their copy has landed, so a busy main thread never holds them back.
/// The writer objects are not Sendable; they are only touched while `VideoRecorder` holds its lock
private struct VideoSession: @unchecked Sendable {
    let writer: AVAssetWriter
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var pixelBufferWriter: MetalPixelBufferWriter?
    private(set) var frameCount: Int64 = 0
    private var startDate = Date()
    private(set) var baseHostTime = mach_absolute_time()

    init(writer: AVAssetWriter, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
        self.writer = writer
        self.adaptor = adaptor
    }

    /// - Parameter landed: runs on a GPU thread once the frame is in the pixel buffer
    mutating func encode(
        _ frame: any MTLTexture, on commandBuffer: any MTLCommandBuffer,
        landed: @escaping @Sendable (CVPixelBuffer, CMTime) -> Void
    ) throws {
        // The input is real-time, so drop the frame when the writer can't keep up
        guard adaptor.assetWriterInput.isReadyForMoreMediaData,
              let pixelBufferPool = adaptor.pixelBufferPool else { return }

        // The frame's own pixel buffer is tagged sRGB for the virtual camera, and the encoder would
        // convert a tagged frame to the file's transfer function. The copy is untagged, so the file
        // keeps the frame's values as they are
        var pixelBuffer: CVPixelBuffer?
        let pixelBufferStatus = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pixelBufferPool, &pixelBuffer)
        guard pixelBufferStatus == kCVReturnSuccess, let pixelBuffer else {
            throw RecordingError.cannotCreatePixelBuffer(pixelBufferStatus)
        }

        if pixelBufferWriter?.device !== frame.device {
            pixelBufferWriter = MetalPixelBufferWriter(device: frame.device)
        }
        guard pixelBufferWriter?.encode(frame, to: pixelBuffer, mirrored: false, on: commandBuffer) == true else { return }

        let isFirstFrame = frameCount == 0
        if isFirstFrame {
            startDate = Date()
            baseHostTime = mach_absolute_time()
        }
        // Stamped while encoding so the recording follows the frame, not the GPU
        let presentationTime = CMTimeMakeWithSeconds(Date().timeIntervalSince(startDate), preferredTimescale: Int32(NSEC_PER_SEC))

        nonisolated(unsafe) let buffer = pixelBuffer
        commandBuffer.addCompletedHandler { _ in
            landed(buffer, presentationTime)
        }
        if isFirstFrame {
            // Started just before the first append to avoid latency, as the video's expectsMediaDataInRealTime is true.
            // Waits for a frame that is actually on its way, since starting the session twice raises an exception
            writer.startSession(atSourceTime: .zero)
        }
        frameCount += 1
    }

    /// Appends a frame whose copy has landed
    func append(_ pixelBuffer: CVPixelBuffer, at presentationTime: CMTime) throws {
        // Readiness can drop while the GPU copies the frame, and appending then raises an exception
        guard adaptor.assetWriterInput.isReadyForMoreMediaData else { return }
        guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
            // Distinguish a failed writer from transient backpressure; only the former ends the recording
            if writer.status != .writing {
                throw writer.error ?? RecordingError.appendFailed(.video)
            }
            return
        }
    }
}

@MainActor
@Observable
public final class VideoRecorder { // TODO: Migrate new API for macOS 26+
    public nonisolated static let shared = VideoRecorder()

    public private(set) var state: RecordingState = .idle {
        // Writing the file after stop() is still output
        didSet { FrameOutputActivity.shared.isRecording = state != .idle }
    }
    public var isRecording: Bool {
        state == .recording
    }
    public private(set) var recordingStartedAt: Date?
    /// Levels of the audio written to the file, in the range of ``AudioLevelMeter``
    public private(set) var micLevel: Float = 0
    public private(set) var desktopAudioLevel: Float = 0

    @ObservationIgnored private var assetwriter: AVAssetWriter?
    /// Set while frames are being written. The lock also keeps the appends one at a time,
    /// which the writer input requires
    @ObservationIgnored private let videoSession = Mutex<VideoSession?>(nil)
    @ObservationIgnored private var assetAudioWriterInput: AVAssetWriterInput?
    @ObservationIgnored private var assetPCAudioWriterInput: AVAssetWriterInput?

    @ObservationIgnored private var sampleCount = CMTimeValue(0)
    @ObservationIgnored private var pcSampleCount = CMTimeValue(0)
    @ObservationIgnored private var outputURL: URL!
    @ObservationIgnored private var temporaryOutputURL: URL!

    /// Writing the file continues after `stop()` returns
    @ObservationIgnored private var finishingTask: Task<Void, Never>?

    @ObservationIgnored private var converter: AudioConverter?
    private let expectedFormat = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    private static let audioOutputSettings: [String: any Sendable] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: 1,
        AVSampleRateKey: 48000,
        AVEncoderBitRateKey: 128000
    ]
    @ObservationIgnored private var systemAudioRecorder: ScreenRecorder?
    @ObservationIgnored private let micLevelMeter = AudioLevelMeter()
    @ObservationIgnored private let desktopAudioLevelMeter = AudioLevelMeter()

    nonisolated init() {}

    public func start(with outputDirectory: URL, name: String, format: VideoFormat, screenResolution: ScreenResolution, capturesMicAudio: Bool, capturesSystemAudio: Bool) throws {
        Logger.log("")
        guard case .idle = state else { return }
        state = .preparing
        do {
            try startRecording(with: outputDirectory, name: name, format: format, screenResolution: screenResolution, capturesMicAudio: capturesMicAudio, capturesSystemAudio: capturesSystemAudio)
        } catch {
            failRecording(error)
            throw error
        }
    }

    private func startRecording(with outputDirectory: URL, name: String, format: VideoFormat, screenResolution: ScreenResolution, capturesMicAudio: Bool, capturesSystemAudio: Bool) throws {
        temporaryOutputURL = outputDirectory.appending(path: "\(name)_tmp.\(format.extension)")
        outputURL = outputDirectory.appending(path: "\(name).\(format.extension)")

        let assetwriter = try AVAssetWriter(outputURL: temporaryOutputURL, fileType: format.fileType)
        let outputSettings = screenResolution.videoOutputSettings(format: format)
        let assetVideoWriterInput = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        // Provide the attributes so that the adaptor exposes a pixel buffer pool;
        // rendering into a single reused buffer could corrupt frames the encoder still holds
        let assetVideoWriterAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: assetVideoWriterInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: screenResolution.size.width,
            kCVPixelBufferHeightKey as String: screenResolution.size.height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            // The frame is copied in with Metal, which needs an IOSurface behind the buffer
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])

        let assetAudioWriterInput = capturesMicAudio ? AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioOutputSettings) : nil

        let assetPCAudioWriterInput = capturesSystemAudio ? AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 48000,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]) : nil

        assetVideoWriterInput.expectsMediaDataInRealTime = true
        assetAudioWriterInput?.expectsMediaDataInRealTime = true
        assetPCAudioWriterInput?.expectsMediaDataInRealTime = true

        guard assetwriter.canAdd(assetVideoWriterInput) else { throw RecordingError.cannotAddInput(.video) }
        assetwriter.add(assetVideoWriterInput)
        if let assetAudioWriterInput {
            guard assetwriter.canAdd(assetAudioWriterInput) else { throw RecordingError.cannotAddInput(.audio) }
            assetwriter.add(assetAudioWriterInput)
        }
        if let assetPCAudioWriterInput {
            guard assetwriter.canAdd(assetPCAudioWriterInput) else { throw RecordingError.cannotAddInput(.audio) }
            assetwriter.add(assetPCAudioWriterInput)
        }

        guard assetwriter.startWriting() else {
            throw assetwriter.error ?? RecordingError.cannotStartWriting
        }

        // Committed only after every step succeeded so a failed setup never leaves the recorder half-initialized
        self.assetwriter = assetwriter
        let session = VideoSession(writer: assetwriter, adaptor: assetVideoWriterAdaptor)
        videoSession.withLock { $0 = session }
        self.assetAudioWriterInput = assetAudioWriterInput
        self.assetPCAudioWriterInput = assetPCAudioWriterInput

        state = .recording
        recordingStartedAt = .now
        sampleCount = 0
        pcSampleCount = 0

        if capturesSystemAudio {
            systemAudioRecorder = ScreenRecorder.audioOnly { buffer in
                Self.shared.renderPCAudioFrame(buffer)
            } onStartFailure: { error in
                // The video keeps recording without desktop audio, so tell the user
                // instead of finishing a recording that is silently missing it
                VCamAlert.showError(title: String(localized: .failedToRecordDesktopAudio), message: error.localizedDescription)
            }
        }

        if capturesMicAudio {
            AvatarAudioManager.shared.start(usage: .record)
        }
    }

    public func stop() {
        Logger.log("")
        switch state {
        case .recording:
            break
        case .idle, .preparing, .finishing:
            return
        }
        state = .finishing
        let capturedSystemAudio = assetPCAudioWriterInput != nil
        let writtenFrames = videoSession.withLock { $0?.frameCount } ?? 0

        releaseRecordingSession()
        AvatarAudioManager.shared.stop(usage: .record)

        guard let assetwriter else {
            state = .idle
            return
        }

        finishingTask = Task { @MainActor in
            if let systemAudioRecorder {
                await systemAudioRecorder.stopCapture()
                self.systemAudioRecorder = nil
            }

            await assetwriter.finishWriting()
            self.assetwriter = nil
            // Tells a writer that failed to finish apart from a finished file that could not be read back
            guard assetwriter.status == .completed else {
                Logger.log("Recording not finished: status \(assetwriter.status.rawValue), \(self.writtenSummary(frames: writtenFrames))")
                self.abortRecording(assetwriter.error ?? RecordingError.cannotFinishWriting)
                return
            }

            do {
                if capturedSystemAudio {
                    try await self.mergeAudioTracks(fileType: assetwriter.outputFileType)
                } else {
                    // The mic track, if any, is already AAC, so the first-pass file is final as is
                    try FileManager.default.moveItem(at: self.temporaryOutputURL, to: self.outputURL)
                }
            } catch {
                // The first-pass file is a finished recording, so it stays where it is for the user to pick up
                Logger.log("Recording not saved: \(self.writtenSummary(frames: writtenFrames))")
                Logger.error(error)
                VCamAlert.showError(
                    title: String(localized: .failedToSaveRecording),
                    message: "\(error.localizedDescription)\n\(self.temporaryOutputURL.path(percentEncoded: false))"
                )
            }
            self.state = .idle
        }
    }

    /// Puts the desktop audio and the mic on one track. A first-pass file that cannot be merged is still a finished
    /// recording with its audio on separate tracks, so it is saved as is rather than lost
    private func mergeAudioTracks(fileType: AVFileType) async throws {
        do {
            try await VideoConverter.mergeAudioTracks(
                asset: AVURLAsset(url: temporaryOutputURL),
                outputURL: outputURL,
                fileType: fileType,
                audioOutputSettings: Self.audioOutputSettings
            )
            try? FileManager.default.removeItem(at: temporaryOutputURL)
        } catch VideoConverter.ConversionError.noAudioTracks {
            try FileManager.default.moveItem(at: temporaryOutputURL, to: outputURL)
        } catch {
            Logger.error(error)
            try FileManager.default.moveItem(at: temporaryOutputURL, to: outputURL)
        }
    }

    /// The frames written and the size of the first-pass file
    private func writtenSummary(frames: Int64) -> String {
        let size = (try? temporaryOutputURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return "\(frames) frames, temporary file \(size.map { "\($0) bytes" } ?? "missing")"
    }

    /// Waits until a stopped recording has been written to its file
    public func waitUntilFinished() async {
        await finishingTask?.value
    }

    // Synchronous on purpose: this runs for every rendered frame and awaits nothing,
    // so wrapping it in a Task would only add allocations and ordering delays.
    // Callable from any thread, one frame at a time: nothing here waits for the main thread
    /// - Parameters:
    ///   - frame: the finished frame, top-down
    ///   - commandBuffer: the buffer that draws the frame, not committed yet
    public nonisolated func renderFrame(_ frame: any MTLTexture, on commandBuffer: any MTLCommandBuffer) {
        updateVideoSession { session in
            // Buffers committed to one queue complete in order, so the frames are appended in the
            // order they were encoded; the writer rejects frames that arrive out of order
            try session.encode(frame, on: commandBuffer) { [self] pixelBuffer, presentationTime in
                updateVideoSession { try $0.append(pixelBuffer, at: presentationTime) }
            }
        }
    }

    /// Does nothing unless recording. A failure ends the recording
    private nonisolated func updateVideoSession(_ body: (inout VideoSession) throws -> Void) {
        let failure: (any Error)? = videoSession.withLock { session in
            guard var current = session else { return nil }
            do {
                try body(&current)
                session = current
                return nil
            } catch {
                // Dropped here so that no later frame fails again before the main thread ends the recording
                session = nil
                return error
            }
        }
        guard let failure else { return }
        DispatchQueue.runOnMain {
            // `stop()` may have come first, and finishing reports the failed writer by itself
            guard case .recording = self.state else { return }
            self.abortRecording(failure)
        }
    }

    /// The host time of the first video frame, which the audio is aligned to. nil until that frame is encoded
    private var videoBaseHostTime: UInt64? {
        videoSession.withLock { session in
            guard let session, session.frameCount > 0 else { return nil }
            return session.baseHostTime
        }
    }

    public func renderAudioFrame(_ pcmBuffer: AVAudioPCMBuffer, time: AVAudioTime, latency: TimeInterval, device: AudioDevice?) async {
        // Lip sync keeps the mic running even when the recording leaves it out
        guard case .recording = state, let baseHostTime = videoBaseHostTime, assetAudioWriterInput != nil else { return }
        updateLevel(\.micLevel, to: micLevelMeter.level(of: pcmBuffer))

        if sampleCount <= 0 {
            var timeInterval = time.timeIntervalSince(hostTime: baseHostTime)
            if let device {
                // https://lists.apple.com/archives/coreaudio-api/2010/Jan/msg00046.html
                // https://developer.apple.com/forums/thread/131057
                // https://stackoverflow.com/questions/65600996/avaudioengine-reconcile-sync-input-output-timestamps-on-macos-ios
                let syncOffset = -TimeInterval(UserDefaults.standard.value(for: .recordMicSyncOffset)) / 1000
                timeInterval -= latency + device.latencyTimeInterval() + syncOffset
            }
            if timeInterval <= 0 {
                // Discard the audio buffer if it arrives faster than the video buffer
                return
            }
            sampleCount = CMTimeValue(expectedFormat.sampleRate * timeInterval)
        }

        let converter: AudioConverter
        if let currentConverter = self.converter {
            converter = currentConverter
        } else if let newConverter = AudioConverter(from: pcmBuffer.format, to: expectedFormat) {
            converter = newConverter
            self.converter = converter
        } else {
            return
        }

        guard let convertedBuffer = await converter.convert(pcmBuffer),
              let buffer = createSampleBuffer(pcmBuffer: convertedBuffer, sampleCount: &sampleCount) else {
            return
        }
        // createSampleBuffer has already advanced sampleCount, so a dropped
        // buffer leaves a silent gap instead of desyncing the rest of the audio
        guard let assetAudioWriterInput, assetAudioWriterInput.isReadyForMoreMediaData else { return }
        guard assetAudioWriterInput.append(buffer) else {
            if let assetwriter, assetwriter.status != .writing {
                abortRecording(assetwriter.error ?? RecordingError.appendFailed(.audio))
            }
            return
        }
    }

    func renderPCAudioFrame(_ sampleBuffer: CMSampleBuffer) {
        guard case .recording = state, let baseHostTime = videoBaseHostTime,
                let formatDescription = sampleBuffer.formatDescription,
              let sampleRate = (formatDescription.audioStreamBasicDescription?.mSampleRate).flatMap(TimeInterval.init),
              var sampleTimingInfo = (try? sampleBuffer.sampleTimingInfos())?.first
        else { return }
        updateLevel(\.desktopAudioLevel, to: desktopAudioLevelMeter.level(of: sampleBuffer))

        if pcSampleCount == 0 {
            let baseMediaTime = AVAudioTime.seconds(forHostTime: baseHostTime) // = CACurrentMediaTime
            let recordingDelay = sampleBuffer.presentationTimeStamp.seconds - baseMediaTime
            if recordingDelay <= 0 {
                return
            }
            pcSampleCount = CMTimeValue(sampleRate * recordingDelay)
        }

        let newTimeStamp = CMTime(value: pcSampleCount, timescale: CMTimeScale(sampleRate))

        // Optimize by assuming an implementation where entryCount is always 1
        let entryCount = 1
        sampleTimingInfo.decodeTimeStamp = .invalid
        sampleTimingInfo.presentationTimeStamp = newTimeStamp

        var newSampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: entryCount, sampleTimingArray: &sampleTimingInfo, sampleBufferOut: &newSampleBuffer)

        // Advance the sample count even for dropped buffers so later audio stays in sync
        defer {
            pcSampleCount += CMTimeValue(sampleBuffer.duration.seconds * sampleRate)
        }

        guard let assetPCAudioWriterInput, assetPCAudioWriterInput.isReadyForMoreMediaData else { return }
        guard assetPCAudioWriterInput.append(newSampleBuffer ?? sampleBuffer) else {
            if let assetwriter, assetwriter.status != .writing {
                abortRecording(assetwriter.error ?? RecordingError.appendFailed(.audio))
            }
            return
        }
    }

    private func createSampleBuffer(pcmBuffer: AVAudioPCMBuffer, sampleCount: inout CMTimeValue) -> CMSampleBuffer? {
        defer {
            sampleCount += CMTimeValue(pcmBuffer.frameLength)
        }
        return try? CMSampleBuffer.create(pcmBuffer: pcmBuffer, sampleCount: sampleCount)
    }

    /// Every audio buffer moves the smoothed level a little; steps this small stay under
    /// a pixel on the meter, so they are dropped instead of waking its observers
    private func updateLevel(_ level: ReferenceWritableKeyPath<VideoRecorder, Float>, to newValue: Float) {
        guard abs(self[keyPath: level] - newValue) >= 0.002 else { return }
        self[keyPath: level] = newValue
    }

    private func releaseRecordingSession() {
        videoSession.withLock { $0 = nil }
        assetAudioWriterInput = nil
        assetPCAudioWriterInput = nil
        converter = nil
        recordingStartedAt = nil
        micLevel = 0
        desktopAudioLevel = 0
        micLevelMeter.reset()
        desktopAudioLevelMeter.reset()
    }

    /// Ends a recording that the writer can no longer finish. Unlike a failed start, nothing else tells the user
    private func abortRecording(_ error: Error) {
        failRecording(error)
        VCamAlert.showError(title: String(localized: .failedToRecord), message: error.localizedDescription)
    }

    private func failRecording(_ error: Error) {
        // Released first so that no frame is appended while the writer is being cancelled
        releaseRecordingSession()
        // cancelWriting raises an exception unless the writer is actually writing
        if let assetwriter, assetwriter.status == .writing {
            assetwriter.cancelWriting()
        }
        assetwriter = nil
        if let systemAudioRecorder {
            Task { await systemAudioRecorder.stopCapture() }
        }
        systemAudioRecorder = nil
        AvatarAudioManager.shared.stop(usage: .record)
        // The writer may have already created the file (setup failures included)
        if let temporaryOutputURL {
            try? FileManager.default.removeItem(at: temporaryOutputURL)
        }
        state = .idle
        // A folder the system does not let the app create the file in is the user's to change, and the alert tells them
        if let error = error as? URLError, error.code == .cannotCreateFile {
            Logger.log("Recording failed, the file could not be created: \(error)")
        } else {
            Logger.error(error)
        }
    }
}

extension AVAudioPCMBuffer: @unchecked @retroactive Sendable {}
