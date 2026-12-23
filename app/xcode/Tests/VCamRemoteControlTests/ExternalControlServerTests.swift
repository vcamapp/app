import Foundation
import Network
import Synchronization
import Testing
import VCamData
@testable import VCamRemoteControl

@MainActor
@Suite(.serialized)
struct ExternalControlServerTests {
    private static func makeRunningServer(networkAccess: ExternalControlNetworkAccess = .disabled) async throws -> (server: ExternalControlServer, port: UInt16) {
        // The shared library removes the unfinished models of the tests running in other processes
        let modelManager = ModelManager(models: [])
        let server = ExternalControlServer { VCamAPIService(connectionID: $0, modelManager: modelManager) }
        // Below the ports the system hands out to outgoing connections, which can be in use
        let port = UInt16.random(in: 40000..<49152)
        try server.start(port: port, networkAccess: networkAccess)
        try await waitUntilAccepting(port: port, networkAccess: networkAccess)
        return (server, port)
    }

    /// A listener refuses connections for a moment after it starts
    private static func waitUntilAccepting(port: UInt16, networkAccess: ExternalControlNetworkAccess) async throws {
        let hosts: [NWEndpoint.Host] = networkAccess == .disabled ? ["127.0.0.1"] : ["127.0.0.1", "::1"]
        for host in hosts {
            for _ in 0..<100 {
                if await accepts(host: host, port: port) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private static func accepts(host: NWEndpoint.Host, port: UInt16) async -> Bool {
        let connection = NWConnection(host: host, port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer {
            connection.cancel()
        }
        return await withCheckedContinuation { continuation in
            let reply = Mutex<CheckedContinuation<Bool, Never>?>(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    reply.withLock { $0.take() }?.resume(returning: true)
                case .waiting, .failed:
                    reply.withLock { $0.take() }?.resume(returning: false)
                default:
                    break
                }
            }
            connection.start(queue: .main)
        }
    }

    @Test
    func servesRequestsOverWebSocket() async throws {
        let (server, port) = try await Self.makeRunningServer()
        defer {
            server.stop()
        }

        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        try await task.send(.string(#"{"jsonrpc":"2.0","id":1,"method":"app.getInfo","params":{}}"#))
        let message = try await task.receive()
        task.cancel(with: .goingAway, reason: nil)

        guard case .string(let response) = message else {
            Issue.record("Unexpected message: \(message)")
            return
        }
        #expect(response.contains(#""apiVersion":"\#(APISpecification.apiVersion)""#))
    }

#if FEATURE_3
    @Test
    func importUploadTravelsOverBinaryFrames() async throws {
        let (server, port) = try await Self.makeRunningServer()
        defer {
            server.stop()
        }

        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        defer {
            task.cancel(with: .goingAway, reason: nil)
        }

        try await task.send(.string(#"{"jsonrpc":"2.0","id":1,"method":"avatar.import.begin","params":{"filename":"upload.vrm"}}"#))
        guard case .string(let beginResponse) = try await task.receive(),
              let importId = beginResponse.split(separator: "\"").last(where: { UUID(uuidString: String($0)) != nil })
        else {
            Issue.record("Unexpected begin response")
            return
        }

        // Not a VRM, so committing must fail with invalid_vrm after the upload arrives
        try await task.send(.data(Data("\(importId)".utf8) + Data("not a vrm".utf8)))
        try await task.send(.string(#"{"jsonrpc":"2.0","id":2,"method":"avatar.import.commit","params":{"importId":"\#(importId)"}}"#))
        guard case .string(let commitResponse) = try await task.receive() else {
            Issue.record("Unexpected commit response")
            return
        }
        #expect(commitResponse.contains(#""code":1006"#))
        #expect(commitResponse.contains("invalid_vrm"))
    }
#endif

    @Test
    func rejectsHandshakesWithOriginHeader() async throws {
        let (server, port) = try await Self.makeRunningServer()
        defer {
            server.stop()
        }

        let response = try await Self.handshake(host: "127.0.0.1", port: port, headers: ["Origin: https://example.com"])
        #expect(response.hasPrefix("HTTP/1.1 400"))
    }

    /// ::1 stands in for another device: only the loopback listener binds 127.0.0.1
    @Test
    func networkClientsNeedTheToken() async throws {
        let (server, port) = try await Self.makeRunningServer(networkAccess: .enabled(token: "secret"))
        defer {
            server.stop()
        }

        #expect(try await Self.handshake(host: "::1", port: port).hasPrefix("HTTP/1.1 400"))
        #expect(try await Self.handshake(host: "::1", port: port, headers: ["Authorization: Bearer wrong!"]).hasPrefix("HTTP/1.1 400"))
        #expect(try await Self.handshake(host: "::1", port: port, headers: ["Authorization: Bearer secret"]).hasPrefix("HTTP/1.1 101"))
        #expect(try await Self.handshake(host: "127.0.0.1", port: port).hasPrefix("HTTP/1.1 101"))
    }

    @Test
    func networkClientsConnectWithoutTokenWhenNotRequired() async throws {
        let (server, port) = try await Self.makeRunningServer(networkAccess: .enabled(token: nil))
        defer {
            server.stop()
        }

        #expect(try await Self.handshake(host: "::1", port: port).hasPrefix("HTTP/1.1 101"))
        #expect(try await Self.handshake(host: "::1", port: port, headers: ["Origin: https://example.com"]).hasPrefix("HTTP/1.1 400"))
    }

    @Test
    func restartingRebindsBothListeners() async throws {
        let (server, port) = try await Self.makeRunningServer(networkAccess: .enabled(token: "old"))
        defer {
            server.stop()
        }
        let client = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        client.resume()
        defer {
            client.cancel(with: .goingAway, reason: nil)
        }
        try await client.send(.string(#"{"jsonrpc":"2.0","id":1,"method":"app.getInfo","params":{}}"#))
        _ = try await client.receive()

        try await server.restart(port: port, networkAccess: .enabled(token: "new"))
        try await Self.waitUntilAccepting(port: port, networkAccess: .enabled(token: "new"))
        #expect(server.isRunning)

        #expect(try await Self.handshake(host: "127.0.0.1", port: port).hasPrefix("HTTP/1.1 101"))
        #expect(try await Self.handshake(host: "::1", port: port, headers: ["Authorization: Bearer old"]).hasPrefix("HTTP/1.1 400"))
        #expect(try await Self.handshake(host: "::1", port: port, headers: ["Authorization: Bearer new"]).hasPrefix("HTTP/1.1 101"))
    }

    @Test
    func overlappingRestartsKeepTheLastSettings() async throws {
        let (server, port) = try await Self.makeRunningServer(networkAccess: .enabled(token: "first"))
        defer {
            server.stop()
        }

        // Child tasks could start in either order
        let restarts = ["second", "third"].map { server.scheduleRestart(port: port, networkAccess: .enabled(token: $0)) }
        for restart in restarts {
            try await restart.value
        }
        try await Self.waitUntilAccepting(port: port, networkAccess: .enabled(token: "third"))

        #expect(try await Self.handshake(host: "127.0.0.1", port: port).hasPrefix("HTTP/1.1 101"))
        #expect(try await Self.handshake(host: "::1", port: port, headers: ["Authorization: Bearer third"]).hasPrefix("HTTP/1.1 101"))
    }

    @Test
    func stoppingDuringRestartKeepsTheServerStopped() async throws {
        let (server, port) = try await Self.makeRunningServer(networkAccess: .enabled(token: "token"))

        let restart = server.scheduleRestart(port: port, networkAccess: .enabled(token: "token"))
        server.stop()
        try await restart.value

        #expect(!server.isRunning)
        let response = try? await Self.handshake(host: "127.0.0.1", port: port)
        #expect(response?.hasPrefix("HTTP/1.1 101") != true)
    }

    /// The rejection is an HTTP 400 on the raw socket, so read the status line instead of
    /// waiting for a WebSocket client to give up
    private static func handshake(host: NWEndpoint.Host, port: UInt16, headers: [String] = []) async throws -> String {
        let lines = [
            "GET / HTTP/1.1",
            "Host: localhost",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
            "Sec-WebSocket-Version: 13",
        ] + headers
        let request = (lines + ["", ""]).joined(separator: "\r\n")
        return try await exchange(Data(request.utf8), host: host, port: port)
    }

    /// Sends `request` over a plain TCP connection and returns the first bytes the server answers with
    private static func exchange(_ request: Data, host: NWEndpoint.Host, port: UInt16) async throws -> String {
        let connection = NWConnection(host: host, port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer {
            connection.cancel()
        }
        return try await withCheckedThrowingContinuation { continuation in
            let reply = Mutex<CheckedContinuation<String, any Error>?>(continuation)
            let finish: @Sendable (Result<String, any Error>) -> Void = { result in
                reply.withLock { $0.take() }?.resume(with: result)
            }
            // A refused connection waits for the network to change instead of failing, and never completes the send
            connection.stateUpdateHandler = { state in
                switch state {
                case .waiting(let error), .failed(let error):
                    finish(.failure(error))
                default:
                    break
                }
            }
            connection.start(queue: .main)
            connection.send(content: request, completion: .contentProcessed { error in
                if let error {
                    finish(.failure(error))
                    return
                }
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                    finish(error.map { .failure($0) } ?? .success(String(decoding: data ?? Data(), as: UTF8.self)))
                }
            })
        }
    }
}
