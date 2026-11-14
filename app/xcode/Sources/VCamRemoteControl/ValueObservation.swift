import Observation

/// Reports the changes of an observed value, each with the value before it, until it is
/// cancelled or released. Changes made before the main actor gets to run arrive as one.
@MainActor
final class ValueObservation {
    private var isCancelled = false

    init<Value: Sendable>(
        of value: @escaping @MainActor () -> Value,
        onChange: @escaping @MainActor (_ previous: Value, _ current: Value) -> Void
    ) {
        observe(value, previous: value(), onChange: onChange)
    }

    func cancel() {
        isCancelled = true
    }

    /// Observation tracking fires once, so each change arms it again
    private func observe<Value: Sendable>(
        _ value: @escaping @MainActor () -> Value,
        previous: Value,
        onChange: @escaping @MainActor (Value, Value) -> Void
    ) {
        withObservationTracking {
            _ = value()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isCancelled else { return }
                let current = value()
                onChange(previous, current)
                self.observe(value, previous: current, onChange: onChange)
            }
        }
    }
}
