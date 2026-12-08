import VCamLogger

/// Restarts a receiver's listener after it ends. A failed start leaves no listener or watchdog to trigger another
/// restart, and a listener the system refuses ends right after it starts, so both wait before the next attempt
/// instead of restarting in a busy loop
@MainActor
final class ListenerRestartRetry {
    private static let delay = Duration.seconds(1)

    private var task: Task<Void, Never>?
    private var lastStartedAt: ContinuousClock.Instant?

    func start(_ start: @escaping @MainActor () throws -> Void, orRetry restart: @escaping @MainActor () -> Void) {
        cancel()
        guard let lastStartedAt, ContinuousClock.now - lastStartedAt < Self.delay else {
            attempt(start, orRetry: restart)
            return
        }
        task = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            guard !Task.isCancelled, let self else { return }
            attempt(start, orRetry: restart)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func attempt(_ start: @MainActor () throws -> Void, orRetry restart: @escaping @MainActor () -> Void) {
        lastStartedAt = .now
        do {
            try start()
        } catch {
            Logger.log("Restart failed: \(error.localizedDescription)")
            task = Task {
                try? await Task.sleep(for: Self.delay)
                guard !Task.isCancelled else { return }
                restart()
            }
        }
    }
}
