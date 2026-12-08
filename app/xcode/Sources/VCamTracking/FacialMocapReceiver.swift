import Network
import Combine
import VCamBridge
import VCamEntity
import Accelerate
import VCamLogger
import Synchronization
import VCamTrackingCore

@Observable
@MainActor
public final class FacialMocapReceiver {
    @ObservationIgnored private let session = UDPDatagramSession()
    @ObservationIgnored nonisolated private let faceRoute: FaceResamplerRoute
    @ObservationIgnored private let smoothingStorage: TrackingSmoothingStorage
    nonisolated private static let queue = DispatchQueue(label: "com.github.tattn.vcam.facialmocapreceiver")
    /// Bumped on every stop so a start token still being sent for a stopped
    /// session, off the MainActor, is dropped instead of starting the sender.
    nonisolated private let handshakeGeneration = Mutex(0)

    public private(set) var connectionStatus = ConnectionStatus.disconnected
    /// Nothing arrived for a while after asking the sender to stream
    public private(set) var isDataMissing = false

    @ObservationIgnored private var handshakeTask: Task<Void, Never>?
    /// Kept through restarts, which come back to the same missing data
    @ObservationIgnored private var waitingForDataSince: ContinuousClock.Instant?

    @ObservationIgnored private var shouldAutoReconnect = true
    @ObservationIgnored private var lastConnectedIP: String?
    @ObservationIgnored private let timeoutWatchdog = DataTimeoutWatchdog(timeout: .seconds(2))
    @ObservationIgnored private let restartRetry = ListenerRestartRetry()

    nonisolated private static let port = NWEndpoint.Port(integerLiteral: AppVariant.current.facialMocapPort)
    private static let handshakeInterval = Duration.seconds(2)
    private static let dataMissingDelay = Duration.seconds(6)

    public init(smoothing: TrackingSmoothing) {
        let smoothingStorage = TrackingSmoothingStorage(smoothing)
        self.smoothingStorage = smoothingStorage
        faceRoute = FaceResamplerRoute(labelPrefix: "facial-mocap", smoothingStorage: smoothingStorage)
    }

    /// Throws only when the listener cannot be created. Failures after
    /// startup are handled by the state handlers, which restart the listener.
    public func connect(ip: String) async throws {
        restartRetry.cancel()
        shouldAutoReconnect = true
        lastConnectedIP = ip
        try start(ip: ip)
    }

    public func stop() async {
        shouldAutoReconnect = false
        restartRetry.cancel()
        stopInternal()
        waitingForDataSince = nil
        isDataMissing = false
    }

    private func start(ip: String) throws {
        stopInternal()
        try startServer()
        waitingForDataSince = waitingForDataSince ?? .now
        repeatHandshakeUntilDataArrives(ip: ip)
    }

    private func stopInternal() {
        handshakeGeneration.withLock { $0 += 1 }
        handshakeTask?.cancel()
        handshakeTask = nil
        timeoutWatchdog.stop()

        session.stop()
        connectionStatus = .disconnected

        stopResamplers()
    }

    private func startTimeoutWatchdog() {
        timeoutWatchdog.start(
            isActive: { [weak self] in
                guard let self else { return false }
                // Not `== .connected`: a connection stuck in .waiting never
                // reaches .ready and has to be restarted too.
                return self.connectionStatus != .disconnected
            },
            onTimeout: { [weak self] in
                self?.restartIfNeeded()
            }
        )
    }

    private func restartIfNeeded() {
        restartRetry.cancel()
        stopInternal()
        guard shouldAutoReconnect, let ip = lastConnectedIP else { return }
        // Stays stoppable from the connect button while the restart waits
        connectionStatus = .connecting
        restartRetry.start { [weak self] in
            try self?.start(ip: ip)
        } orRetry: { [weak self] in
            self?.restartIfNeeded()
        }
    }

    nonisolated func updateSmoothing(_ smoothing: TrackingSmoothing) {
        smoothingStorage.update(smoothing)
        if !smoothing.isEnabled {
            Task { @MainActor in
                stopResamplers()
            }
        }
    }

    /// A datagram parsed on the receive queue, and whether the face already went to the resamplers there
    private struct Received: Sendable {
        var data: FacialMocapData
        var receivedAt: TimeInterval
        var facePushed: Bool
    }

    nonisolated private static func receive(_ data: Data, receivedAt: TimeInterval, route: FaceResamplerRoute) -> Received? {
        guard let rawData = String(data: data, encoding: .utf8),
              let mocapData = FacialMocapData(rawData: rawData) else { return nil }
        let facePushed = route.push(at: receivedAt) { conversion, previousBlendShape in
            faceValues(mocapData, conversion: conversion, previousBlendShape: &previousBlendShape)
        }
        return Received(data: mocapData, receivedAt: receivedAt, facePushed: facePushed)
    }

    private func handle(_ received: Received?) {
        guard let received else { return }
        timeoutWatchdog.markDataReceived()
        faceRoute.send(faceConversion(), pushed: received.facePushed, receivedAt: received.receivedAt) { conversion, previousBlendShape in
            Self.faceValues(received.data, conversion: conversion, previousBlendShape: &previousBlendShape)
        }
    }

    private func faceConversion() -> FaceResamplerRoute.Conversion? {
        let tracking = Tracking.shared
        guard tracking.faceTrackingMethod == .iFacialMocap, let mode = tracking.activeFaceMappingMode else { return nil }
        return .init(mode: mode, useEyeTracking: tracking.useEyeTracking, useVowelEstimation: false)
    }

    /// The blend shape array is halved toward the previous packet's before resampling
    nonisolated private static func faceValues(_ data: FacialMocapData, conversion: FaceResamplerRoute.Conversion,
                                               previousBlendShape: inout [Float]?) -> [Float] {
        switch conversion.mode {
        case .perfectSync:
            return data.perfectSync(useEyeTracking: conversion.useEyeTracking)
        case .blendShape:
            let values = data.vcamHeadTransform(useEyeTracking: conversion.useEyeTracking)
            let filtered = previousBlendShape.map { vDSP.linearInterpolate($0, values, using: 0.5) } ?? values
            previousBlendShape = filtered
            return filtered
        }
    }

    func stopResamplers() {
        faceRoute.stop()
    }

    func calibrateHeadPosition() {
        faceRoute.calibrateHeadPosition()
    }
}

extension FacialMocapReceiver {
    private func startServer() throws {
        try session.start(
            on: Self.port,
            queue: Self.queue,
            onEnded: { [weak self] in
                self?.restartIfNeeded()
            },
            onConnectionStarted: { [weak self] in
                guard let self else { return }
                self.startTimeoutWatchdog()
            },
            onReady: { [weak self] in
                guard let self else { return }
                self.connectionStatus = .connected
                self.waitingForDataSince = nil
                self.isDataMissing = false
                self.startTimeoutWatchdog()
            },
            receive: { [faceRoute] data, receivedAt in
                Self.receive(data, receivedAt: receivedAt, route: faceRoute)
            },
            onData: { [weak self] received in
                self?.handle(received)
            }
        )
        connectionStatus = .connecting
    }
}

extension FacialMocapReceiver {
    /// The token goes over UDP, so its arrival is only known from the data that follows:
    /// it is resent until then, which also starts a sender restarted while waiting
    private func repeatHandshakeUntilDataArrives(ip: String) {
        let generation = handshakeGeneration.withLock { $0 }
        handshakeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.connectionStatus == .connecting, let waitingSince = self.waitingForDataSince else { return }
                self.isDataMissing = ContinuousClock.now - waitingSince >= Self.dataMissingDelay
                self.requestConnection(ip: ip, generation: generation)
                try? await Task.sleep(for: Self.handshakeInterval)
            }
        }
    }

    /// Asks the sender to start streaming. Data arrives on the listener above,
    /// so this connection is only needed until the token is sent.
    private nonisolated func requestConnection(ip: String, generation: Int) {
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: Self.port, using: .udp)

        @Sendable func finish() {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }

        connection.stateUpdateHandler = { [self] state in
            guard handshakeGeneration.withLock({ $0 }) == generation else {
                finish()
                return
            }
            switch state {
            case .setup, .preparing, .cancelled: ()
            case .waiting(let error):
                Logger.log("Start token connection waiting: \(error.localizedDescription)")
                finish()
            case .ready:
                let token = "iFacialMocap_sahuasouryya9218sauhuiayeta91555dy3719|sendDataVersion=v2".data(using: .utf8)
                connection.send(content: token, completion: .contentProcessed { error in
                    if let error {
                        Logger.log("Failed to send the start token: \(error.localizedDescription)")
                    }
                    finish()
                })
            case .failed(let error):
                Logger.log("Start token connection failed: \(error.localizedDescription)")
                finish()
            @unknown default: ()
            }
        }
        connection.start(queue: Self.queue)
    }
}
