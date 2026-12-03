#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// A mapping from a tracking input to an output, in the form it is saved. The app keeps its own as the changes from
/// the default mappings (``TrackingMappingChanges``), and an avatar can carry the ones to the outputs only it has
public struct TrackingMapping: SetupObject, Sendable, Equatable, Identifiable {
    /// Tells the rows apart, such as in the mapping editor and when the avatar's rows are edited. A default row is
    /// pointed at by ``defaultID`` and does not save it
    public private(set) var id = UUID()
    /// The default row this row is, which the row keeps following when a later version changes the default's input
    /// or output. Only the app's rows have one
    public private(set) var defaultID: String?
    public var source = Source.tracking("")
    /// The input range and the smoothing chosen for the source, which only a row of one mode has. Each item not chosen
    /// is the default of the mode, as the detector decides what the range and the smoothing should be
    private(set) var inputSettings = InputSettings()
    /// The items of the source that a newer version added, written back as they were
    private var sourceExtras: [String: SetupJSON] = [:]
    public var output = Output()
    public var isEnabled = true
    /// The only mode the mapping applies in. Without one, it applies in each mode that has its input
    private var modeName: String?
    /// Slider ends widened in the editor. They are not saved, as they otherwise follow from the keys and the ranges
    private var inputBounds: ClosedRange<Float>?
    private var outputBounds: ClosedRange<Float>?
    public var extras: [String: SetupJSON] = [:]

    static let modeKey = "mode"

    public static var fields: [SetupField<TrackingMapping>] {
        [.init("id", \.savedID), .init("source", \.savedSource), .init("output", \.savedOutput),
         .init(modeKey, \.modeName), .init("isEnabled", \.savedIsEnabled)]
    }

    /// A row read without one keeps the one it was given, and writes it from then on
    private var savedID: UUID? {
        get { defaultID == nil ? id : nil }
        set { id = newValue ?? id }
    }

    /// A default row leaves out the input and the output while they are the default's, so that a later change to the
    /// default still reaches it. They are written with the ranges and the smoothing chosen for them, as a later version
    /// changing the default's input or output must not put those on another input or output
    private var savedSource: SavedSource? {
        get {
            if let defaultRow, source == defaultRow.source, inputSettings.isEmpty, sourceExtras.isEmpty {
                return nil
            }
            return SavedSource(source: source, settings: inputSettings, extras: sourceExtras)
        }
        set {
            source = newValue?.source ?? .tracking("")
            inputSettings = newValue?.settings ?? InputSettings()
            sourceExtras = newValue?.extras ?? [:]
        }
    }

    private var savedOutput: Output? {
        get {
            var saved = output
            if let defaultRow, output.destination == defaultRow.output.destination, !output.hasRange {
                saved.destination = nil
            }
            return saved.isEmpty ? nil : saved
        }
        set { output = newValue ?? Output() }
    }

    private var savedIsEnabled: Bool? {
        get { isEnabled ? nil : false }
        set { isEnabled = newValue ?? true }
    }

    public init() {}

    public init(input name: String, output destination: Output.Destination, mode: TrackingMode? = nil) {
        source = .tracking(name)
        output.destination = destination
        modeName = mode?.setupKey
    }

    public init(inputKey: String, outputKey: String, mode: TrackingMode) {
        self.init(input: InputName.name(for: inputKey, mode: mode), output: .init(key: outputKey), mode: mode)
    }

    /// Each default row is named by the ID of its definition
    public static func defaultMappings(for mode: TrackingMode) -> [TrackingMapping] {
        TrackingMappingEntry.defaultMappingDefinitions(for: mode).map { defaultMapping(of: $0, in: mode) }
    }

    private static func defaultMapping(of definition: TrackingMappingEntry.DefaultMappingDefinition, in mode: TrackingMode) -> TrackingMapping {
        var mapping = TrackingMapping(inputKey: definition.key, outputKey: definition.outputKey.key, mode: mode)
        mapping.defaultID = definition.id
        return mapping
    }

    /// The default row this row is, as this version has it
    private var defaultRow: TrackingMapping? {
        guard let defaultID, let mode,
              let definition = TrackingMappingEntry.defaultMappingDefinitions(for: mode).first(where: { $0.id == defaultID }) else { return nil }
        return Self.defaultMapping(of: definition, in: mode)
    }

    /// Makes the row read from a saved change into `defaultRow`, which the place of the change names, and fills in the
    /// input and the output's destination the change left out from it
    mutating func makeChange(of defaultRow: TrackingMapping, leavesOutSource: Bool) {
        defaultID = defaultRow.defaultID
        modeName = defaultRow.modeName
        if leavesOutSource {
            source = defaultRow.source
        }
        if output.hasNoDestination {
            output.destination = defaultRow.output.destination
        }
    }

    /// The same mapping as another row, which is not a default row
    public func duplicate() -> TrackingMapping {
        var mapping = self
        mapping.id = UUID()
        mapping.defaultID = nil
        return mapping
    }

    // MARK: - Mode

    /// The only mode the mapping applies in, or nil for every mode or for a mode this version does not know
    var mode: TrackingMode? {
        modeName.flatMap(TrackingMode.init(setupKey:))
    }

    public func applies(in mode: TrackingMode) -> Bool {
        modeName == nil || modeName == mode.setupKey
    }

    /// Limits the mapping to `mode`, or lets it apply in every mode with nil. A mapping of every mode is the avatar's,
    /// which is never a default row and works with the app's input settings (``calibrated(by:for:)``), so it keeps
    /// none of its own
    public mutating func restrict(to mode: TrackingMode?) {
        modeName = mode?.setupKey
        if mode == nil {
            defaultID = nil
            inputSettings = InputSettings()
        }
    }

    // MARK: - Input

    /// The name of the tracking input, or nil for another kind of input
    public var inputName: String? {
        if case .tracking(let name) = source { name } else { nil }
    }

    /// The input key in `mode`, or nil when the mapping does not apply in it
    public func inputKey(for mode: TrackingMode) -> String? {
        guard applies(in: mode) else { return nil }
        return inputName.flatMap { InputName.inputKey(for: $0, mode: mode) }
    }

    private typealias Definition = TrackingMappingEntry.DefaultMappingDefinition

    /// The default of the input in `mode`, or nil when the mapping does not apply in it
    private func definition(for mode: TrackingMode) -> Definition? {
        guard applies(in: mode) else { return nil }
        return inputName.flatMap { InputName.definition(for: $0, mode: mode) }
    }

    public func input(for mode: TrackingMode) -> TrackingMappingEntry.InputKey? {
        definition(for: mode).map(input)
    }

    private func input(_ definition: Definition) -> TrackingMappingEntry.InputKey {
        let rangeMin = inputSettings.rangeMin ?? definition.inputKey.rangeMin
        let rangeMax = inputSettings.rangeMax ?? definition.inputKey.rangeMax
        return .init(
            key: definition.key, bounds: inputBounds ?? Self.bounds(definition.bounds, containing: rangeMin, rangeMax),
            rangeMin: rangeMin, rangeMax: rangeMax)
    }

    public func filter(for mode: TrackingMode) -> TrackingFilter {
        definition(for: mode).map(filter) ?? .none
    }

    private func filter(_ definition: Definition) -> TrackingFilter {
        inputSettings.smoothing?.filter ?? definition.filter
    }

    /// The row as it works in `mode` with the input settings of `calibration` in place of its own, which an avatar's
    /// row works with. The avatar travels to other people and cameras, and fitting an input to the user then reaches
    /// its rows too
    public func calibrated(by calibration: TrackingInputCalibration, for mode: TrackingMode) -> TrackingMapping {
        var row = self
        row.inputSettings = inputKey(for: mode).flatMap { calibration.settings(forInputKey: $0, mode: mode) } ?? InputSettings()
        row.inputBounds = nil
        return row
    }

    /// Points the mapping at another input of `mode`. The input range goes back to the default of the new input, and a
    /// smoothing chosen stays
    public mutating func setInput(_ key: String, for mode: TrackingMode) {
        let name = InputName.name(for: key, mode: mode)
        guard source != .tracking(name) else { return }
        source = .tracking(name)
        inputBounds = nil
        inputSettings.resetRange()
    }

    /// Each value set here is the user's choice and is saved, even when it equals this version's default: a later
    /// version may have another default. Only ``resetToDefault()`` and choosing another input take it back
    /// Only a row of `mode` takes input settings, as a row of every mode is the avatar's
    public mutating func setInputRange(min: Float, max: Float, for mode: TrackingMode) {
        guard takesInputSettings(in: mode) else { return }
        (inputSettings.rangeMin, inputSettings.rangeMax) = (min, max)
    }

    public mutating func setFilter(_ filter: TrackingFilter, for mode: TrackingMode) {
        guard takesInputSettings(in: mode) else { return }
        inputSettings.setSmoothing(filter)
    }

    private func takesInputSettings(in mode: TrackingMode) -> Bool {
        self.mode == mode && definition(for: mode) != nil
    }

    // MARK: - Output

    public var outputKey: String? { output.destination?.key }

    public func output(for mode: TrackingMode) -> TrackingMappingEntry.OutputKey? {
        output(definition(for: mode))
    }

    private func output(_ definition: Definition?) -> TrackingMappingEntry.OutputKey? {
        guard let key = outputKey else { return nil }
        let range = outputRange(definition)
        return .init(
            key: key, bounds: outputBounds ?? Self.bounds(output.bounds, containing: range.min, range.max),
            rangeMin: range.min, rangeMax: range.max)
    }

    public func outputRange(for mode: TrackingMode) -> (min: Float, max: Float) {
        outputRange(definition(for: mode))
    }

    private func outputRange(_ definition: Definition?) -> (min: Float, max: Float) {
        let defaultRange = defaultOutputRange(definition)
        return (output.rangeMin ?? defaultRange.min, output.rangeMax ?? defaultRange.max)
    }

    /// A default row starts from the range of its definition, and any other row from the whole of its output
    private func defaultOutputRange(_ definition: Definition?) -> (min: Float, max: Float) {
        if let definition, definition.outputKey.key == outputKey {
            return (definition.outputKey.rangeMin, definition.outputKey.rangeMax)
        }
        let bounds = output.bounds
        return (bounds.lowerBound, bounds.upperBound)
    }

    /// Points the mapping at another output, with the default range of that output
    public mutating func setOutput(_ key: String) {
        output.destination = .init(key: key)
        output.rangeMin = nil
        output.rangeMax = nil
        outputBounds = nil
    }

    /// Renames the output and keeps the range, for a key that is being typed
    public mutating func renameOutput(_ key: String) {
        output.destination = .init(key: key)
    }

    /// Saved as the user's choice, as ``setInputRange(min:max:for:)``. Choosing another output takes it back
    public mutating func setOutputRange(min: Float, max: Float) {
        (output.rangeMin, output.rangeMax) = (min, max)
    }

    // MARK: - Editing both sides

    public func bounds(for side: TrackingMappingEntry.Side, mode: TrackingMode) -> ClosedRange<Float>? {
        switch side {
        case .input: input(for: mode)?.bounds
        case .output: output(for: mode)?.bounds
        }
    }

    /// Reverses the mapping direction by swapping the range of the given side
    public mutating func reverseDirection(_ side: TrackingMappingEntry.Side, for mode: TrackingMode) {
        switch side {
        case .input:
            guard let input = input(for: mode) else { return }
            setInputRange(min: input.rangeMax, max: input.rangeMin, for: mode)
        case .output:
            let range = outputRange(for: mode)
            setOutputRange(min: range.max, max: range.min)
        }
    }

    /// Applies new slider ends, keeping the current range inside them. The range is chosen only when it has to move
    public mutating func updateBounds(_ bounds: ClosedRange<Float>, for side: TrackingMappingEntry.Side, mode: TrackingMode) {
        switch side {
        case .input:
            guard let current = input(for: mode) else { return }
            var input = current
            input.updateBounds(bounds)
            if (input.rangeMin, input.rangeMax) != (current.rangeMin, current.rangeMax) {
                setInputRange(min: input.rangeMin, max: input.rangeMax, for: mode)
            }
            inputBounds = bounds
        case .output:
            guard let current = output(for: mode) else { return }
            var output = current
            output.updateBounds(bounds)
            if (output.rangeMin, output.rangeMax) != (current.rangeMin, current.rangeMax) {
                setOutputRange(min: output.rangeMin, max: output.rangeMax)
            }
            outputBounds = bounds
        }
    }

    /// Brings back the default range and smoothing of the input, and the default range of the output
    public mutating func resetToDefault() {
        inputSettings = InputSettings()
        output.rangeMin = nil
        output.rangeMax = nil
        inputBounds = nil
        outputBounds = nil
    }

    /// The tracking value of the mapping in `mode`, or nil when it does not apply in the mode or its output is unknown
    public func entry(for mode: TrackingMode) -> TrackingMappingEntry? {
        guard let definition = definition(for: mode), let output = output(definition) else { return nil }
        return .init(id: id, isEnabled: isEnabled, input: input(definition), outputKey: output, filter: filter(definition))
    }

    // MARK: - Changes from the defaults

    /// Whether the user changed anything of this default row, which is then saved
    var hasChanges: Bool {
        savedSource != nil || savedOutput != nil || !isEnabled || !extras.isEmpty
    }

    private static func bounds(_ bounds: ClosedRange<Float>, containing values: Float...) -> ClosedRange<Float> {
        min(bounds.lowerBound, values.min()!)...max(bounds.upperBound, values.max()!)
    }
}

public extension TrackingMapping {
    /// What moves the output
    enum Source: Sendable, Equatable {
        /// The name of the input, which does not depend on the mode (``InputName``)
        case tracking(String)
    }

    struct Output: SetupObject, Sendable, Equatable {
        /// Nil while a default row leaves its destination to the default
        private var type: String?
        private var id: String?
        private var name: String?
        /// Without a value, the default range of the row. The ends are chosen and written as a pair, so that a later
        /// default never meets one chosen end and reverses the range. One end read alone has the other at this
        /// version's default
        public fileprivate(set) var rangeMin: Float?
        public fileprivate(set) var rangeMax: Float?
        public var extras: [String: SetupJSON] = [:]

        public static var fields: [SetupField<Output>] {
            [.init("type", \.type), .init("id", \.id), .init("name", \.name),
             .init("rangeMin", \.rangeMin), .init("rangeMax", \.rangeMax)]
        }

        public init() {}

        var isEmpty: Bool { type == nil && !hasRange && extras.isEmpty }

        var hasRange: Bool { rangeMin != nil || rangeMax != nil }

        var hasNoDestination: Bool { type == nil }

        /// Nil without a destination, or for a kind of a newer version, which is written back as it was
        public var destination: Destination? {
            get {
                switch type {
                case "standard": name.map(Destination.standard)
                case "part": id.map(Destination.part)
                case "expression": name.map(Destination.expression)
                default: nil
                }
            }
            set {
                switch newValue {
                case .standard(let standard): (type, id, name) = ("standard", nil, standard)
                case .part(let part): (type, id, name) = ("part", part, nil)
                case .expression(let expression): (type, id, name) = ("expression", nil, expression)
                case nil: (type, id, name) = (nil, nil, nil)
                }
            }
        }

        public var partID: String? {
            if case .part(let id)? = destination { id } else { nil }
        }

        /// The slider ends, before the range widens them
        var bounds: ClosedRange<Float> {
            destination?.bounds ?? 0...1
        }

        public enum Destination: Sendable, Equatable {
            /// A channel the app poses the avatar with, named like the input of the same channel (``InputName``)
            case standard(String)
            /// A part of the avatar that the avatar's own settings move
            case part(String)
            case expression(String)

            private static let partKeyPrefix = "part:"

            public static func partKey(of id: String) -> String {
                partKeyPrefix + id
            }

            /// The destination of an output key. A part has a marked key, so that it never mixes with an expression of the same name
            public init(key: String) {
                if let name = InputName.standardName(ofOutputKey: key) {
                    self = .standard(name)
                } else if key.hasPrefix(Self.partKeyPrefix) {
                    self = .part(String(key.dropFirst(Self.partKeyPrefix.count)))
                } else {
                    self = .expression(key)
                }
            }

            /// The output key, or nil for a standard channel this version does not have
            public var key: String? {
                switch self {
                case .standard(let name): InputName.standardOutputKey(of: name)
                case .part(let id): Self.partKey(of: id)
                case .expression(let name): name
                }
            }

            /// The slider ends, before the range widens them
            var bounds: ClosedRange<Float> {
                switch self {
                case .standard:
                    let outputKey = key
                    return TrackingMappingEntry.DefaultMappingDefinition.allKeys.first { $0.key == outputKey }?.bounds ?? 0...1
                case .part, .expression:
                    return 0...1
                }
            }
        }
    }

    /// Inputs that both modes have are named apart from the modes. An input only one mode has keeps its key
    enum InputName {
        public static let blinkLeft = "blinkLeft"
        public static let blinkRight = "blinkRight"

        private typealias Definition = TrackingMappingEntry.DefaultMappingDefinition

        private static let shared: [(name: String, blendShape: String, perfectSync: String)] = [
            ("positionX", Definition.posX.key, Definition.posX.key),
            ("positionY", Definition.posY.key, Definition.posY.key),
            ("positionZ", Definition.posZ.key, Definition.posZ.key),
            ("headX", Definition.headX.key, Definition.headX.key),
            ("headY", Definition.headY.key, Definition.headY.key),
            ("headZ", Definition.headZ.key, Definition.headZ.key),
            ("eyeX", Definition.eyeX.key, Definition.iPhoneEyeX.key),
            ("eyeY", Definition.eyeY.key, Definition.iPhoneEyeY.key),
            (blinkLeft, Definition.blinkL.key, Definition.eyeBlinkLeft.key),
            (blinkRight, Definition.blinkR.key, Definition.eyeBlinkRight.key),
            ("mouthOpen", Definition.mouth.key, Definition.jawOpen.key),
        ]

        public static func name(for inputKey: String, mode: TrackingMode) -> String {
            shared.first { (mode == .blendShape ? $0.blendShape : $0.perfectSync) == inputKey }?.name ?? inputKey
        }

        /// The key of the input in `mode`, or nil when the mode lacks it
        public static func inputKey(for name: String, mode: TrackingMode) -> String? {
            guard let source = shared.first(where: { $0.name == name }) else {
                return TrackingMappingEntry.defaultMappingDefinition(for: name, mode: mode)?.key
            }
            return mode == .blendShape ? source.blendShape : source.perfectSync
        }

        /// The default of the input in `mode`, or nil when the mode lacks it
        static func definition(for name: String, mode: TrackingMode) -> TrackingMappingEntry.DefaultMappingDefinition? {
            let source = shared.first { $0.name == name }
            let key = source.map { mode == .blendShape ? $0.blendShape : $0.perfectSync } ?? name
            return TrackingMappingEntry.defaultMappingDefinition(for: key, mode: mode)
        }

        /// The standard outputs are the channels the standard mode takes as inputs
        static func standardName(ofOutputKey key: String) -> String? {
            shared.first { $0.blendShape == key }?.name
        }

        static func standardOutputKey(of name: String) -> String? {
            shared.first { $0.name == name }?.blendShape
        }
    }
}

extension TrackingMapping {
    /// The input range and the smoothing of a row. Each item left out reads as the default of the mode. The range is a
    /// pair, as the output range
    struct InputSettings: Sendable, Equatable {
        var rangeMin: Float?
        var rangeMax: Float?
        var smoothing: Smoothing?

        var isEmpty: Bool { rangeMin == nil && rangeMax == nil && smoothing == nil }

        mutating func resetRange() {
            rangeMin = nil
            rangeMax = nil
        }

        mutating func setSmoothing(_ filter: TrackingFilter) {
            smoothing = Smoothing(filter, replacing: smoothing)
        }
    }

    /// How the input is smoothed. A kind this version does not know cannot be read
    struct Smoothing: Codable, Sendable, Equatable {
        private var chosen: TrackingFilter
        /// The items of a newer version, kept while the kind stays
        private var extras: [String: SetupJSON]

        /// The values are the ones of the table's sliders, from 0 to 1, rather than the filter's own: how they become
        /// the filter's parameters is part of the format and stays the same
        private struct OneEuro: SetupObject {
            var smoothness: Float
            var response: Float
            var extras: [String: SetupJSON] = [:]
            static var fields: [SetupField<OneEuro>] { [.init("smoothness", \.smoothness), .init("response", \.response)] }

            init() {
                let parameters = TrackingFilter.defaultOneEuro.parameters
                (smoothness, response) = (parameters[0], parameters[1])
            }
        }

        private struct Empty: SetupObject {
            var extras: [String: SetupJSON] = [:]
            static var fields: [SetupField<Empty>] { [] }
        }

        init(_ filter: TrackingFilter, replacing previous: Smoothing? = nil) {
            chosen = filter
            extras = previous?.chosen.typeId == filter.typeId ? previous?.extras ?? [:] : [:]
        }

        init(from decoder: any Decoder) throws {
            switch SetupTyped.type(of: decoder) {
            case "none":
                (chosen, extras) = (.none, try Empty(from: decoder).extras)
            case "oneEuro":
                let oneEuro = try OneEuro(from: decoder)
                (chosen, extras) = (.oneEuro(minCutoff: oneEuro.smoothness, beta: oneEuro.response), oneEuro.extras)
            case let type:
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown smoothing \(type ?? "without a type")"))
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch chosen {
            case .none:
                var empty = Empty()
                empty.extras = extras
                try SetupTyped.encode(empty, type: "none", to: encoder)
            case .oneEuro(let minCutoff, let beta):
                var oneEuro = OneEuro()
                (oneEuro.smoothness, oneEuro.response, oneEuro.extras) = (minCutoff, beta, extras)
                try SetupTyped.encode(oneEuro, type: "oneEuro", to: encoder)
            }
        }

        /// The values may come from someone else's file, so they are kept to what the smoothing takes
        var filter: TrackingFilter {
            switch chosen {
            case .none: .none
            case .oneEuro(let minCutoff, let beta): .oneEuro(minCutoff: min(max(minCutoff, 0), 1), beta: min(max(beta, 0), 1))
            }
        }
    }

    /// The source as saved, with its input settings and the items a newer version added. A kind this version does not
    /// know cannot be read
    struct SavedSource: Codable, Sendable {
        var source: Source
        var settings: InputSettings
        var extras: [String: SetupJSON]

        private struct Tracking: SetupObject {
            var input = ""
            var rangeMin: Float?
            var rangeMax: Float?
            var smoothing: Smoothing?
            var extras: [String: SetupJSON] = [:]
            static var fields: [SetupField<Tracking>] {
                [.init("input", \.input), .init("rangeMin", \.rangeMin), .init("rangeMax", \.rangeMax), .init("smoothing", \.smoothing)]
            }
        }

        init(source: Source, settings: InputSettings, extras: [String: SetupJSON]) {
            self.source = source
            self.settings = settings
            self.extras = extras
        }

        init(from decoder: any Decoder) throws {
            let type = SetupTyped.type(of: decoder)
            guard type == "tracking" else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown source \(type ?? "without a type")"))
            }
            let tracking = try Tracking(from: decoder)
            source = .tracking(tracking.input)
            settings = InputSettings(rangeMin: tracking.rangeMin, rangeMax: tracking.rangeMax, smoothing: tracking.smoothing)
            extras = tracking.extras
        }

        func encode(to encoder: any Encoder) throws {
            switch source {
            case .tracking(let input):
                var tracking = Tracking()
                (tracking.input, tracking.extras) = (input, extras)
                (tracking.rangeMin, tracking.rangeMax, tracking.smoothing) = (settings.rangeMin, settings.rangeMax, settings.smoothing)
                try SetupTyped.encode(tracking, type: "tracking", to: encoder)
            }
        }
    }
}

extension TrackingMode {
    public static let allModes: [TrackingMode] = [.blendShape, .perfectSync]

    /// The name in the setting files
    var setupKey: String {
        switch self {
        case .blendShape: "blendShape"
        case .perfectSync: "perfectSync"
        }
    }

    init?(setupKey: String) {
        guard let mode = Self.allModes.first(where: { $0.setupKey == setupKey }) else { return nil }
        self = mode
    }
}
