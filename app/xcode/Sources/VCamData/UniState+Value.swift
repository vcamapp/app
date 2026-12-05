//
//  UniState+Value.swift
//
//
//  Created by tattn on 2025/12/07.
//

import Foundation
import struct SwiftUI.Color
import AppKit
import VCamBridge

@propertyWrapper
public struct UniStateValue<Value> {
    public typealias ValueKeyPath = ReferenceWritableKeyPath<UniState, Value>
    public typealias SelfKeyPath = ReferenceWritableKeyPath<UniState, Self>

    private let keyPath: ValueKeyPath
    private let onSet: (@MainActor (UniState, Value) -> Void)?

    @MainActor
    public static subscript(
        _enclosingInstance instance: UniState,
        wrapped wrappedKeyPath: ValueKeyPath,
        storage storageKeyPath: SelfKeyPath
    ) -> Value {
        get {
            let keyPath = instance[keyPath: storageKeyPath].keyPath
            return instance[keyPath: keyPath]
        }
        set {
            let wrapper = instance[keyPath: storageKeyPath]
            instance[keyPath: wrapper.keyPath] = newValue
            wrapper.onSet?(instance, newValue)
        }
    }

    public var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    init(_ keyPath: ValueKeyPath, onSet: (@MainActor (UniState, Value) -> Void)? = nil) {
        self.keyPath = keyPath
        self.onSet = onSet
    }
}

// MARK: - Convenience Initializers

extension UniStateValue {
    /// Sends the value on to the avatar as `setting`, after storing it under `persist` if given
    init(_ keyPath: ValueKeyPath, persist: (@Sendable (Value) -> Void)? = nil, setting: @escaping @Sendable (Value) -> AvatarSetting) {
        self.init(keyPath) { @MainActor _, newValue in
            persist?(newValue)
            AvatarBackends.current.apply(setting(newValue))
        }
    }
}

extension UniStateValue where Value == Bool {
    init(_ keyPath: ValueKeyPath, persist key: UserDefaults.Key<Bool>, setting: @escaping @Sendable (Bool) -> AvatarSetting) {
        self.init(keyPath, persist: { UserDefaults.standard.set($0, for: key) }, setting: setting)
    }

    /// Stored as 0 or 1 for the settings saved before they were switches
    init(_ keyPath: ValueKeyPath, persistAsInt key: UserDefaults.Key<Int>, setting: @escaping @Sendable (Bool) -> AvatarSetting) {
        self.init(keyPath, persist: { UserDefaults.standard.set($0 ? 1 : 0, for: key) }, setting: setting)
    }
}

extension UniStateValue where Value == CGFloat {
    init(_ keyPath: ValueKeyPath, persist key: UserDefaults.Key<Double>, setting: @escaping @Sendable (Float) -> AvatarSetting) {
        self.init(keyPath, persist: { UserDefaults.standard.set(Double($0), for: key) }, setting: { setting(Float($0)) })
    }

    init(_ keyPath: ValueKeyPath, setting: @escaping @Sendable (Float) -> AvatarSetting) {
        self.init(keyPath, persist: nil, setting: { setting(Float($0)) })
    }
}

extension UniStateValue where Value == Int32 {
    init(_ keyPath: ValueKeyPath, persist key: UserDefaults.Key<Int>, setting: @escaping @Sendable (Int32) -> AvatarSetting) {
        self.init(keyPath, persist: { UserDefaults.standard.set(Int($0), for: key) }, setting: setting)
    }
}

extension UniStateValue where Value == Color {
    init(_ keyPath: ValueKeyPath, persist key: UserDefaults.Key<String>) {
        self.init(keyPath) { @MainActor _, newValue in
            if let hex = newValue.hexRGBAString {
                UserDefaults.standard.set(hex, for: key)
            }
        }
    }

    init(_ keyPath: ValueKeyPath, setting: @escaping @Sendable (SIMD4<Float>) -> AvatarSetting) {
        self.init(keyPath, persist: nil, setting: { setting($0.sRGBComponents) })
    }
}

extension Color {
    init?(hexRGBA: String) {
        var hexSanitized = hexRGBA.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hexSanitized.hasPrefix("#") {
            hexSanitized.removeFirst()
        }
        guard hexSanitized.count == 8 else { return nil }
        var rgbaValue: UInt64 = 0
        guard Scanner(string: hexSanitized).scanHexInt64(&rgbaValue) else { return nil }
        let r = CGFloat((rgbaValue & 0xFF000000) >> 24) / 255.0
        let g = CGFloat((rgbaValue & 0x00FF0000) >> 16) / 255.0
        let b = CGFloat((rgbaValue & 0x0000FF00) >> 8) / 255.0
        let a = CGFloat(rgbaValue & 0x000000FF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    var sRGBComponents: SIMD4<Float> {
        let color = DisplayParameter.Color(from: self)
        return SIMD4(color.r, color.g, color.b, color.a)
    }

    var hexRGBAString: String? {
        guard let nsColor = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        // Rounded so that a color read from its hex string writes back the same string
        func component(_ value: CGFloat) -> Int { Int((value * 255).rounded()) }
        let r = component(nsColor.redComponent)
        let g = component(nsColor.greenComponent)
        let b = component(nsColor.blueComponent)
        let a = component(nsColor.alphaComponent)
        return String(format: "%02X%02X%02X%02X", r, g, b, a)
    }
}
