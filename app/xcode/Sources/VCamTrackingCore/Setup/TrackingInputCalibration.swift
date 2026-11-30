#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// How each input is fitted to the person and the camera in each mode: the input range and the smoothing of the app's
/// default row that reads the input. The rows an avatar carries keep none of their own and work with these
public struct TrackingInputCalibration: Sendable, Equatable {
    /// By mode and input key. An input without settings reads as the default of the mode
    private var settings: [TrackingMode: [String: TrackingMapping.InputSettings]] = [:]

    public init() {}

    /// Takes the settings of the app's rows of `mode`. Only a default row that still reads the input it was made for
    /// fits it, as another row may read it for a purpose of its own
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        var settings: [String: TrackingMapping.InputSettings] = [:]
        for row in rows {
            guard let id = row.defaultID, let key = row.inputKey(for: mode),
                  TrackingMappingEntry.defaultMappingDefinition(for: key, mode: mode)?.id == id,
                  !row.inputSettings.isEmpty, settings[key] == nil else { continue }
            settings[key] = row.inputSettings
        }
        self.settings[mode] = settings.isEmpty ? nil : settings
    }

    func settings(forInputKey key: String, mode: TrackingMode) -> TrackingMapping.InputSettings? {
        settings[mode]?[key]
    }
}
