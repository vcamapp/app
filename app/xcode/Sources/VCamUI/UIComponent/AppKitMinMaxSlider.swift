import AppKit
import simd

public final class AppKitMinMaxSlider: NSView, NSTextFieldDelegate {
    private enum Endpoint {
        case minimum
        case maximum
    }

    static let textFieldWidth: CGFloat = 60
    static let minimumWidth: CGFloat = textFieldWidth * 2 + 4
    private static let padding: CGFloat = 4
    private static let trackHeight: CGFloat = 4
    private static let knobSize = CGSize(width: 4, height: 8)
    private static let tapAreaSize = CGSize(width: 16, height: 16)
    private let minKnob: NSView
    private let maxKnob: NSView
    private let minTapArea = NSView()
    private let maxTapArea = NSView()
    private let trackView: NSView
    private let activeTrackView: NSView
    private let minTextField: NSTextField
    private let maxTextField: NSTextField

    var minValue: Float = 0
    var maxValue: Float = 1
    /// False to show a range set elsewhere. Clicks then go to what holds the slider, such as the row of a table
    var isEditable = true {
        didSet {
            for textField in [minTextField, maxTextField] {
                textField.isEditable = isEditable
                textField.isSelectable = isEditable
            }
        }
    }
    private(set) var min: Float
    private(set) var max: Float
    private let step: Float
    private var onEditingEnded: ((Float, Float) -> Void)?

    private var valueBeforeTextEditing: Float?
    private var shownMinValue: Float
    private var shownMaxValue: Float

    init(
        minValue: Float,
        maxValue: Float,
        min: Float = 0,
        max: Float = 1,
        step: Float = 0.01
    ) {
        self.minValue = minValue
        self.maxValue = maxValue
        shownMinValue = minValue
        shownMaxValue = maxValue
        self.min = min
        self.max = max
        self.step = step

        trackView = NSView()
        trackView.wantsLayer = true
        trackView.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.3).cgColor
        trackView.layer?.cornerRadius = 2

        activeTrackView = NSView()
        activeTrackView.wantsLayer = true
        activeTrackView.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        activeTrackView.layer?.cornerRadius = 2

        minKnob = NSView()
        minKnob.wantsLayer = true
        minKnob.layer?.backgroundColor = NSColor.white.cgColor
        minKnob.layer?.cornerRadius = 2
        minKnob.layer?.shadowColor = NSColor.black.cgColor
        minKnob.layer?.shadowOffset = CGSize(width: 0, height: -2)
        minKnob.layer?.shadowOpacity = 0.2
        minKnob.layer?.shadowRadius = 2

        maxKnob = NSView()
        maxKnob.wantsLayer = true
        maxKnob.layer?.backgroundColor = NSColor.white.cgColor
        maxKnob.layer?.cornerRadius = 2
        maxKnob.layer?.shadowColor = NSColor.black.cgColor
        maxKnob.layer?.shadowOffset = CGSize(width: 0, height: -2)
        maxKnob.layer?.shadowOpacity = 0.2
        maxKnob.layer?.shadowRadius = 2

        minTextField = NSTextField()
        minTextField.stringValue = Self.formatValue(minValue)
        minTextField.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        minTextField.textColor = .secondaryLabelColor
        minTextField.isEditable = true
        minTextField.isSelectable = true
        minTextField.bezelStyle = .roundedBezel

        maxTextField = NSTextField()
        maxTextField.stringValue = Self.formatValue(maxValue)
        maxTextField.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        maxTextField.textColor = .secondaryLabelColor
        maxTextField.alignment = .right
        maxTextField.isEditable = true
        maxTextField.isSelectable = true
        maxTextField.bezelStyle = .roundedBezel

        super.init(frame: .zero)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [trackView, activeTrackView, minKnob, maxKnob, minTextField, maxTextField] {
            addSubview(view)
        }
        setupGestures()

        minTextField.delegate = self
        maxTextField.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupGestures() {
        addDragGesture(to: minTapArea, action: #selector(handleMinKnobDrag(_:)))
        addDragGesture(to: maxTapArea, action: #selector(handleMaxKnobDrag(_:)))
    }

    private func addDragGesture(to tapArea: NSView, action: Selector) {
        addSubview(tapArea)
        tapArea.addGestureRecognizer(NSPanGestureRecognizer(target: self, action: action))
    }

    @objc private func handleMinKnobDrag(_ gesture: NSPanGestureRecognizer) {
        handleKnobDrag(gesture, endpoint: .minimum)
    }

    @objc private func handleMaxKnobDrag(_ gesture: NSPanGestureRecognizer) {
        handleKnobDrag(gesture, endpoint: .maximum)
    }

    private func handleKnobDrag(_ gesture: NSPanGestureRecognizer, endpoint: Endpoint) {
        guard bounds.width > 0 else { return }

        let width = Float(bounds.width)
        let knob = knob(for: endpoint)

        switch gesture.state {
        case .began:
            knob.layer?.transform = CATransform3DMakeScale(1.5, 1.5, 1.0)

        case .changed:
            let range = max - min
            let currentValue = value(for: endpoint)
            let currentOffset = ((currentValue - min) / range) * width
            let translatedOffset = currentOffset + Float(gesture.translation(in: self).x)
            let offset = switch endpoint {
            case .minimum:
                simd_clamp(translatedOffset, 0, width - 4)
            case .maximum:
                simd_clamp(translatedOffset, 4, width)
            }
            let normalizedX = offset / width
            let scaledValue = normalizedX * range + min
            let clampedValue = simd_clamp(scaledValue, min, max)
            let steppedValue = (clampedValue / step).rounded() * step

            if abs(currentValue - steppedValue) >= step / 2 {
                setValue(steppedValue, for: endpoint)
                updateLayout()
            }
            gesture.setTranslation(.zero, in: self)

        case .ended, .cancelled:
            knob.layer?.transform = CATransform3DIdentity
            onEditingEnded?(minValue, maxValue)

        default:
            break
        }
    }

    private func knob(for endpoint: Endpoint) -> NSView {
        endpoint == .minimum ? minKnob : maxKnob
    }

    private func value(for endpoint: Endpoint) -> Float {
        endpoint == .minimum ? minValue : maxValue
    }

    private func setValue(_ value: Float, for endpoint: Endpoint) {
        switch endpoint {
        case .minimum: minValue = value
        case .maximum: maxValue = value
        }
    }

    private func updateLayout() {
        // A value that did not change must not overwrite what is being typed
        if minValue != shownMinValue {
            shownMinValue = minValue
            minTextField.stringValue = Self.formatValue(minValue)
        }
        if maxValue != shownMaxValue {
            shownMaxValue = maxValue
            maxTextField.stringValue = Self.formatValue(maxValue)
        }
        needsLayout = true
    }

    func update(minValue: Float, maxValue: Float, min: Float? = nil, max: Float? = nil) {
        if let min {
            self.min = min
        }
        if let max {
            self.max = max
        }

        self.minValue = simd_clamp(minValue, self.min, self.max)
        self.maxValue = simd_clamp(maxValue, self.min, self.max)
        updateLayout()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        isEditable ? super.hitTest(point) : nil
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: Self.minimumWidth, height: NSView.noIntrinsicMetric)
    }

    /// The subviews are placed without constraints, which are many for a view that is in every row of a table
    public override func layout() {
        super.layout()
        let range = max - min
        guard bounds.width > 0, range > 0 else { return }

        let track = NSRect(x: 0, y: bounds.height - Self.padding - Self.trackHeight, width: bounds.width, height: Self.trackHeight)
        let minOffset = CGFloat((minValue - min) / range) * bounds.width
        let maxOffset = CGFloat((maxValue - min) / range) * bounds.width
        trackView.frame = track
        activeTrackView.frame = NSRect(
            x: Swift.min(minOffset, maxOffset), y: track.minY, width: abs(maxOffset - minOffset), height: track.height
        )
        let isInverted = minValue > maxValue
        activeTrackView.layer?.backgroundColor = (isInverted ? NSColor.controlAccentColor.withAlphaComponent(0.45) : NSColor.controlAccentColor).cgColor

        let halfKnob = Self.knobSize.width / 2
        place(minKnob, tapArea: minTapArea, center: NSPoint(x: minOffset + halfKnob, y: track.midY))
        place(maxKnob, tapArea: maxTapArea, center: NSPoint(x: maxOffset - halfKnob, y: track.midY))

        let textFieldSize = CGSize(width: Self.textFieldWidth, height: track.minY - Self.padding * 2)
        minTextField.frame = NSRect(origin: NSPoint(x: 0, y: Self.padding), size: textFieldSize)
        maxTextField.frame = NSRect(origin: NSPoint(x: bounds.width - textFieldSize.width, y: Self.padding), size: textFieldSize)
    }

    private func place(_ knob: NSView, tapArea: NSView, center: NSPoint) {
        for (view, size) in [(knob, Self.knobSize), (tapArea, Self.tapAreaSize)] {
            view.frame = NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        }
    }

    func setOnEditingEnded(_ handler: @escaping (Float, Float) -> Void) {
        onEditingEnded = handler
    }
}

extension AppKitMinMaxSlider {
    public func controlTextDidBeginEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField,
              let endpoint = endpoint(for: textField) else { return }
        valueBeforeTextEditing = value(for: endpoint)
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField,
              let endpoint = endpoint(for: textField) else { return }

        guard let newValue = Float(userInput: textField.stringValue) else {
            if let valueBeforeTextEditing {
                setValue(valueBeforeTextEditing, for: endpoint)
                textField.stringValue = Self.formatValue(valueBeforeTextEditing)
                updateLayout()
            }
            valueBeforeTextEditing = nil
            return
        }

        let clampedValue = simd_clamp(newValue, min, max)
        setValue(clampedValue, for: endpoint)
        textField.stringValue = Self.formatValue(clampedValue)
        updateLayout()
        onEditingEnded?(minValue, maxValue)
        valueBeforeTextEditing = nil
    }

    private func endpoint(for textField: NSTextField) -> Endpoint? {
        switch textField {
        case minTextField: .minimum
        case maxTextField: .maximum
        default: nil
        }
    }

    private static func formatValue(_ value: Float) -> String {
        String(format: "%.2f", value)
    }
}
