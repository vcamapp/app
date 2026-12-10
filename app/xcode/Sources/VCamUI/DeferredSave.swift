import Foundation

/// Runs `save` once, a while after it was asked for, so that a run of changes reaches the disk as one write
@MainActor
final class DeferredSave {
    private let delay: Duration
    private let save: @MainActor () -> Void
    private var deadline: ContinuousClock.Instant?
    private var task: Task<Void, Never>?

    init(delay: Duration, save: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.save = save
    }

    /// - Parameter postponing: For a change that comes on every frame, as during a drag: the save waits for those
    ///   changes to stop instead of writing in the middle of them
    func schedule(postponing: Bool = false) {
        if postponing || deadline == nil {
            deadline = .now + delay
        }
        guard task == nil else { return }
        task = Task { [weak self] in
            while let deadline = self?.deadline, deadline > .now {
                try? await Task.sleep(until: deadline)
                guard !Task.isCancelled else { return }
            }
            guard !Task.isCancelled else { return }
            self?.runSave()
        }
    }

    /// For when what was waiting has been written another way
    func cancel() {
        task?.cancel()
        task = nil
        deadline = nil
    }

    private func runSave() {
        task = nil
        deadline = nil
        save()
    }
}
