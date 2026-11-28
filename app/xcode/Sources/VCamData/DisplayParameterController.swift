#if FEATURE_3

import Foundation
import Observation
import struct SwiftUI.Color
import VCamBridge

@MainActor
@Observable
public final class DisplayParameterController {
    private unowned let state: UniState
    @ObservationIgnored
    private var storedParameterId = UserDefaults.standard.value(for: .displayParameterId)

    init(state: UniState) {
        self.state = state
    }

    public var selectedParameterId: String {
        get {
            DisplayParameterPresets.shared.currentParameterId ?? ""
        }
        set {
            let selectedId = newValue.isEmpty ? nil : newValue
            storeParameterId(selectedId)

            guard state.usePostEffect else { return }
            if selectedId != DisplayParameterPresets.shared.currentParameterId {
                DisplayParameterPresets.shared.currentParameterId = selectedId
                applyCurrentParameter()
            }
        }
    }

    public var currentParameterName: String {
        get { DisplayParameterPresets.shared.currentParameter?.name ?? "" }
        set {
            guard DisplayParameterPresets.shared.currentParameter?.name != newValue else { return }
            DisplayParameterPresets.shared.updateCurrentParameterName(newValue)
        }
    }

    func syncState(applyToEngine: Bool = true) {
        if state.usePostEffect {
            let resolvedId = resolveStoredParameterId()
            DisplayParameterPresets.shared.currentParameterId = resolvedId
            storeParameterId(resolvedId)
        } else {
            DisplayParameterPresets.shared.currentParameterId = nil
        }

        if applyToEngine {
            applyCurrentParameter()
        }
    }

    func applyCurrentParameter() {
        apply(DisplayParameterPresets.shared.currentParameter?.value ?? DisplayParameter.Value())
    }

    public func saveCurrentParameter() {
        var value = DisplayParameter.Value()
        for field in Self.fields {
            switch field {
            case let .float(stored, live):
                value[keyPath: stored] = Float(state[keyPath: live])
            case let .color(stored, live):
                value[keyPath: stored] = DisplayParameter.Color(from: state[keyPath: live])
            case .lensFlare:
                value.bloomLensFlare = Int(state.lensFlare)
            }
        }
        DisplayParameterPresets.shared.saveCurrentParameterValue(value)
    }

    public func addParameter() {
        guard let newParam = DisplayParameterPresets.shared.addParameter() else { return }
        storeParameterId(newParam.id)

        if state.usePostEffect {
            DisplayParameterPresets.shared.currentParameterId = newParam.id
            applyCurrentParameter()
        } else {
            DisplayParameterPresets.shared.currentParameterId = nil
        }
    }

    public func deleteCurrentParameter() {
        DisplayParameterPresets.shared.deleteCurrentParameter()
        storeParameterId(DisplayParameterPresets.shared.currentParameterId)

        if state.usePostEffect {
            applyCurrentParameter()
        } else {
            DisplayParameterPresets.shared.currentParameterId = nil
        }
    }

    private func storeParameterId(_ id: String?) {
        guard id != storedParameterId else { return }
        storedParameterId = id
        UserDefaults.standard.set(id, for: .displayParameterId)
    }

    private func resolveStoredParameterId() -> String? {
        if let storedParameterId,
           DisplayParameterPresets.shared.parameters.contains(where: { $0.id == storedParameterId }) {
            return storedParameterId
        }
        return DisplayParameterPresets.shared.parameters.first?.id
    }

    private func apply(_ value: DisplayParameter.Value) {
        for field in Self.fields {
            switch field {
            case let .float(stored, live):
                state[keyPath: live] = CGFloat(value[keyPath: stored])
            case let .color(stored, live):
                state[keyPath: live] = value[keyPath: stored].swiftUIColor
            case .lensFlare:
                state.lensFlare = Int32(value.bloomLensFlare)
            }
        }
    }

    private enum Field {
        case float(WritableKeyPath<DisplayParameter.Value, Float>, ReferenceWritableKeyPath<UniState, CGFloat>)
        case color(WritableKeyPath<DisplayParameter.Value, DisplayParameter.Color>, ReferenceWritableKeyPath<UniState, Color>)
        case lensFlare
    }

    /// Each stored value with the live one it is saved from and applied to, in the order they are applied
    private static let fields: [Field] = [
        .float(\.light, \.light),
        .color(\.environmentLightColor, \.environmentLightColor),
        .float(\.postExposure, \.postExposure),
        .color(\.colorFilter, \.colorFilter),
        .float(\.saturation, \.saturation),
        .float(\.hueShift, \.hueShift),
        .float(\.contrast, \.contrast),
        .float(\.whiteBalanceTemperature, \.whiteBalanceTemperature),
        .float(\.whiteBalanceTint, \.whiteBalanceTint),
        .float(\.bloomIntensity, \.bloomIntensity),
        .float(\.bloomThreshold, \.bloomThreshold),
        .float(\.bloomSoftKnee, \.bloomSoftKnee),
        .float(\.bloomDiffusion, \.bloomDiffusion),
        .float(\.bloomAnamorphicRatio, \.bloomAnamorphicRatio),
        .color(\.bloomColor, \.bloomColor),
        .lensFlare,
        .float(\.bloomLensFlareIntensity, \.bloomLensFlareIntensity),
        .float(\.vignetteIntensity, \.vignetteIntensity),
        .color(\.vignetteColor, \.vignetteColor),
        .float(\.vignetteSmoothness, \.vignetteSmoothness),
        .float(\.vignetteRoundness, \.vignetteRoundness),
    ]
}

#endif
