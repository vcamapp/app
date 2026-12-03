import SwiftUI
import AppKit
import simd
import VCamBridge
import VCamTracking
import VCamTrackingCore

private enum MappingTableSection {
    case main
}

struct VCamSettingMappingTableView: NSViewRepresentable {
    var store: MappingDataStore
    let hasBlendShapeNames: Bool
    let mappingsRevision: Int

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let tableView = MappingTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.rowHeight = 32
        tableView.intercellSpacing = NSSize(width: 8, height: 4)

        let enabledColumn = NSTableColumn(identifier: .enabled)
        enabledColumn.title = ""
        enabledColumn.width = 24
        enabledColumn.minWidth = 24
        enabledColumn.maxWidth = 24
        tableView.addTableColumn(enabledColumn)

        let inputColumn = NSTableColumn(identifier: .input)
        inputColumn.title = String(localized: .trackingMappingInput)
        inputColumn.width = 280
        inputColumn.minWidth = 280
        tableView.addTableColumn(inputColumn)

        let arrowColumn = NSTableColumn(identifier: .arrow)
        arrowColumn.title = ""
        arrowColumn.width = 24
        arrowColumn.minWidth = 24
        arrowColumn.maxWidth = 24
        tableView.addTableColumn(arrowColumn)

        let outputColumn = NSTableColumn(identifier: .output)
        outputColumn.title = String(localized: .trackingMappingOutput)
        outputColumn.width = 280
        outputColumn.minWidth = 280
        tableView.addTableColumn(outputColumn)

        let filterColumn = NSTableColumn(identifier: .filter)
        filterColumn.title = String(localized: .smoothing)
        filterColumn.width = 220
        filterColumn.minWidth = 180
        tableView.addTableColumn(filterColumn)

        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.delegate = context.coordinator

        // The items depend on the column the menu is opened on, so they are built in menuNeedsUpdate(_:)
        let menu = NSMenu()
        menu.autoenablesItems = true
        menu.delegate = context.coordinator
        tableView.menu = menu

        // A table outside a scroll view counts all its rows as visible and makes them when it gets its items
        scrollView.documentView = tableView
        context.coordinator.configureTableView(tableView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(store: store, hasBlendShapeNames: hasBlendShapeNames)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, hasBlendShapeNames: hasBlendShapeNames)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSMenuDelegate, NSUserInterfaceValidations {
        var store: MappingDataStore
        var hasBlendShapeNames: Bool
        fileprivate weak var tableView: MappingTableView?

        private var dataSource: NSTableViewDiffableDataSource<MappingTableSection, UUID>?
        private var itemIndexByID: [UUID: Int] = [:]
        private var lastItemIDs: [UUID] = []
        private var lastInputKeyIDs: [String] = []
        private var outputKeys: [String] = []
        private var lastHasBlendShapeNames = false
        private var lastMappingsRevision = 0
        private var lastInputCalibration = TrackingInputCalibration()
        private var inputKeyTitles: [String] = []
        private var outputKeyTitles: [String] = []

        init(store: MappingDataStore, hasBlendShapeNames: Bool) {
            self.store = store
            self.hasBlendShapeNames = hasBlendShapeNames
        }

        fileprivate func configureTableView(_ tableView: MappingTableView) {
            self.tableView = tableView
            let dataSource = NSTableViewDiffableDataSource<MappingTableSection, UUID>(tableView: tableView) { [weak self] tableView, tableColumn, row, itemID in
                guard let self else { return NSView() }
                let index = self.itemIndexByID[itemID] ?? row
                let mappings = self.store.mappings
                guard mappings.indices.contains(index) else { return NSView() }
                return self.makeCell(tableView: tableView, columnID: tableColumn.identifier, mapping: mappings[index]) ?? NSView()
            }
            self.dataSource = dataSource
            tableView.dataSource = dataSource
            applySnapshot()
        }

        func update(store: MappingDataStore, hasBlendShapeNames: Bool) {
            self.store = store
            self.hasBlendShapeNames = hasBlendShapeNames
            applySnapshot()
            revealIfNeeded()
        }

        private func applySnapshot() {
            guard let tableView, let dataSource else { return }

            let itemIDs = store.mappings.map(\.id)
            itemIndexByID = Dictionary(uniqueKeysWithValues: itemIDs.enumerated().map { ($0.element, $0.offset) })

            let inputKeyIDs = store.inputKeys
            let outputs = store.outputs

            let inputKeysChanged = inputKeyIDs != lastInputKeyIDs
            let outputKeysChanged = outputs.map(\.key) != outputKeys || outputs.map(\.title) != outputKeyTitles
            let itemIDsChanged = itemIDs != lastItemIDs
            let hasBlendShapeChanged = hasBlendShapeNames != lastHasBlendShapeNames
            let revisionChanged = store.mappingsRevision != lastMappingsRevision
            let needsInitialSnapshot = dataSource.snapshot().sectionIdentifiers.isEmpty

            if inputKeysChanged {
                inputKeyTitles = inputKeyIDs.map(TrackingMappingEntry.localizedTitle(of:))
            }
            if outputKeysChanged {
                outputKeys = outputs.map(\.key)
                outputKeyTitles = outputs.map(\.title)
            }

            if itemIDsChanged || needsInitialSnapshot {
                var snapshot = NSDiffableDataSourceSnapshot<MappingTableSection, UUID>()
                snapshot.appendSections([.main])
                snapshot.appendItems(itemIDs, toSection: .main)
                dataSource.apply(snapshot, animatingDifferences: false)
            }

            if hasBlendShapeChanged {
                tableView.reloadData()
            } else if inputKeysChanged || outputKeysChanged || revisionChanged || itemIDsChanged {
                reloadVisibleRows()
            } else if store.inputCalibration != lastInputCalibration {
                // Only the avatar's rows show the input settings of other rows, and the row being dragged is not one
                reloadAvatarRows()
            }

            lastItemIDs = itemIDs
            lastInputKeyIDs = inputKeyIDs
            lastHasBlendShapeNames = hasBlendShapeNames
            lastMappingsRevision = store.mappingsRevision
            lastInputCalibration = store.inputCalibration
        }

        private func revealIfNeeded() {
            guard let id = store.revealedID else { return }
            if let row = itemIndexByID[id] {
                tableView?.revealWhenDrawn(row: row)
            }
            // Defer the update so that the store is not modified while SwiftUI is updating this view
            Task { @MainActor [store] in
                store.didReveal()
            }
        }

        private func reloadVisibleRows() {
            guard let tableView else { return }
            let visibleRange = tableView.rows(in: tableView.visibleRect)
            guard visibleRange.length > 0 else { return }
            let start = visibleRange.location
            let end = visibleRange.location + visibleRange.length
            let rows = IndexSet(integersIn: start..<end)
            let columns = IndexSet(integersIn: 0..<tableView.tableColumns.count)
            tableView.reloadData(forRowIndexes: rows, columnIndexes: columns)
        }

        private func reloadAvatarRows() {
            guard let tableView else { return }
            let mappings = store.mappings
            let rows = IndexSet(mappings.indices.filter { store.isKeptWithAvatar(mappings[$0].id) && $0 < tableView.numberOfRows })
            guard !rows.isEmpty else { return }
            tableView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integersIn: 0..<tableView.tableColumns.count))
        }

        private func reloadRow(of id: UUID) {
            guard let tableView, let row = itemIndexByID[id], row < tableView.numberOfRows else { return }
            let columns = IndexSet(integersIn: 0..<tableView.tableColumns.count)
            tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: columns)
        }

        private func makeCell(tableView: NSTableView, columnID: NSUserInterfaceItemIdentifier, mapping: TrackingMapping) -> NSView? {
            let mode = store.selectedMode
            let shown = store.shown(mapping)
            guard let input = shown.input(for: mode), let output = shown.output(for: mode) else { return nil }
            // The cells keep the row's ID rather than its place, as the rows can move while a control is being used,
            // such as when another avatar finishes loading during a drag
            let id = mapping.id
            let isKeptWithAvatar = store.isKeptWithAvatar(id)
            let isInputAdjustable = !isKeptWithAvatar
            switch columnID {
            case .enabled:
                let cell = dequeueCell(.checkboxCell, in: tableView) { CheckboxCell() }
                cell.configure(isEnabled: mapping.isEnabled) { [weak self] state in
                    self?.toggleEnabled(id: id, state: state)
                }
                return cell
            case .input:
                let cell = dequeueCell(.inputCell, in: tableView) { InputCell() }
                cell.configure(
                    input: input,
                    isEnabled: mapping.isEnabled,
                    isAdjustable: isInputAdjustable,
                    inputKeys: store.inputKeys,
                    inputKeyTitles: inputKeyTitles,
                    onInputKeyChanged: { [weak self] newKey in
                        self?.inputKeyChanged(id: id, key: newKey)
                    },
                    onRangeChanged: { [weak self] min, max in
                        self?.updateInputRange(id: id, min: min, max: max)
                    }
                )
                return cell
            case .arrow:
                let cell = dequeueCell(.arrowCell, in: tableView) { ArrowCell() }
                cell.configure(isEnabled: mapping.isEnabled)
                return cell
            case .output:
                let cell = makeOutputCell(in: tableView)
                cell.configure(
                    output: output,
                    isEnabled: mapping.isEnabled,
                    outputKeys: outputKeys,
                    outputKeyTitles: outputKeyTitles,
                    onEditAvatarOutput: isKeptWithAvatar ? AvatarTrackingMappings.shared.editOutput : nil,
                    onOutputKeyChanged: { [weak self] newKey in
                        self?.outputKeyChanged(id: id, key: newKey)
                    },
                    onOutputTextChanged: { [weak self] newText in
                        self?.outputTextChanged(id: id, text: newText)
                    },
                    onRangeChanged: { [weak self] min, max in
                        self?.updateOutputRange(id: id, min: min, max: max)
                    }
                )
                return cell
            case .filter:
                let cell = dequeueCell(.filterCell, in: tableView) { FilterCell() }
                cell.configure(
                    filter: shown.filter(for: mode),
                    isEnabled: mapping.isEnabled,
                    isAdjustable: isInputAdjustable,
                    onFilterChanged: { [weak self] newFilter in
                        self?.filterChanged(id: id, filter: newFilter)
                    }
                )
                return cell
            default:
                return nil
            }
        }

        private func dequeueCell<T: NSView>(_ identifier: NSUserInterfaceItemIdentifier, in tableView: NSTableView, make: () -> T) -> T {
            if let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? T {
                return cell
            }
            let cell = make()
            cell.identifier = identifier
            cell.assignContextMenu(tableView.menu)
            return cell
        }

        private func makeOutputCell(in tableView: NSTableView) -> OutputCell {
            let identifier: NSUserInterfaceItemIdentifier = hasBlendShapeNames ? .outputPopupCell : .outputTextCell
            return dequeueCell(identifier, in: tableView) { OutputCell(hasBlendShapeNames: hasBlendShapeNames) }
        }

        private func toggleEnabled(id: UUID, state: Bool) {
            updateMapping(id: id, reload: true) { mapping, _ in mapping.isEnabled = state }
        }

        private func inputKeyChanged(id: UUID, key: String) {
            updateMapping(id: id, reload: true) { $0.setInput(key, for: $1) }
        }

        // The controls also report what moved nothing, such as the end of a drag that went back to where it began,
        // and only a change is the user's choice that gets saved
        private func updateInputRange(id: UUID, min: Float, max: Float) {
            updateMapping(id: id) { mapping, mode in
                guard let input = mapping.input(for: mode), (input.rangeMin, input.rangeMax) != (min, max) else { return }
                mapping.setInputRange(min: min, max: max, for: mode)
            }
        }

        private func outputKeyChanged(id: UUID, key: String) {
            updateMapping(id: id, reload: true) { mapping, _ in
                guard mapping.outputKey != key else { return }
                mapping.setOutput(key)
            }
        }

        private func outputTextChanged(id: UUID, text: String) {
            updateMapping(id: id) { mapping, _ in mapping.renameOutput(text) }
        }

        private func updateOutputRange(id: UUID, min: Float, max: Float) {
            updateMapping(id: id) { mapping, mode in
                guard mapping.outputRange(for: mode) != (min, max) else { return }
                mapping.setOutputRange(min: min, max: max)
            }
        }

        private func filterChanged(id: UUID, filter: TrackingFilter) {
            updateMapping(id: id) { mapping, mode in
                guard mapping.filter(for: mode) != filter else { return }
                mapping.setFilter(filter, for: mode)
            }
        }

        private func updateMapping(id: UUID, reload: Bool = false, _ body: (inout TrackingMapping, TrackingMode) -> Void) {
            if !store.updateMappings(ids: [id], body), reload {
                reloadRow(of: id)
            }
        }

        @objc func reverseInputDirection(_ sender: Any?) {
            reverseDirection(.input)
        }

        @objc func reverseOutputDirection(_ sender: Any?) {
            reverseDirection(.output)
        }

        private func reverseDirection(_ side: TrackingMappingEntry.Side) {
            guard let tableView else { return }
            store.reverseDirection(side, at: tableView.selectedRowIndexes)
            reloadSelectedRows(in: tableView)
        }

        @objc func resetToDefault(_ sender: Any?) {
            guard let tableView else { return }
            store.resetToDefault(at: tableView.selectedRowIndexes)
            reloadSelectedRows(in: tableView)
        }

        private func reloadSelectedRows(in tableView: NSTableView) {
            let columns = IndexSet(integersIn: 0..<tableView.tableColumns.count)
            tableView.reloadData(forRowIndexes: tableView.selectedRowIndexes, columnIndexes: columns)
        }

        @objc func deleteSelected(_ sender: Any?) {
            guard let tableView else { return }
            store.deleteMapping(at: tableView.selectedRowIndexes)
            applySnapshot()
        }

        func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            guard let tableView else { return false }
            let selected = tableView.selectedRowIndexes

            switch item.action {
            case #selector(editInputBounds(_:)):
                return store.canEditBounds(for: .input, at: selected)
            case #selector(reverseInputDirection(_:)):
                return store.canReverseDirection(.input, at: selected)
            case #selector(editOutputBounds(_:)):
                return store.canEditBounds(for: .output, at: selected)
            case #selector(reverseOutputDirection(_:)):
                return store.canReverseDirection(.output, at: selected)
            case #selector(resetToDefault(_:)), #selector(deleteSelected(_:)):
                return !selected.isEmpty
            default:
                return true
            }
        }

        @objc func editInputBounds(_ sender: Any?) {
            editBounds(for: .input)
        }

        @objc func editOutputBounds(_ sender: Any?) {
            editBounds(for: .output)
        }

        private func editBounds(for side: TrackingMappingEntry.Side) {
            guard let tableView else { return }
            MappingBoundsAlert.edit(side, at: tableView.selectedRowIndexes, in: store)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            tableView?.prepareContextMenu()

            // Right clicking the input or output column narrows the actions down to that side
            let side = tableView?.contextMenuSide
            if side != .output {
                menu.addItem(menuItem(.editInputBounds, action: #selector(editInputBounds(_:))))
                menu.addItem(menuItem(.reverseInputDirection, action: #selector(reverseInputDirection(_:))))
            }
            if side == nil {
                menu.addItem(.separator())
            }
            if side != .input {
                menu.addItem(menuItem(.editOutputBounds, action: #selector(editOutputBounds(_:))))
                menu.addItem(menuItem(.reverseOutputDirection, action: #selector(reverseOutputDirection(_:))))
            }

            menu.addItem(.separator())
            menu.addItem(menuItem(.resetToDefault, action: #selector(resetToDefault(_:))))
            menu.addItem(.separator())
            menu.addItem(menuItem(.delete, action: #selector(deleteSelected(_:))))
        }

        private func menuItem(_ title: LocalizedStringResource, action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: String(localized: title), action: action, keyEquivalent: "")
            item.target = self
            return item
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let tableView, store.selectedIndices != tableView.selectedRowIndexes else { return }
            let selectedIndices = tableView.selectedRowIndexes
            // Defer the update so that the store is not modified while SwiftUI is updating this view
            Task { @MainActor [store] in
                store.selectedIndices = selectedIndices
            }
        }
    }
}

enum MappingBoundsAlert {
    /// Asks for the slider ends of the one row at `indices` and applies them
    @MainActor
    static func edit(_ side: TrackingMappingEntry.Side, at indices: IndexSet, in store: MappingDataStore) {
        guard store.canEditBounds(for: side, at: indices), let index = indices.first,
              let current = store.bounds(for: side, at: index),
              let bounds = run(bounds: current, side: side) else { return }
        store.updateBounds(bounds, for: side, at: index)
    }

    /// Returns the new bounds, or nil when the alert is cancelled or the input is invalid.
    @MainActor
    private static func run(bounds: ClosedRange<Float>, side: TrackingMappingEntry.Side) -> ClosedRange<Float>? {
        let alert = NSAlert()
        alert.messageText = String(localized: side == .input ? .editInputBounds : .editOutputBounds)
        alert.informativeText = String(localized: side == .input ? .editInputBoundsMessage : .editOutputBoundsMessage)
        alert.addButton(withTitle: String(localized: .ok))
        alert.addButton(withTitle: String(localized: .cancel))

        let minField = NSTextField(string: String(format: "%.2f", bounds.lowerBound))
        minField.placeholderString = String(localized: .minimum)
        let maxField = NSTextField(string: String(format: "%.2f", bounds.upperBound))
        maxField.placeholderString = String(localized: .maximum)
        minField.translatesAutoresizingMaskIntoConstraints = false
        maxField.translatesAutoresizingMaskIntoConstraints = false

        let stackView = NSStackView(views: [minField, maxField])
        stackView.orientation = .vertical
        stackView.spacing = 8
        stackView.frame = NSRect(x: 0, y: 0, width: 200, height: 60)
        alert.accessoryView = stackView

        NSLayoutConstraint.activate([
            minField.widthAnchor.constraint(equalToConstant: 160),
            maxField.widthAnchor.constraint(equalToConstant: 160)
        ])

        guard alert.runModal() == .alertFirstButtonReturn,
              let min = Float(userInput: minField.stringValue),
              let max = Float(userInput: maxField.stringValue),
              min < max else {
            return nil
        }
        return min...max
    }
}

private extension NSUserInterfaceItemIdentifier {
    static let enabled = NSUserInterfaceItemIdentifier("enabled")
    static let input = NSUserInterfaceItemIdentifier("input")
    static let arrow = NSUserInterfaceItemIdentifier("arrow")
    static let output = NSUserInterfaceItemIdentifier("output")
    static let filter = NSUserInterfaceItemIdentifier("filter")
    static let checkboxCell = NSUserInterfaceItemIdentifier("checkboxCell")
    static let inputCell = NSUserInterfaceItemIdentifier("inputCell")
    static let arrowCell = NSUserInterfaceItemIdentifier("arrowCell")
    static let outputPopupCell = NSUserInterfaceItemIdentifier("outputPopupCell")
    static let outputTextCell = NSUserInterfaceItemIdentifier("outputTextCell")
    static let filterCell = NSUserInterfaceItemIdentifier("filterCell")
}

private final class MappingTableView: NSTableView {
    /// The side of the column the context menu was opened on, or nil when it is not the input or output column
    private(set) var contextMenuSide: TrackingMappingEntry.Side?

    private var rowToReveal: Int?

    /// Selects the row and scrolls to it once the table is drawn. In a window that is being opened the table
    /// has not got its size before that, and the scroll ends up off by rows
    func revealWhenDrawn(row: Int) {
        rowToReveal = row
        needsDisplay = true
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        guard rowToReveal != nil else { return }
        // Scrolling changes what is being drawn
        Task { @MainActor [weak self] in
            guard let self, let row = rowToReveal else { return }
            rowToReveal = nil
            guard row < numberOfRows else { return }
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            scrollRowToVisible(row)
        }
    }

    /// Selects the row under the pointer and remembers the column the menu is opened on.
    ///
    /// The menu is shown by the view under the pointer, which may be a cell view instead of the table
    /// view, so the location is taken from the event rather than from menu(for:).
    func prepareContextMenu() {
        guard let window else { return }
        let windowPoint = if let event = NSApp.currentEvent, event.window === window {
            event.locationInWindow
        } else {
            window.convertPoint(fromScreen: NSEvent.mouseLocation)
        }

        let location = convert(windowPoint, from: nil)
        let row = row(at: location)
        if row >= 0 {
            if !selectedRowIndexes.contains(row) {
                selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else {
            deselectAll(nil)
        }
        contextMenuSide = side(at: location)
    }

    private func side(at location: NSPoint) -> TrackingMappingEntry.Side? {
        let column = column(at: location)
        guard tableColumns.indices.contains(column) else { return nil }
        switch tableColumns[column].identifier {
        case .input: return .input
        case .output: return .output
        default: return nil
        }
    }
}

private final class CheckboxCell: NSView {
    private let checkbox: NSButton
    private var onToggle: ((Bool) -> Void)?

    init() {
        checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        super.init(frame: .zero)
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkbox)
        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        checkbox.target = self
        checkbox.action = #selector(checkboxToggled)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func checkboxToggled() {
        onToggle?(checkbox.state == .on)
    }

    func configure(isEnabled: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        checkbox.state = isEnabled ? .on : .off
    }
}
private final class ArrowCell: NSView {
    private let imageView: NSImageView

    init() {
        imageView = NSImageView()
        if let image = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil) {
            imageView.image = image
        }
        imageView.contentTintColor = .secondaryLabelColor
        imageView.imageScaling = .scaleProportionallyUpOrDown
        super.init(frame: .zero)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 16),
            imageView.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(isEnabled: Bool) {
        imageView.alphaValue = isEnabled ? 1.0 : 0.5
    }
}

private final class MappingRangeControl: NSView {
    private let iconView: NSImageView
    /// Takes the place of the icon when there is something to open from it
    private var iconButton: NSButton?
    private let makeIconButton: () -> NSButton
    private var onIconPressed: (() -> Void)?
    private let slider: AppKitMinMaxSlider

    init(symbolName: String, keyControl: NSView, makeIconButton: @escaping () -> NSButton = { NSButton() }) {
        self.makeIconButton = makeIconButton
        iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        iconView.contentTintColor = .secondaryLabelColor

        slider = AppKitMinMaxSlider(minValue: 0, maxValue: 1, min: -1, max: 1)
        super.init(frame: .zero)

        for view in [iconView, keyControl, slider] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        keyControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        keyControl.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let sliderTrailing = slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        sliderTrailing.priority = .defaultHigh
        // The width does not follow the content, so that the rows are aligned. It yields in a narrow column
        let keyControlWidth = keyControl.widthAnchor.constraint(equalToConstant: 150)
        keyControlWidth.priority = sliderTrailing.priority - 1

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            keyControl.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            keyControl.centerYAnchor.constraint(equalTo: centerYAnchor),
            keyControl.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
            keyControlWidth,

            slider.leadingAnchor.constraint(equalTo: keyControl.trailingAnchor, constant: 8),
            sliderTrailing,
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
            slider.heightAnchor.constraint(equalToConstant: 32),
            slider.widthAnchor.constraint(greaterThanOrEqualToConstant: AppKitMinMaxSlider.minimumWidth)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setIconAction(_ action: (() -> Void)?) {
        onIconPressed = action
        if action != nil, iconButton == nil {
            addIconButton()
        }
        iconButton?.isHidden = action == nil
        iconView.isHidden = action != nil
    }

    private func addIconButton() {
        let button = makeIconButton()
        button.contentTintColor = .controlAccentColor
        button.isBordered = false
        button.target = self
        button.action = #selector(iconButtonPressed)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.assignContextMenu(menu)
        addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 20),
            button.heightAnchor.constraint(equalToConstant: 20),
        ])
        iconButton = button
    }

    @objc private func iconButtonPressed() {
        onIconPressed?()
    }

    func setOnRangeChanged(_ handler: @escaping (Float, Float) -> Void) {
        slider.setOnEditingEnded(handler)
    }

    /// - Parameter isAdjustable: False to show a range that is set elsewhere
    func configure(min: Float, max: Float, bounds: ClosedRange<Float>, isEnabled: Bool, isAdjustable: Bool = true) {
        slider.update(
            minValue: min,
            maxValue: max,
            min: bounds.lowerBound,
            max: bounds.upperBound
        )
        slider.isEditable = isAdjustable
        slider.alphaValue = isAdjustable ? 1 : 0.6
        // The slider passes the pointer through while it cannot be changed, so the note is on what holds it
        toolTip = isAdjustable ? nil : String(localized: .trackingMappingAvatarInputNote)
        alphaValue = isEnabled ? 1.0 : 0.5
    }
}

/// Holds only the selected item until it is opened, as the layout of a popup measures every item it has
private final class MappingPopUpButton: NSPopUpButton, NSMenuDelegate {
    private var titles: [String] = []
    private var selectedIndex: Int?
    private var isFilled = false

    init() {
        super.init(frame: .zero, pullsDown: false)
        menu?.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(titles: [String], selectedIndex: Int?) {
        let title = selectedIndex.map { titles[$0] }
        let needsUpdate = isFilled || title != titleOfSelectedItem
        self.titles = titles
        self.selectedIndex = selectedIndex
        guard needsUpdate else { return }
        isFilled = false
        setItems([title].compactMap(\.self), selectedIndex: 0)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isFilled else { return }
        isFilled = true
        setItems(titles, selectedIndex: selectedIndex)
    }

    private func setItems(_ titles: [String], selectedIndex: Int?) {
        removeAllItems()
        // Adding by titles would drop the items that share one
        for title in titles {
            menu?.addItem(withTitle: title, action: nil, keyEquivalent: "")
        }
        selectItem(at: selectedIndex ?? -1)
    }
}

private final class InputCell: NSView {
    private let popupButton: MappingPopUpButton
    private let rangeControl: MappingRangeControl

    private var onInputKeyChanged: ((String) -> Void)?
    private var onRangeChanged: ((Float, Float) -> Void)?
    private var inputKeys: [String] = []

    init() {
        popupButton = MappingPopUpButton()
        rangeControl = MappingRangeControl(symbolName: "camera", keyControl: popupButton)

        super.init(frame: .zero)

        popupButton.target = self
        popupButton.action = #selector(popupButtonChanged)

        rangeControl.setOnRangeChanged { [weak self] min, max in
            self?.onRangeChanged?(min, max)
        }

        addSubview(rangeControl)
        rangeControl.fillToParent(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func popupButtonChanged() {
        let selectedIndex = popupButton.indexOfSelectedItem
        guard selectedIndex >= 0, selectedIndex < inputKeys.count else { return }
        onInputKeyChanged?(inputKeys[selectedIndex])
    }

    func configure(
        input: TrackingMappingEntry.InputKey,
        isEnabled: Bool,
        isAdjustable: Bool,
        inputKeys: [String],
        inputKeyTitles: [String],
        onInputKeyChanged: @escaping (String) -> Void,
        onRangeChanged: @escaping (Float, Float) -> Void
    ) {
        self.onInputKeyChanged = onInputKeyChanged
        self.onRangeChanged = onRangeChanged

        self.inputKeys = inputKeys
        popupButton.configure(titles: inputKeyTitles, selectedIndex: inputKeys.firstIndex(of: input.key))
        rangeControl.configure(
            min: input.rangeMin,
            max: input.rangeMax,
            bounds: input.bounds,
            isEnabled: isEnabled,
            isAdjustable: isAdjustable
        )
    }
}

private final class OutputCell: NSView {
    private let popupButton: MappingPopUpButton?
    private let textField: NSTextField?
    private let rangeControl: MappingRangeControl

    private var onOutputKeyChanged: ((String) -> Void)?
    private var onOutputTextChanged: ((String) -> Void)?
    private var onRangeChanged: ((Float, Float) -> Void)?
    private var outputKeys: [String] = []
    private let hasBlendShapeNames: Bool

    init(
        hasBlendShapeNames: Bool
    ) {
        self.hasBlendShapeNames = hasBlendShapeNames

        let keyControl: NSView
        if hasBlendShapeNames {
            let popupButton = MappingPopUpButton()
            self.popupButton = popupButton
            textField = nil
            keyControl = popupButton
        } else {
            popupButton = nil
            let textField = NSTextField(frame: .zero)
            textField.bezelStyle = .roundedBezel
            self.textField = textField
            keyControl = textField
        }
        rangeControl = MappingRangeControl(symbolName: "figure", keyControl: keyControl) {
            let title = String(localized: .editDrivenPartOfMapping)
            let button = NSButton()
            button.image = NSImage(resource: .catEars)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            return button
        }

        super.init(frame: .zero)

        if hasBlendShapeNames, let popupButton {
            popupButton.target = self
            popupButton.action = #selector(popupButtonChanged)
        }

        rangeControl.setOnRangeChanged { [weak self] min, max in
            self?.onRangeChanged?(min, max)
        }

        if let textField {
            textField.delegate = self
        }

        addSubview(rangeControl)
        rangeControl.fillToParent(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func popupButtonChanged() {
        if let selectedIndex = popupButton?.indexOfSelectedItem, selectedIndex >= 0, selectedIndex < outputKeys.count {
            onOutputKeyChanged?(outputKeys[selectedIndex])
        }
    }

    func configure(
        output: TrackingMappingEntry.OutputKey,
        isEnabled: Bool,
        outputKeys: [String],
        outputKeyTitles: [String],
        onEditAvatarOutput: ((String) -> Void)?,
        onOutputKeyChanged: @escaping (String) -> Void,
        onOutputTextChanged: @escaping (String) -> Void,
        onRangeChanged: @escaping (Float, Float) -> Void
    ) {
        self.onOutputKeyChanged = onOutputKeyChanged
        self.onOutputTextChanged = onOutputTextChanged
        self.onRangeChanged = onRangeChanged

        if hasBlendShapeNames, let popupButton {
            self.outputKeys = outputKeys
            popupButton.configure(titles: outputKeyTitles, selectedIndex: outputKeys.firstIndex(of: output.key))
        } else if let textField, textField.currentEditor() == nil {
            textField.stringValue = output.key
        }

        rangeControl.setIconAction(onEditAvatarOutput.map { edit in { edit(output.key) } })
        rangeControl.configure(
            min: output.rangeMin,
            max: output.rangeMax,
            bounds: output.bounds,
            isEnabled: isEnabled
        )
    }
}

extension OutputCell: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField else { return }
        onOutputTextChanged?(textField.stringValue)
    }
}

private final class FilterCell: NSView {
    private let filterToggle: NSButton
    /// Made when a row with smoothing is first shown, as most of the rows have none
    private var parametersView: FilterParametersView?

    private var onFilterChanged: ((TrackingFilter) -> Void)?
    private var currentFilter: TrackingFilter = .none
    private var lastOneEuro: TrackingFilter = .defaultOneEuro

    init() {
        filterToggle = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        filterToggle.toolTip = String(localized: .smoothing)

        super.init(frame: .zero)

        filterToggle.target = self
        filterToggle.action = #selector(filterToggleChanged)
        filterToggle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(filterToggle)
        NSLayoutConstraint.activate([
            filterToggle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            filterToggle.centerYAnchor.constraint(equalTo: centerYAnchor),
            filterToggle.widthAnchor.constraint(equalToConstant: 18),
            filterToggle.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeParametersView() -> FilterParametersView {
        if let parametersView {
            return parametersView
        }
        let view = FilterParametersView { [weak self] filter in
            guard let self else { return }
            currentFilter = filter
            lastOneEuro = filter
            onFilterChanged?(filter)
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        view.assignContextMenu(menu)
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: filterToggle.trailingAnchor, constant: 6),
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        parametersView = view
        return view
    }

    @objc private func filterToggleChanged() {
        if filterToggle.state == .on {
            if case .none = currentFilter {
                currentFilter = lastOneEuro
            }
        } else {
            if case .oneEuro = currentFilter {
                lastOneEuro = currentFilter
            }
            currentFilter = .none
        }
        updateParameterUI()
        onFilterChanged?(currentFilter)
    }

    private func updateParameterUI() {
        switch currentFilter {
        case .none:
            parametersView?.isHidden = true

        case .oneEuro(let minCutoff, let beta):
            let view = makeParametersView()
            view.isHidden = false
            view.configure(minCutoff: minCutoff, beta: beta)
        }
    }

    func configure(
        filter: TrackingFilter,
        isEnabled: Bool,
        isAdjustable: Bool,
        onFilterChanged: @escaping (TrackingFilter) -> Void
    ) {
        self.onFilterChanged = onFilterChanged
        self.currentFilter = filter
        if case .oneEuro = filter {
            lastOneEuro = filter
            filterToggle.state = .on
        } else {
            filterToggle.state = .off
        }
        updateParameterUI()
        filterToggle.isEnabled = isAdjustable
        parametersView?.isEnabled = isAdjustable
        toolTip = isAdjustable ? nil : String(localized: .trackingMappingAvatarInputNote)
        alphaValue = isEnabled ? 1.0 : 0.5
    }
}

private final class FilterParametersView: NSView {
    @MainActor
    private final class Row {
        let label: NSTextField
        let slider = NSSlider()
        let valueLabel = NSTextField(labelWithString: "")

        var views: [NSView] { [label, slider, valueLabel] }
        var height: CGFloat { views.map(\.intrinsicContentSize.height).max() ?? 0 }

        init(title: LocalizedStringResource) {
            label = NSTextField(labelWithString: String(localized: title))
            label.font = .systemFont(ofSize: 10)
            label.textColor = .secondaryLabelColor

            slider.isContinuous = true
            slider.controlSize = .mini
            slider.minValue = 0
            slider.maxValue = 100

            valueLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            valueLabel.textColor = .secondaryLabelColor
            valueLabel.alignment = .right
        }

        var unit: Float {
            get { simd_clamp(Float(slider.doubleValue) / 100, 0, 1) }
            set {
                slider.doubleValue = Double(simd_clamp(newValue, 0, 1) * 100)
                updateValueLabel()
            }
        }

        func updateValueLabel() {
            let text = String(format: "%.0f%%", slider.doubleValue)
            if valueLabel.stringValue != text {
                valueLabel.stringValue = text
            }
        }
    }

    private static let sliderWidth: CGFloat = 66
    private static let valueWidth: CGFloat = 28
    private static let spacing: CGFloat = 4
    private static let rowSpacing: CGFloat = 2

    private let smoothRow = Row(title: .trackingFilterSmooth)
    private let responseRow = Row(title: .trackingFilterResponse)
    private let onChanged: (TrackingFilter) -> Void

    private var rows: [Row] { [smoothRow, responseRow] }

    init(onChanged: @escaping (TrackingFilter) -> Void) {
        self.onChanged = onChanged
        super.init(frame: .zero)
        for row in rows {
            row.views.forEach(addSubview)
            row.slider.target = self
            row.slider.action = #selector(sliderChanged)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    var isEnabled = true {
        didSet {
            for row in rows {
                row.slider.isEnabled = isEnabled
            }
        }
    }

    func configure(minCutoff: Float, beta: Float) {
        smoothRow.unit = minCutoff
        responseRow.unit = beta
    }

    @objc private func sliderChanged() {
        rows.forEach { $0.updateValueLabel() }
        onChanged(.oneEuro(minCutoff: smoothRow.unit, beta: responseRow.unit))
    }

    override func layout() {
        super.layout()
        let labelWidth = rows.map { ceil($0.label.intrinsicContentSize.width) }.max() ?? 0
        let sliderWidth = max(0, min(Self.sliderWidth, bounds.width - labelWidth - Self.valueWidth - Self.spacing * 2))
        let heights = rows.map(\.height)
        var y = (bounds.height - heights.reduce(0, +) - Self.rowSpacing) / 2
        for (row, height) in zip(rows, heights) {
            var x: CGFloat = 0
            for (view, width) in zip(row.views, [labelWidth, sliderWidth, Self.valueWidth]) {
                let viewHeight = view.intrinsicContentSize.height
                view.frame = view.frame(forAlignmentRect: NSRect(x: x, y: y + (height - viewHeight) / 2, width: width, height: viewHeight))
                x += width + Self.spacing
            }
            y += height + Self.rowSpacing
        }
    }
}
