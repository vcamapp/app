import Foundation
import AVFoundation
import Metal
import AppKit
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

@MainActor
@Observable
public final class VideoRecorder { // TODO: Migrate new API for macOS 26+
    public static let shared = VideoRecorder()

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
    @ObservationIgnored private var assetVideoWriterAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    @ObservationIgnored private var assetAudioWriterInput: AVAssetWriterInput?
    @ObservationIgnored private var assetPCAudioWriterInput: AVAssetWriterInput?

    @ObservationIgnored private var frameCount: Int64 = 0
    @ObservationIgnored private var startDate = Date()
    @ObservationIgnored private var sampleCount = CMTimeValue(0)
    @ObservationIgnored private var pcSampleCount = CMTimeValue(0)
    @ObservationIgnored private var baseHostTime = mach_absolute_time()
    @ObservationIgnored private var pixelBufferWriter: MetalPixelBufferWriter?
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
        self.assetVideoWriterAdaptor = assetVideoWriterAdaptor
        self.assetAudioWriterInput = assetAudioWriterInput
        self.assetPCAudioWriterInput = assetPCAudioWriterInput

        state = .recording
        recordingStartedAt = .now
        frameCount = 0
        sampleCount = 0
        pcSampleCount = 0
        baseHostTime = mach_absolute_time()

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

        releaseRecordingSession()
        AvatarAudioManager.shared.stop(usage: .record)

        guard let assetwriter else {
            state = .idle
            return
        }

        finishingTask = Task { @MainActor in
            defer {
                try? FileManager.default.removeItem(at: temporaryOutputURL)
            }
            if let systemAudioRecorder {
                await systemAudioRecorder.stopCapture()
                self.systemAudioRecorder = nil
            }

            await assetwriter.finishWriting()
            self.assetwriter = nil
            // Tells a writer that failed to finish apart from a finished file that could not be read back
            guard assetwriter.status == .completed else {
                Logger.log("Recording not finished: status \(assetwriter.status.rawValue), \(self.writtenSummary)")
                self.failRecording(assetwriter.error ?? RecordingError.cannotFinishWriting)
                return
            }

            do {
                if capturedSystemAudio {
                    do {
                        try await VideoConverter.mergeAudioTracks(
                            asset: AVURLAsset(url: self.temporaryOutputURL),
                            outputURL: self.outputURL,
                            fileType: assetwriter.outputFileType,
                            audioOutputSettings: Self.audioOutputSettings
                        )
                    } catch VideoConverter.ConversionError.noAudioTracks {
                        // Keep the video even when no audio sample arrived
                        try FileManager.default.moveItem(at: self.temporaryOutputURL, to: self.outputURL)
                    }
                } else {
                    // The mic track, if any, is already AAC, so the first-pass file is final as is
                    try FileManager.default.moveItem(at: self.temporaryOutputURL, to: self.outputURL)
                }
                self.state = .idle
            } catch {
                Logger.log("Recording not saved: \(self.writtenSummary)")
                self.failRecording(error)
            }
        }
    }

    /// The frames written and the size of the first-pass file
    private var writtenSummary: String {
        let size = (try? temporaryOutputURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return "\(frameCount) frames, temporary file \(size.map { "\($0) bytes" } ?? "missing")"
    }

    /// Waits until a stopped recording has been written to its file
    public func waitUntilFinished() async {
        await finishingTask?.value
    }

    // Synchronous on purpose: this runs for every rendered frame and awaits nothing,
    // so wrapping it in a Task would only add allocations and ordering delays
    public func renderFrame(_ frame: any MTLTexture, on commandQueue: any MTLCommandQueue) {
        guard case .recording = state,
              let assetWriterAdaptor = assetVideoWriterAdaptor else { return }

        // The input is real-time, so drop the frame when the writer can't keep up
        guard assetWriterAdaptor.assetWriterInput.isReadyForMoreMediaData,
              let pixelBufferPool = assetWriterAdaptor.pixelBufferPool else { return }

        var pixelBuffer: CVPixelBuffer?
        let pixelBufferStatus = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pixelBufferPool, &pixelBuffer)
        guard pixelBufferStatus == kCVReturnSuccess, let pixelBuffer else {
            failRecording(RecordingError.cannotCreatePixelBuffer(pixelBufferStatus))
            return
        }

        if pixelBufferWriter?.device !== frame.device {
            pixelBufferWriter = MetalPixelBufferWriter(device: frame.device)
        }
        guard let pixelBufferWriter else { return }

        let isFirstFrame = frameCount == 0
        if isFirstFrame {
            startDate = Date()
            baseHostTime = mach_absolute_time()
        }
        // Stamped while encoding so the recording follows the frame, not the GPU
        let presentationTime = currentPresentationTime

        nonisolated(unsafe) let buffer = pixelBuffer
        guard pixelBufferWriter.encode(frame, to: pixelBuffer, mirrored: false, on: commandQueue, completion: {
            // `DispatchQueue.main` keeps the frames in the order they were encoded;
            // `Task` does not promise that, and the writer rejects frames that arrive out of order
            DispatchQueue.runOnMain {
                self.append(buffer, at: presentationTime)
            }
        }) else { return }
        if isFirstFrame {
            // Started just before the first append to avoid latency, as the video's expectsMediaDataInRealTime is true.
            // Waits for a frame that is actually on its way, since starting the session twice raises an exception
            assetwriter?.startSession(atSourceTime: .zero)
        }
        frameCount += 1
    }

    /// Appends a frame whose copy has landed
    private func append(_ pixelBuffer: CVPixelBuffer, at presentationTime: CMTime) {
        guard case .recording = state, let assetWriterAdaptor = assetVideoWriterAdaptor else { return }
        // Readiness can drop while the GPU copies the frame, and appending then raises an exception
        guard assetWriterAdaptor.assetWriterInput.isReadyForMoreMediaData else { return }
        guard assetWriterAdaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
            // Distinguish a failed writer from transient backpressure; only the former ends the recording
            if let assetwriter, assetwriter.status != .writing {
                failRecording(assetwriter.error ?? RecordingError.appendFailed(.video))
            }
            return
        }
    }

    public func renderAudioFrame(_ pcmBuffer: AVAudioPCMBuffer, time: AVAudioTime, latency: TimeInterval, device: AudioDevice?) async {
        // Lip sync keeps the mic running even when the recording leaves it out
        guard case .recording = state, frameCount > 0, assetAudioWriterInput != nil else { return }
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
                failRecording(assetwriter.error ?? RecordingError.appendFailed(.audio))
            }
            return
        }
    }

    func renderPCAudioFrame(_ sampleBuffer: CMSampleBuffer) {
        guard case .recording = state, frameCount > 0,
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
                failRecording(assetwriter.error ?? RecordingError.appendFailed(.audio))
            }
            return
        }
    }

    var currentPresentationTime: CMTime {
        CMTimeMakeWithSeconds(Date().timeIntervalSince(startDate), preferredTimescale: Int32(NSEC_PER_SEC))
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
        assetVideoWriterAdaptor = nil
        assetAudioWriterInput = nil
        assetPCAudioWriterInput = nil
        converter = nil
        recordingStartedAt = nil
        micLevel = 0
        desktopAudioLevel = 0
        micLevelMeter.reset()
        desktopAudioLevelMeter.reset()
    }

    private func failRecording(_ error: Error) {
        // cancelWriting raises an exception unless the writer is actually writing
        if let assetwriter, assetwriter.status == .writing {
            assetwriter.cancelWriting()
        }
        assetwriter = nil
        releaseRecordingSession()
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
        Logger.error(error)
    }
}

extension AVAudioPCMBuffer: @unchecked @retroactive Sendable {}
