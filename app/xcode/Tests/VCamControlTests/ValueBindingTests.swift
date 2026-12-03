import Testing
import CoreGraphics
import VCamBridge
import struct SwiftUI.Binding
import struct SwiftUI.Color

@MainActor
@Suite
struct ValueBindingTests {
    private enum TestType: Int32, Sendable {
        case value
    }

    @MainActor
    private class ValueStore<T: ValueBindingDefaultValue & Sendable> {
        var store: T
        let binding = ValueBinding<T, TestType>()

        @Binding var value: T

        init(_ store: T) {
            self.store = store
            _value = binding.binding(.value)
            binding.getValue = { _ in self.store }
            binding.setValue = { _, value in self.store = value }
        }
    }

    @Test
    func int32() {
        let store = ValueStore(123 as Int32)
        #expect(store.value == 123)

        store.value = 321
        #expect(store.value == 321)
        #expect(store.value == store.store)
    }

    @Test
    func void() {
        let binding = ValueBinding<Void, TestType>()
        let trigger = binding.trigger(.value)

        var getCalled = false
        var setCalled = false

        binding.getValue = { _ in getCalled = true }
        binding.setValue = { _, _ in setCalled = true }

        trigger()
        #expect(getCalled == true)
        #expect(setCalled == false)
    }

    @Test
    func color() {
        let binding = ValueBinding<UnsafeMutableRawPointer, TestType>()

        let value = binding.binding(.value, type: Color.self)

        let initialColor = Color(.sRGB, red: 0, green: 1, blue: 0, opacity: 1)
        let updatedColor = Color(.sRGB, red: 1, green: 0, blue: 1, opacity: 0)
        // The receiver copies the value out, as the pointer it is handed is valid only during the call
        let storage = UnsafeMutablePointer<Color.Bridge>.allocate(capacity: 1)
        storage.initialize(to: initialColor.bridged)
        defer { storage.deallocate() }

        binding.getValue = { _ in UnsafeMutableRawPointer(storage) }
        binding.setValue = { _, newValue in
            storage.pointee = newValue.load(as: Color.Bridge.self)
        }

        #expect(value.wrappedValue == initialColor)

        value.wrappedValue = updatedColor
        #expect(value.wrappedValue == updatedColor)
        #expect(value.wrappedValue == Color.get(UnsafeMutableRawPointer(storage)))
    }

    @Test
    func array() {
        let binding = ValueBinding<UnsafeMutableRawPointer, TestType>()

        let value = binding.binding(.value, size: 3, type: [Int32].self)

        var store: [Int32] = [1, 2, 3]

        binding.getValue = { _ in
            store.withContiguousStorageIfAvailable { buffer in
                UnsafeMutableRawPointer(mutating: buffer.baseAddress!)
            }!
        }
        binding.setValue = { _, newValue in
            store = [Int32].get(newValue, size: store.count)
        }

        #expect(value.wrappedValue == [1, 2, 3])

        value.wrappedValue = [2, 1, 0]
        #expect(value.wrappedValue == [2, 1, 0])
        #expect(value.wrappedValue == store)
    }
}
