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
    public var source = Source.tracking("") {
        didSet { inheritsSource = false }
    }
    /// The items of the source that a newer version added, written back as they were
    private var sourceExtras: [String: SetupJSON] = [:]
    /// The source was left out of a default row, which then takes the default's. Whether it is left out is decided
    /// when the row is edited, not by comparing it with this version's default: a source written by a later version
    /// whose default differs has to stay written even when it equals the default here
    private var inheritsSource = false
    public var output = Output()
    /// The output's destination was left out of a default row, which then takes the default's (as ``inheritsSource``)
    private var inheritsDestination = false
    public var isEnabled = true
    /// The only mode the mapping applies in. Without one, it applies in each mode that has its input
    private var modeName: String?
    /// The input settings chosen in each mode. Each item not chosen is the default of the mode, as the detector decides
    /// what the range and the smoothing should be
    private var adjustments: [String: Adjustment] = [:]
    /// Slider ends widened in the editor. They are not saved, as they otherwise follow from the keys and the ranges
    private var inputBounds: ClosedRange<Float>?
    private var outputBounds: ClosedRange<Float>?
    public var extras: [String: SetupJSON] = [:]

    static let modeKey = "mode"

    public static var fields: [SetupField<TrackingMapping>] {
        [.init("id", \.savedID), .init("source", \.savedSource), .init("output", \.savedOutput),
         .init(modeKey, \.modeName), .init("isEnabled", \.savedIsEnabled), .init("inputs", \.savedAdjustments)]
    }

    /// A row read without one keeps the one it was given, and writes it from then on
    private var savedID: UUID? {
        get { defaultID == nil ? id : nil }
        set { id = newValue ?? id }
    }

    /// A default row leaves out the input and the output while they are the default's, so that a later change to the
    /// default still reaches it
    private var savedSource: SavedSource? {
        get { inheritsSource && defaultID != nil ? nil : SavedSource(source: source, extras: sourceExtras) }
        set {
            source = newValue?.source ?? .tracking("")
            sourceExtras = newValue?.extras ?? [:]
            inheritsSource = newValue == nil
        }
    }

    private var savedOutput: Output? {
        get {
            var saved = output
            if inheritsDestination && defaultID != nil {
                saved.leaveOutDestination()
            }
            if output.hasRange, let mode = TrackingMode.setupModes.first(where: { entry(for: $0) != nil }) {
                (saved.rangeMin, saved.rangeMax) = outputRange(for: mode)
            }
            return saved.isEmpty ? nil : saved
        }
        set {
            output = newValue ?? Output()
            inheritsDestination = output.hasNoDestination
        }
    }

    private var savedIsEnabled: Bool? {
        get { isEnabled ? nil : false }
        set { isEnabled = newValue ?? true }
    }

    private var savedAdjustments: [String: Adjustment]? {
        get {
            guard !adjustments.isEmpty else { return nil }
            var saved = adjustments
            for key in adjustments.keys {
                guard let input = TrackingMode(setupKey: key).flatMap(entry(for:))?.input else { continue }
                saved[key]?.pairRange(with: input)
            }
            return saved
        }
        set { adjustments = newValue ?? [:] }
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
        TrackingMappingEntry.defaultMappingDefinitions(for: mode).map {
            var mapping = TrackingMapping(inputKey: $0.key, outputKey: $0.outputKey.key, mode: mode)
            mapping.defaultID = $0.id
            mapping.inheritsSource = true
            mapping.inheritsDestination = true
            return mapping
        }
    }

    /// Makes the row read from a saved change into the default row `id` of `mode`, which the place of the change names
    mutating func makeChange(ofDefault id: String, in mode: TrackingMode) {
        defaultID = id
        modeName = mode.setupKey
        adjustments = adjustments.filter { TrackingMode(setupKey: $0.key) == nil || $0.key == mode.setupKey }
    }

    /// Fills in what a saved default row left out. What was left out stays left out when the row is written again
    mutating func inherit(from defaultRow: TrackingMapping) {
        if inheritsSource {
            source = defaultRow.source
            inheritsSource = true
        }
        if output.hasNoDestination {
            output.destination = defaultRow.output.destination
            inheritsDestination = true
        }
    }

    /// The same mapping as another row, which is not a default row
    public func duplicate() -> TrackingMapping {
        var mapping = self
        mapping.id = UUID()
        mapping.leaveDefaultRow()
        return mapping
    }

    /// Gives each row that repeats the ID of an earlier one, such as one copied by hand, an ID of its own, as the
    /// rows are told apart by it
    public static func separatingIDs(of rows: [TrackingMapping]) -> [TrackingMapping] {
        var ids: Set<UUID> = []
        return rows.map { row in
            guard !ids.insert(row.id).inserted else { return row }
            var separated = row
            separated.id = UUID()
            return separated
        }
    }

    private mutating func leaveDefaultRow() {
        defaultID = nil
        inheritsSource = false
        inheritsDestination = false
    }

    // MARK: - Mode

    public func applies(in mode: TrackingMode) -> Bool {
        modeName == nil || modeName == mode.setupKey
    }

    func isOnly(in mode: TrackingMode) -> Bool {
        modeName == mode.setupKey
    }

    /// Limits the mapping to `mode`, or lets it apply in every mode with nil. A mapping of every mode is the avatar's,
    /// which is never a default row and works with the app's input settings (``calibrated(by:for:)``), so it keeps
    /// none of the modes
    public mutating func restrict(to mode: TrackingMode?) {
        modeName = mode?.setupKey
        if let mode {
            adjustments = adjustments.filter { $0.key == mode.setupKey }
        } else {
            leaveDefaultRow()
            adjustments = adjustments.filter { TrackingMode(setupKey: $0.key) == nil }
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

    private func definition(for mode: TrackingMode) -> TrackingMappingEntry.DefaultMappingDefinition? {
        inputKey(for: mode).flatMap { TrackingMappingEntry.defaultMappingDefinition(for: $0, mode: mode) }
    }

    public func input(for mode: TrackingMode) -> TrackingMappingEntry.InputKey? {
        guard let definition = definition(for: mode) else { return nil }
        let adjustment = adjustments[mode.setupKey]
        let rangeMin = adjustment?.rangeMin ?? definition.inputKey.rangeMin
        let rangeMax = adjustment?.rangeMax ?? definition.inputKey.rangeMax
        return .init(
            key: definition.key, bounds: inputBounds ?? Self.bounds(definition.bounds, containing: rangeMin, rangeMax),
            rangeMin: rangeMin, rangeMax: rangeMax)
    }

    public func filter(for mode: TrackingMode) -> TrackingFilter {
        adjustments[mode.setupKey]?.smoothing?.filter ?? definition(for: mode)?.filter ?? .none
    }

    /// The row with the input settings of `calibration` in place of its own in `mode`, which an avatar's row works
    /// with. The avatar travels to other people and cameras, and fitting an input to the user then reaches its rows too
    public func calibrated(by calibration: TrackingInputCalibration, for mode: TrackingMode) -> TrackingMapping {
        var row = self
        row.adjustments[mode.setupKey] = inputKey(for: mode).flatMap { calibration.adjustment(forInputKey: $0, mode: mode) }
        row.inputBounds = nil
        return row
    }

    /// The input settings chosen in `mode`
    func adjustment(for mode: TrackingMode) -> Adjustment? {
        adjustments[mode.setupKey]
    }

    /// Points the mapping at another input of `mode`. The input ranges of every mode go back to the defaults of the
    /// new input, and a smoothing chosen stays
    public mutating func setInput(_ key: String, for mode: TrackingMode) {
        let name = InputName.name(for: key, mode: mode)
        guard source != .tracking(name) else { return }
        source = .tracking(name)
        inputBounds = nil
        for modeKey in adjustments.keys {
            updateAdjustment(forModeKey: modeKey) { $0.resetRange() }
        }
    }

    /// Each value set here is the user's choice and is saved, even when it equals this version's default: a later
    /// version may have another default. Only ``resetToDefault(for:)`` and choosing another input take it back
    public mutating func setInputRange(min: Float, max: Float, for mode: TrackingMode) {
        adjust(for: mode) { ($0.rangeMin, $0.rangeMax) = (min, max) }
    }

    public mutating func setFilter(_ filter: TrackingFilter, for mode: TrackingMode) {
        adjust(for: mode) { $0.setSmoothing(filter) }
    }

    private mutating func adjust(for mode: TrackingMode, _ body: (inout Adjustment) -> Void) {
        guard definition(for: mode) != nil else { return }
        updateAdjustment(forModeKey: mode.setupKey, body)
    }

    /// Rewrites the settings in place, so that the items of a newer version stay
    private mutating func updateAdjustment(forModeKey key: String, _ body: (inout Adjustment) -> Void) {
        var adjustment = adjustments[key] ?? Adjustment()
        body(&adjustment)
        adjustments[key] = adjustment.isEmpty ? nil : adjustment
    }

    // MARK: - Output

    public var outputKey: String? { output.destination.key }

    public func output(for mode: TrackingMode) -> TrackingMappingEntry.OutputKey? {
        guard let key = outputKey else { return nil }
        let range = outputRange(for: mode)
        return .init(
            key: key, bounds: outputBounds ?? Self.bounds(output.destination.bounds, containing: range.min, range.max),
            rangeMin: range.min, rangeMax: range.max)
    }

    public func outputRange(for mode: TrackingMode) -> (min: Float, max: Float) {
        let defaultRange = defaultOutputRange(for: mode)
        return (output.rangeMin ?? defaultRange.min, output.rangeMax ?? defaultRange.max)
    }

    /// A default row starts from the range of its definition, and any other row from the whole of its output
    private func defaultOutputRange(for mode: TrackingMode) -> (min: Float, max: Float) {
        if let definition = definition(for: mode), definition.outputKey.key == outputKey {
            return (definition.outputKey.rangeMin, definition.outputKey.rangeMax)
        }
        let bounds = output.destination.bounds
        return (bounds.lowerBound, bounds.upperBound)
    }

    /// Points the mapping at another output, with the default range of that output
    public mutating func setOutput(_ key: String) {
        output.destination = .init(key: key)
        inheritsDestination = false
        output.rangeMin = nil
        output.rangeMax = nil
        outputBounds = nil
    }

    /// Renames the output and keeps the range, for a key that is being typed
    public mutating func renameOutput(_ key: String) {
        output.destination = .init(key: key)
        inheritsDestination = false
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

    /// Brings back the default range and smoothing of `mode`, and the default range of the output
    public mutating func resetToDefault(for mode: TrackingMode) {
        updateAdjustment(forModeKey: mode.setupKey) {
            $0.resetRange()
            $0.smoothing = nil
        }
        output.rangeMin = nil
        output.rangeMax = nil
        inputBounds = nil
        outputBounds = nil
    }

    /// The tracking value of the mapping in `mode`, or nil when it does not apply in the mode or its output is unknown
    public func entry(for mode: TrackingMode) -> TrackingMappingEntry? {
        guard let input = input(for: mode), let output = output(for: mode) else { return nil }
        return .init(id: id, isEnabled: isEnabled, input: input, outputKey: output, filter: filter(for: mode))
    }

    // MARK: - Changes from the defaults

    /// Whether the user changed anything of this default row, which is then saved
    var hasChanges: Bool {
        savedSource != nil || savedOutput != nil || !isEnabled || !adjustments.isEmpty || !extras.isEmpty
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
        /// A kind of a newer version, or one that needs a feature this version does not know. The mapping is left
        /// unused and written back as it was
        case unknown(SetupJSON)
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

        mutating func leaveOutDestination() {
            (type, id, name) = (nil, nil, nil)
        }

        public var destination: Destination {
            get {
                switch type {
                case "standard": name.map(Destination.standard) ?? .unknown
                case "part": id.map(Destination.part) ?? .unknown
                case "expression": name.map(Destination.expression) ?? .unknown
                default: .unknown
                }
            }
            set {
                switch newValue {
                case .standard(let standard): (type, id, name) = ("standard", nil, standard)
                case .part(let part): (type, id, name) = ("part", part, nil)
                case .expression(let expression): (type, id, name) = ("expression", nil, expression)
                case .unknown: break
                }
            }
        }

        public var partID: String? {
            if case .part(let id) = destination { id } else { nil }
        }

        public enum Destination: Sendable, Equatable {
            /// A channel the app poses the avatar with, named like the input of the same channel (``InputName``)
            case standard(String)
            /// A part of the avatar that the avatar's own settings move
            case part(String)
            case expression(String)
            /// A kind of a newer version, which is written back as it was
            case unknown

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

            /// The output key, or nil for an unknown kind
            public var key: String? {
                switch self {
                case .standard(let name): InputName.standardOutputKey(of: name)
                case .part(let id): Self.partKey(of: id)
                case .expression(let name): name
                case .unknown: nil
                }
            }

            /// The slider ends, before the range widens them
            var bounds: ClosedRange<Float> {
                switch self {
                case .standard:
                    let outputKey = key
                    return TrackingMappingEntry.DefaultMappingDefinition.allKeys.first { $0.key == outputKey }?.bounds ?? 0...1
                case .part, .expression, .unknown:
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
            ("positionZ", Definition.posZ.key, Definition.iPhonePosZ.key),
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
    /// The input settings of one mode. Each item left out reads as the default of the mode. The range is a pair, as
    /// the output range
    struct Adjustment: SetupObject, Sendable, Equatable {
        var rangeMin: Float?
        var rangeMax: Float?
        var smoothing: Smoothing?
        var extras: [String: SetupJSON] = [:]

        static var fields: [SetupField<Adjustment>] {
            [.init("rangeMin", \.rangeMin), .init("rangeMax", \.rangeMax), .init("smoothing", \.smoothing)]
        }

        init() {}

        var isEmpty: Bool { rangeMin == nil && rangeMax == nil && smoothing == nil && extras.isEmpty }

        mutating func resetRange() {
            rangeMin = nil
            rangeMax = nil
        }

        /// Fills in the end left out of a range read with one end, from the range `input` reads with
        mutating func pairRange(with input: TrackingMappingEntry.InputKey) {
            guard rangeMin != nil || rangeMax != nil else { return }
            (rangeMin, rangeMax) = (input.rangeMin, input.rangeMax)
        }

        mutating func setSmoothing(_ filter: TrackingFilter) {
            smoothing = Smoothing(filter, replacing: smoothing)
        }
    }

    /// How the input is smoothed. A kind of a newer version, or one that needs a feature this version does not know,
    /// is left unused (the mode's default smoothing applies) and written back as it was
    enum Smoothing: Codable, Sendable, Equatable {
        case known(TrackingFilter, extras: [String: SetupJSON])
        case unknown(SetupJSON)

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

        /// Keeps the items of a newer version that `previous` has while the kind stays
        init(_ filter: TrackingFilter, replacing previous: Smoothing? = nil) {
            if case .known(let previousFilter, let extras)? = previous, previousFilter.typeId == filter.typeId {
                self = .known(filter, extras: extras)
            } else {
                self = .known(filter, extras: [:])
            }
        }

        init(from decoder: any Decoder) throws {
            switch SetupTyped.type(of: decoder) {
            case "none":
                if let empty = try? Empty(from: decoder) {
                    self = .known(.none, extras: empty.extras)
                    return
                }
            case "oneEuro":
                if let oneEuro = try? OneEuro(from: decoder) {
                    self = .known(.oneEuro(minCutoff: oneEuro.smoothness, beta: oneEuro.response), extras: oneEuro.extras)
                    return
                }
            default:
                break
            }
            self = .unknown(try SetupJSON(from: decoder))
        }

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .known(.none, let extras):
                var empty = Empty()
                empty.extras = extras
                try SetupTyped.encode(empty, type: "none", to: encoder)
            case .known(.oneEuro(let minCutoff, let beta), let extras):
                var oneEuro = OneEuro()
                (oneEuro.smoothness, oneEuro.response, oneEuro.extras) = (minCutoff, beta, extras)
                try SetupTyped.encode(oneEuro, type: "oneEuro", to: encoder)
            case .unknown(let json):
                try json.encode(to: encoder)
            }
        }

        /// The filter, or nil for an unknown kind. The values may come from someone else's file, so they are kept to
        /// what the smoothing takes
        var filter: TrackingFilter? {
            switch self {
            case .known(.none, _): TrackingFilter.none
            case .known(.oneEuro(let minCutoff, let beta), _): .oneEuro(minCutoff: min(max(minCutoff, 0), 1), beta: min(max(beta, 0), 1))
            case .unknown: nil
            }
        }
    }

    /// The source as saved, with the items a newer version added
    struct SavedSource: Codable, Sendable {
        var source: Source
        var extras: [String: SetupJSON] = [:]

        private struct Tracking: SetupObject {
            var input = ""
            var extras: [String: SetupJSON] = [:]
            static var fields: [SetupField<Tracking>] { [.init("input", \.input)] }
        }

        init(source: Source, extras: [String: SetupJSON]) {
            self.source = source
            self.extras = extras
        }

        init(from decoder: any Decoder) throws {
            if SetupTyped.type(of: decoder) == "tracking", let tracking = try? Tracking(from: decoder) {
                source = .tracking(tracking.input)
                extras = tracking.extras
            } else {
                source = .unknown(try SetupJSON(from: decoder))
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch source {
            case .tracking(let input):
                var tracking = Tracking()
                tracking.input = input
                tracking.extras = extras
                try SetupTyped.encode(tracking, type: "tracking", to: encoder)
            case .unknown(let json):
                try json.encode(to: encoder)
            }
        }
    }
}

extension TrackingMode {
    static let setupModes: [TrackingMode] = [.blendShape, .perfectSync]

    /// The name in the setting files
    var setupKey: String {
        switch self {
        case .blendShape: "blendShape"
        case .perfectSync: "perfectSync"
        }
    }

    init?(setupKey: String) {
        guard let mode = Self.setupModes.first(where: { $0.setupKey == setupKey }) else { return nil }
        self = mode
    }
}
