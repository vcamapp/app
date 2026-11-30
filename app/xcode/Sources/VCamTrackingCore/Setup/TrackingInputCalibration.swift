#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// How each input is fitted to the person and the camera in each mode: the input range and the smoothing of the app's
/// default row that reads the input. The rows an avatar carries keep none of their own and work with these
public struct TrackingInputCalibration: Sendable, Equatable {
    /// By mode and input key. An input without settings reads as the default of the mode
    private var adjustments: [TrackingMode: [String: TrackingMapping.Adjustment]] = [:]

    public init() {}

    /// Takes the settings of the app's rows of `mode`. Only a default row that still reads the input it was made for
    /// fits it, as another row may read it for a purpose of its own
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        var adjustments: [String: TrackingMapping.Adjustment] = [:]
        for row in rows {
            guard let id = row.defaultID, let key = row.inputKey(for: mode),
                  TrackingMappingEntry.defaultMappingDefinition(for: key, mode: mode)?.id == id,
                  let adjustment = row.adjustment(for: mode), adjustments[key] == nil else { continue }
            adjustments[key] = adjustment
        }
        self.adjustments[mode] = adjustments.isEmpty ? nil : adjustments
    }

    func adjustment(forInputKey key: String, mode: TrackingMode) -> TrackingMapping.Adjustment? {
        adjustments[mode]?[key]
    }
}
