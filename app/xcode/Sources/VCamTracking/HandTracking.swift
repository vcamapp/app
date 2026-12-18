import VCamData
import VCamEntity
import Combine
import Foundation
import Synchronization
import VCamTrackingCore

public final class HandTracking {
    private var cancellables: Set<AnyCancellable> = []

    private struct State: Sendable {
        var configuration = FingerTrackingConfiguration(open: 0, close: 0, isFingerEnabled: AppVariant.current.tracksBody)
        var configurationChangeHandler: (@Sendable () -> Void)?
    }

    private let stateStorage = Mutex(State())

    public var configuration: FingerTrackingConfiguration {
        stateStorage.withLock { $0.configuration }
    }

    func setConfigurationChangeHandler(_ handler: (@Sendable () -> Void)?) {
        stateStorage.withLock {
            $0.configurationChangeHandler = handler
        }
    }

    public init() {
        UserDefaults.standard.publisher(for: .fingerTrackingOpenIntensity)
            .sink { [weak self] value in self?.updateConfiguration { $0.open = Float(value) } }
            .store(in: &cancellables)
        UserDefaults.standard.publisher(for: .fingerTrackingCloseIntensity)
            .sink { [weak self] value in self?.updateConfiguration { $0.close = Float(value) } }
            .store(in: &cancellables)
#if FEATURE_3
        UserDefaults.standard.publisher(for: .trackingMethodFinger)
            .sink { [weak self] method in
                self?.updateConfiguration { $0.isFingerEnabled = method != .disabled }
            }
            .store(in: &cancellables)
#endif
    }

    private func updateConfiguration(_ update: (inout FingerTrackingConfiguration) -> Void) {
        let handler = stateStorage.withLock { state -> (@Sendable () -> Void)? in
            let previous = state.configuration
            update(&state.configuration)
            guard previous != state.configuration else { return nil }
            return state.configurationChangeHandler
        }
        handler?()
    }
}
