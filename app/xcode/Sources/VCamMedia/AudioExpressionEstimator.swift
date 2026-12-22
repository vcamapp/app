import Foundation
import SoundAnalysis
import VCamEntity
import AVFAudio
import Synchronization

private final class ExpressionAnalyzerState: Sendable {
    private struct State: @unchecked Sendable {
        var format: AVAudioFormat?
        /// Loads the classifier when made, so it waits for the first buffer to analyze
        var analyzer: SNAudioStreamAnalyzer?
        var previousSampleTime = Date()
    }

    private let state = Mutex(State())
    private let inversedFps: Double = 1 / 8

    func configure(format: AVAudioFormat) {
        state.withLock { state in
            state.format = format
            state.analyzer = nil
        }
    }

    func reset() {
        state.withLock { state in
            state.format = nil
            state.analyzer = nil
            state.previousSampleTime = Date()
        }
    }

    /// Drops the audio heard so far, which would otherwise count for the next result however late it comes
    func discardAnalyzer() {
        state.withLock { $0.analyzer = nil }
    }

    func analyzeIfNeeded(buffer: AVAudioPCMBuffer, sampleTime: AVAudioFramePosition, observer: any SNResultsObserving) {
        state.withLock { state in
            guard let format = state.format else { return }
            guard Date().timeIntervalSince(state.previousSampleTime) >= inversedFps else { return }

            let analyzer = state.analyzer ?? Self.makeAnalyzer(format: format, observer: observer)
            state.analyzer = analyzer
            analyzer.analyze(buffer, atAudioFramePosition: sampleTime)
            state.previousSampleTime = Date()
        }
    }

    private static func makeAnalyzer(format: AVAudioFormat, observer: any SNResultsObserving) -> SNAudioStreamAnalyzer {
        let analyzer = SNAudioStreamAnalyzer(format: format)
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTimeMakeWithSeconds(0.5, preferredTimescale: 48_000)
            request.overlapFactor = 0.9
            try analyzer.add(request, withObserver: observer)
        } catch {
            // Silently fail if sound classification is unavailable
        }
        return analyzer
    }
}

public final class AudioExpressionEstimator: NSObject, Sendable {
    private let analyzerState = ExpressionAnalyzerState()
    private let callbackState = CallbackState()

    public override init() {
        super.init()
    }

    /// Nothing is analyzed while there is no handler
    public func setOnUpdate(_ handler: (@Sendable (FacialExpression) -> Void)?) {
        callbackState.setOnUpdate(handler)
        if handler == nil {
            analyzerState.discardAnalyzer()
        }
    }

    public func configure(format: AVAudioFormat) {
        analyzerState.configure(format: format)
    }

    public func reset() {
        analyzerState.reset()
    }

    /// Rate-limited to about 8 times a second
    public func analyze(buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        guard callbackState.hasHandler else { return }
        analyzerState.analyzeIfNeeded(buffer: buffer, sampleTime: time.sampleTime, observer: self)
    }
}

private final class CallbackState: Sendable {
    private let onUpdate = Mutex<(@Sendable (FacialExpression) -> Void)?>(nil)

    var hasHandler: Bool {
        onUpdate.withLock { $0 != nil }
    }

    func setOnUpdate(_ handler: (@Sendable (FacialExpression) -> Void)?) {
        onUpdate.withLock { $0 = handler }
    }

    func notifyExpression(_ expression: FacialExpression) {
        onUpdate.withLock { $0 }?(expression)
    }
}

extension AudioExpressionEstimator: SNResultsObserving {
    public func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult,
              let classification = result.classification(forIdentifier: "laughter") else {
            callbackState.notifyExpression(.neutral)
            return
        }

        let expression: FacialExpression = classification.confidence > 0.5 ? .laugh : .neutral
        callbackState.notifyExpression(expression)
    }
}
