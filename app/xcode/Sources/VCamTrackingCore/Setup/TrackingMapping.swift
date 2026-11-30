#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// A mapping from a tracking input to an output, in the form it is saved. The app keeps its own as the changes from
/// the default mappings (``TrackingMappingChanges``), and an avatar can carry the ones to the outputs only it has
public struct TrackingMapping: SetupObject, Sendable, Equatable, Identifiable {
    /// Tells the rows apart in the mapping editor, and is not saved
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
    /// The input settings changed from the defaults of the mode. They are per mode, as the detector decides
    /// what the range and the smoothing should be
    private var adjustments: [String: Adjustment] = [:]
    /// Slider ends widened in the editor. They are not saved, as they otherwise follow from the keys and the ranges
    private var inputBounds: ClosedRange<Float>?
    private var outputBounds: ClosedRange<Float>?
    public var extras: [String: SetupJSON] = [:]

    public static var fields: [SetupField<TrackingMapping>] {
        [.init("default", \.defaultID), .init("source", \.savedSource), .init("output", \.savedOutput), .init("mode", \.modeName),
         .init("isEnabled", \.savedIsEnabled), .init("inputs", \.savedAdjustments)]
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
            return saved.isEmpty ? nil : saved
        }
        set {
            output = newValue ?? Output()
            inheritsDestination = output.hasNoDestination
        }
    }

    /// Values at their defaults are left out, so that a changed default row keeps only what changed
    private var savedIsEnabled: Bool? {
        get { isEnabled ? nil : false }
        set { isEnabled = newValue ?? true }
    }

    private var savedAdjustments: [String: Adjustment]? {
        get { adjustments.isEmpty ? nil : adjustments }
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

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.defaultID == rhs.defaultID && lhs.source == rhs.source && lhs.sourceExtras == rhs.sourceExtras
            && lhs.inheritsSource == rhs.inheritsSource && lhs.output == rhs.output
            && lhs.inheritsDestination == rhs.inheritsDestination && lhs.isEnabled == rhs.isEnabled
            && lhs.modeName == rhs.modeName && lhs.adjustments == rhs.adjustments && lhs.inputBounds == rhs.inputBounds
            && lhs.outputBounds == rhs.outputBounds && lhs.extras == rhs.extras
    }

    /// Each default row is named by the input it had when it was added. The name stays when a later version changes
    /// the row, and a row added for an input that already has one gets a name of its own
    public static func defaultMappings(for mode: TrackingMode) -> [TrackingMapping] {
        TrackingMappingEntry.defaultMappings(for: mode).map {
            var mapping = TrackingMapping(inputKey: $0.input.key, outputKey: $0.outputKey.key, mode: mode)
            mapping.defaultID = mapping.inputName
            mapping.inheritsSource = true
            mapping.inheritsDestination = true
            return mapping
        }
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
    /// which is never a default row
    public mutating func restrict(to mode: TrackingMode?) {
        modeName = mode?.setupKey
        if mode == nil {
            leaveDefaultRow()
        }
        if let mode {
            adjustments = adjustments.filter { $0.key == mode.setupKey }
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

    /// Points the mapping at another input of `mode`. The smoothing stays as it is
    public mutating func setInput(_ key: String, for mode: TrackingMode) {
        let name = InputName.name(for: key, mode: mode)
        guard source != .tracking(name) else { return }
        let filter = filter(for: mode)
        source = .tracking(name)
        inputBounds = nil
        for modeKey in adjustments.keys {
            updateAdjustment(forModeKey: modeKey) { $0.resetRange() }
        }
        adjust(for: mode) { adjustment, definition in
            guard !(adjustment.smoothing?.isUnknown ?? false) else { return }
            adjustment.setSmoothing(Self.changed(filter, from: definition.filter))
        }
    }

    public mutating func setInputRange(min: Float, max: Float, for mode: TrackingMode) {
        adjust(for: mode) { adjustment, definition in
            adjustment.rangeMin = Self.changed(min, from: definition.inputKey.rangeMin)
            adjustment.rangeMax = Self.changed(max, from: definition.inputKey.rangeMax)
        }
    }

    public mutating func setFilter(_ filter: TrackingFilter, for mode: TrackingMode) {
        adjust(for: mode) { adjustment, definition in
            adjustment.setSmoothing(Self.changed(filter, from: definition.filter))
        }
    }

    private mutating func adjust(for mode: TrackingMode, _ body: (inout Adjustment, TrackingMappingEntry.DefaultMappingDefinition) -> Void) {
        guard let definition = definition(for: mode) else { return }
        updateAdjustment(forModeKey: mode.setupKey) { body(&$0, definition) }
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

    public mutating func setOutputRange(min: Float, max: Float, for mode: TrackingMode) {
        let defaultRange = defaultOutputRange(for: mode)
        output.rangeMin = Self.changed(min, from: defaultRange.min)
        output.rangeMax = Self.changed(max, from: defaultRange.max)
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
            setOutputRange(min: range.max, max: range.min, for: mode)
        }
    }

    /// Applies new slider ends, keeping the current range inside them
    public mutating func updateBounds(_ bounds: ClosedRange<Float>, for side: TrackingMappingEntry.Side, mode: TrackingMode) {
        switch side {
        case .input:
            guard var input = input(for: mode) else { return }
            input.updateBounds(bounds)
            setInputRange(min: input.rangeMin, max: input.rangeMax, for: mode)
            inputBounds = bounds
        case .output:
            guard var output = output(for: mode) else { return }
            output.updateBounds(bounds)
            setOutputRange(min: output.rangeMin, max: output.rangeMax, for: mode)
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

    /// Whether this default row differs from the default, and so is saved
    var hasChanges: Bool {
        savedSource != nil || savedOutput != nil || !isEnabled || !adjustments.isEmpty || !extras.isEmpty
    }

    /// Each value is saved only while it differs from its default, so that a later change to the default still reaches it
    private static func changed<Value: Equatable>(_ value: Value, from defaultValue: Value) -> Value? {
        value == defaultValue ? nil : value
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
        /// Without a value, the default range of the row
        public fileprivate(set) var rangeMin: Float?
        public fileprivate(set) var rangeMax: Float?
        public var extras: [String: SetupJSON] = [:]

        public static var fields: [SetupField<Output>] {
            [.init("type", \.type), .init("id", \.id), .init("name", \.name),
             .init("rangeMin", \.rangeMin), .init("rangeMax", \.rangeMax)]
        }

        public init() {}

        var isEmpty: Bool { type == nil && rangeMin == nil && rangeMax == nil && extras.isEmpty }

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

private extension TrackingMapping {
    /// The input settings of one mode. Each item left out reads as the default of the mode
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

        /// Nil brings back the default smoothing of the mode
        mutating func setSmoothing(_ filter: TrackingFilter?) {
            smoothing = filter.map { Smoothing($0, replacing: smoothing) }
        }
    }

    /// How the input is smoothed. A kind of a newer version, or one that needs a feature this version does not know,
    /// is left unused (the mode's default smoothing applies) and written back as it was
    enum Smoothing: Codable, Sendable, Equatable {
        case known(TrackingFilter, extras: [String: SetupJSON])
        case unknown(SetupJSON)

        private struct OneEuro: SetupObject {
            var minCutoff: Float
            var beta: Float
            var extras: [String: SetupJSON] = [:]
            static var fields: [SetupField<OneEuro>] { [.init("minCutoff", \.minCutoff), .init("beta", \.beta)] }

            init() {
                let parameters = TrackingFilter.defaultOneEuro.parameters
                (minCutoff, beta) = (parameters[0], parameters[1])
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
                    self = .known(.oneEuro(minCutoff: oneEuro.minCutoff, beta: oneEuro.beta), extras: oneEuro.extras)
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
                (oneEuro.minCutoff, oneEuro.beta, oneEuro.extras) = (minCutoff, beta, extras)
                try SetupTyped.encode(oneEuro, type: "oneEuro", to: encoder)
            case .unknown(let json):
                try json.encode(to: encoder)
            }
        }

        var isUnknown: Bool {
            if case .unknown = self { true } else { false }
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
    /// The name in the setting files
    var setupKey: String {
        switch self {
        case .blendShape: "blendShape"
        case .perfectSync: "perfectSync"
        }
    }

    init?(setupKey: String) {
        guard let mode = [Self.blendShape, .perfectSync].first(where: { $0.setupKey == setupKey }) else { return nil }
        self = mode
    }
}
