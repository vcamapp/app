import Combine
import Foundation

public extension UserDefaults {
    /// Publishes the value now, then again each time the key is written
    func publisher<Value: UserDefaultsValue>(for key: Key<Value>) -> KeyPublisher<Value> {
        KeyPublisher(userDefaults: self, key: key)
    }

    struct KeyPublisher<Value: UserDefaultsValue>: Publisher {
        public typealias Output = Value
        public typealias Failure = Never

        let userDefaults: UserDefaults
        let key: Key<Value>

        public func receive<S: Subscriber<Value, Never>>(subscriber: S) {
            subscriber.receive(subscription: KeySubscription(userDefaults: userDefaults, key: key, subscriber: subscriber))
        }
    }
}

/// Values are delivered on the thread that writes the key, as key-value observing does
private final class KeySubscription<Value: UserDefaultsValue, S: Subscriber<Value, Never>>: NSObject, Subscription {
    private enum State {
        case waiting
        case observing
        case cancelled
    }

    private let userDefaults: UserDefaults
    private let key: UserDefaults.Key<Value>
    private let lock = NSLock()
    private var state = State.waiting
    private var subscriber: S?

    init(userDefaults: UserDefaults, key: UserDefaults.Key<Value>, subscriber: S) {
        self.userDefaults = userDefaults
        self.key = key
        self.subscriber = subscriber
    }

    func request(_ demand: Subscribers.Demand) {
        let starts = lock.withLock {
            guard state == .waiting, demand > .none else { return false }
            state = .observing
            return true
        }
        guard starts else { return }
        userDefaults.addObserver(self, forKeyPath: key.rawValue, options: [.initial, .new], context: nil)
    }

    func cancel() {
        let wasObserving = lock.withLock {
            defer {
                state = .cancelled
                subscriber = nil
            }
            return state == .observing
        }
        if wasObserving {
            userDefaults.removeObserver(self, forKeyPath: key.rawValue)
        }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard let subscriber = lock.withLock({ subscriber }) else { return }
        _ = subscriber.receive(userDefaults.value(for: key))
    }
}
