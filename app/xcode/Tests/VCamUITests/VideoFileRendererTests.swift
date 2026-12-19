import AVFoundation
import Foundation
import Testing
import VCamEntity
@testable import VCamUI

@MainActor
@Suite(.serialized)
struct VideoFileRendererTests {
    private static let directory: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "VideoFileRendererTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func writeVideo(name: String, width: Int = 64, height: Int = 32, seconds: Double = 0.3, transform: CGAffineTransform = .identity) async throws -> URL {
        let url = directory.appending(path: name)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let frameRate = 30
        for frame in 0..<Int(seconds * Double(frameRate)) {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(1))
            }
            let pool = try #require(adaptor.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 8 % 255), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(frameRate)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return url
    }

    @Test
    func theSizeIsTheOneTheFramesAreStoredAt() async throws {
        let url = try await Self.writeVideo(name: "plain.mp4")

        #expect(try await VideoFileRenderer.size(of: url) == CGSize(width: 64, height: 32))
    }

    @Test
    func theSizeFollowsTheRotationTheFileAsksFor() async throws {
        let url = try await Self.writeVideo(name: "rotated.mp4", transform: CGAffineTransform(rotationAngle: .pi / 2))

        #expect(try await VideoFileRenderer.size(of: url) == CGSize(width: 32, height: 64))
    }

    @Test
    func aFileThatIsNotAVideoIsRefused() async throws {
        let url = Self.directory.appending(path: "garbage.mp4")
        try Data("not a video".utf8).write(to: url)

        await #expect(throws: VideoFileRenderer.LoadError.self) {
            try await VideoFileRenderer.size(of: url)
        }
    }

    @Test
    func framesReachTheTexture() async throws {
        let url = try await Self.writeVideo(name: "frames.mp4", seconds: 1)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }
        var frames = 0
        var extent = CGRect.zero

        renderer.setRenderTexture { image in
            frames += 1
            extent = image.extent
        }

        await waitUntil { frames > 2 }
        #expect(extent.size == CGSize(width: 64, height: 32))
    }

    @Test
    func aVideoThatDoesNotLoopStopsAtItsEndAndStartsOverWhenPlayed() async throws {
        let url = try await Self.writeVideo(name: "once.mp4")
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: false, isMuted: true)
        defer { renderer.stopRendering() }

        await waitUntil { !renderer.isPlaying }

        renderer.setPlaying(true)
        #expect(renderer.isPlaying)
        await waitUntil { renderer.time < 0.25 || !renderer.isPlaying }
    }

    @Test
    func aLoopingVideoKeepsPlayingPastItsEnd() async throws {
        let url = try await Self.writeVideo(name: "loop.mp4", seconds: 0.2)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }

        // The time going back means the end was reached and the video started over
        var latest = 0.0
        var hasStartedOver = false
        await waitUntil {
            let time = renderer.time
            hasStartedOver = hasStartedOver || time < latest
            latest = time
            return hasStartedOver
        }
        await waitUntil { renderer.time > 0.05 }

        #expect(renderer.isPlaying)
    }

    @Test
    func hidingPausesAndShowingContinues() async throws {
        let url = try await Self.writeVideo(name: "hidden.mp4", seconds: 3)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }
        await waitUntil { renderer.time > 0.05 }

        renderer.setObjectHidden(true)
        try await Task.sleep(for: .milliseconds(100))
        let hiddenTime = renderer.time
        try await Task.sleep(for: .milliseconds(200))

        #expect(renderer.time == hiddenTime)
        #expect(renderer.isPlaying)

        renderer.setObjectHidden(false)
        await waitUntil { renderer.time > hiddenTime }
    }

    @Test
    func aHiddenVideoSendsNoFramesUntilShown() async throws {
        let url = try await Self.writeVideo(name: "hidden-frames.mp4", seconds: 3)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }
        var frames = 0
        renderer.setRenderTexture { _ in frames += 1 }
        await waitUntil { frames > 0 }

        renderer.setObjectHidden(true)
        try await Task.sleep(for: .milliseconds(200))
        let hiddenFrames = frames
        renderer.seek(to: 2)
        try await Task.sleep(for: .milliseconds(500))

        #expect(frames == hiddenFrames)

        renderer.setObjectHidden(false)
        await waitUntil { frames > hiddenFrames }
    }

    private struct FrameSize: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var outputPixelWidth: CGFloat?
        var cropRect = CGRect.unit
        var isFiltered = false
        var expected: CGSize
    }

    @Test(arguments: [
        FrameSize(testDescription: "comes whole until the output width is known",
                  outputPixelWidth: nil, expected: .init(width: 320, height: 160)),
        FrameSize(testDescription: "comes no larger than it is drawn",
                  outputPixelWidth: 100, expected: .init(width: 100, height: 50)),
        FrameSize(testDescription: "never comes larger than it is stored",
                  outputPixelWidth: 1000, expected: .init(width: 320, height: 160)),
        FrameSize(testDescription: "the cropped part spans the output width",
                  outputPixelWidth: 80, cropRect: .init(x: 0, y: 0, width: 0.5, height: 1), expected: .init(width: 160, height: 80)),
        FrameSize(testDescription: "a filter keeps the size so that its look stays the same",
                  outputPixelWidth: 100, isFiltered: true, expected: .init(width: 320, height: 160)),
    ])
    private func framesComeAtTheSizeTheOutputNeeds(_ size: FrameSize) async throws {
        let url = try await Self.writeVideo(name: "fitted.mp4", width: 320, height: 160, seconds: 1)
        let filter = ImageFilter(configuration: .init(filters: ImageFilterConfiguration.FilterType.allCases.map { .init(type: $0) }))
        let renderer = VideoFileRenderer(url: url, size: .init(width: 320, height: 160), cropRect: size.cropRect,
                                         isLooping: true, isMuted: true, filter: size.isFiltered ? filter : nil)
        defer { renderer.stopRendering() }
        renderer.outputPixelWidth = size.outputPixelWidth

        renderer.setRenderTexture { _ in }

        await waitUntil { renderer.snapshot().extent.size == size.expected }
    }

    @Test
    func aPausedVideoIsRedrawnAtItsNewSize() async throws {
        let url = try await Self.writeVideo(name: "paused.mp4", width: 320, height: 160, seconds: 1)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 320, height: 160), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }
        renderer.outputPixelWidth = 80
        renderer.setRenderTexture { _ in }
        await waitUntil { renderer.snapshot().extent.width == 80 }
        renderer.setPlaying(false)

        renderer.outputPixelWidth = 200

        await waitUntil { renderer.snapshot().extent.width == 200 }
        #expect(!renderer.isPlaying)
    }

    @Test
    func aRotatedVideoOnlyComesUpright() async throws {
        let url = try await Self.writeVideo(name: "upright.mp4", transform: CGAffineTransform(rotationAngle: .pi / 2))
        let renderer = VideoFileRenderer(url: url, size: .init(width: 32, height: 64), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }
        var sizes: [CGSize] = []

        renderer.setRenderTexture { sizes.append($0.extent.size) }

        await waitUntil { sizes.count > 2 }
        #expect(sizes.allSatisfy { $0 == CGSize(width: 32, height: 64) })
    }

    @Test
    func anUnwatchedVideoSendsFewerFrames() async throws {
        let url = try await Self.writeVideo(name: "unwatched.mp4", seconds: 3)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: true, isMuted: true)
        defer { renderer.stopRendering() }
        var frames = 0
        renderer.setRenderTexture { _ in frames += 1 }
        await waitUntil { frames > 0 }

        renderer.setOutputWatched(false)
        frames = 0
        try await Task.sleep(for: .seconds(1))

        #expect((1...RenderTextureManager.unwatchedFPS + 1).contains(frames))
    }

    @Test
    func theLengthComesFromTheFile() async throws {
        let url = try await Self.writeVideo(name: "length.mp4", seconds: 1)
        let renderer = VideoFileRenderer(url: url, size: .init(width: 64, height: 32), isLooping: false, isMuted: true)
        defer { renderer.stopRendering() }

        #expect(abs(await renderer.duration() - 1) < 0.1)
    }
}
