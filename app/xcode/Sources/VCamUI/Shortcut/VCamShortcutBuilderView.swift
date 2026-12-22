import SwiftUI
import VCamEntity
import VCamBridge
import VCamData

public struct VCamShortcutBuilderView: View {
    public init(shortcut: VCamShortcut) {
        self._shortcut = State(initialValue: shortcut)
    }

    @State private var shortcut: VCamShortcut

    public var body: some View {
        HSplitView {
            List {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 0) {
                        TextField(text: $shortcut.title) {
                            Text(.title)
                        }
                        .textFieldStyle(.roundedBorder)

                        VCamShortcutKeyField(shortcutKey: $shortcut.shortcutKey)
                            .padding(.trailing, 8)
                    }

                    VCamShortcutKeyWarning(shortcut: shortcut)
                }

                // Bound by ID, not by position: a picker in a deleted row can still write while the removal animates
                ForEach(shortcut.configurations) { configuration in
                    VStack(spacing: 0) {
                        VCamShortcutBuilderActionItemView(shortcutID: shortcut.id, configuration: configurationBinding(configuration)) {
                            configuration.deleteResources(in: shortcut)
                            shortcut.configurations.remove(byId: configuration.id)
                        }

                        if shortcut.configurations.last?.id != configuration.id {
                            Image(systemName: "chevron.compact.down")
                                .resizable()
                                .frame(width: 16, height: 8)
                                .padding(.top, 8)
                                .opacity(0.5)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .onMove { offsets, destination in
                    shortcut.configurations.move(fromOffsets: offsets, toOffset: destination)
                }
                .listRowSeparator(.hidden)
            }
            .layoutPriority(1)
            .frame(minWidth: 280)

            VStack(spacing: 0) {
                Text(.action)
                    .bold()
                    .padding()
                List(AnyVCamActionConfiguration.templates) { action in
                    Button {
                        addAction(action)
                    } label: {
                        HStack {
                            action.icon
                            Text(action.name)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                    .background(.regularMaterial)
                    .cornerRadiusConcentric(4)
                    .listRowSeparator(.hidden)
                }
            }
            .frame(minWidth: 180)
        }
        .onChange(of: shortcut) { _, newValue in
            VCamShortcutManager.shared.update(newValue)
        }
        .frame(minWidth: 540, minHeight: 200)
    }

    private func addAction(_ template: AnyVCamActionConfiguration) {
        withAnimation {
            var configuration = template
            configuration.id = UUID()
            shortcut.configurations.append(configuration)
        }
    }

    private func configurationBinding(_ configuration: AnyVCamActionConfiguration) -> Binding<AnyVCamActionConfiguration> {
        let id = configuration.id
        return Binding {
            shortcut.configurations[id: id] ?? configuration
        } set: {
            shortcut.configurations[id: id] = $0
        }
    }
}

struct VCamShortcutBuilderActionItemView: View {
    let shortcutID: UUID
    @Binding var configuration: AnyVCamActionConfiguration

    let onDelete: () -> Void

    var body: some View {
        GroupBox {
            VStack {
                HStack {
                    configuration.icon
                    Text(configuration.name)
                        .bold()
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topTrailing) {
                    Button {
                        withAnimation {
                            onDelete()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .resizable()
                            .scaledToFit()
                            .opacity(0.5)
                            .frame(width: 8)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                VCamShortcutBuilderActionItemEditView(shortcutID: shortcutID, configuration: $configuration)
                    .padding([.horizontal, .bottom], 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct VCamShortcutBuilderActionItemEditView: View {
    let shortcutID: UUID
    @Binding var configuration: AnyVCamActionConfiguration

    var body: some View {
        switch configuration {
        case let .emoji(configuration):
            VCamActionEditorEmojiPicker(emoji: .init(configuration, keyPath: \.emoji, to: $configuration))
        case let .message(configuration):
            VCamActionEditorTextField(value: .init(configuration, keyPath: \.text, to: $configuration))
        case let .motion(configuration):
            VCamActionEditorMotionPicker(motionID: .init(configuration, keyPath: \.motionID, to: $configuration))
        case let .blendShape(configuration):
            VCamActionEditorPicker(item: .init(configuration, keyPath: \.blendShape, to: $configuration), items: UniState.shared.expressions.map(\.name), displayName: { $0 })
        case let .wait(configuration):
            VCamActionEditorDurationField(value: .init(configuration, keyPath: \.duration, to: $configuration))
        case .resetCamera:
            EmptyView()
        case let .loadScene(configuration):
            VCamActionEditorPicker(item: .init(configuration, keyPath: \.sceneId, to: $configuration), items: SceneManager.shared.scenes, mapValue: \.id, displayName: \.localizedDisplayName)
        case let .accessory(configuration):
            VCamActionEditorAccessoryPicker(
                accessoryID: .init(configuration, keyPath: \.accessoryID, to: $configuration),
                operation: .init(configuration, keyPath: \.operation, to: $configuration)
            )
        case let .appleScript(configuration):
            VCamActionEditorCodeEditor(id: shortcutID, actionId: configuration.id, name: AnyVCamActionConfiguration.scriptName)
        }
    }
}

private extension Binding {
    init<Configuration: VCamActionConfiguration>(_ configuration: Configuration, keyPath: WritableKeyPath<Configuration, Value>, to: Binding<AnyVCamActionConfiguration>) {
        let keyPathBox = KeyPathBox(keyPath)
        self.init {
            configuration[keyPath: keyPathBox.keyPath]
        } set: {
            var configuration = configuration
            configuration[keyPath: keyPathBox.keyPath] = $0
            to.wrappedValue = configuration.erased()
        }
    }
}

private final class KeyPathBox<Root, Value>: @unchecked Sendable {
    let keyPath: WritableKeyPath<Root, Value>

    init(_ keyPath: WritableKeyPath<Root, Value>) {
        self.keyPath = keyPath
    }
}

private struct VCamShortcutKeyWarning: View {
    let shortcut: VCamShortcut

    var body: some View {
        if VCamShortcutManager.shared.unavailableHotKeyShortcutIDs.contains(shortcut.id) {
            Text(.shortcutKeyUnavailable)
                .foregroundStyle(.red)
                .font(.footnote)
        } else if shortcut.shortcutKey?.keyCombination.isCommonAppShortcut == true {
            Text(.shortcutKeyOverridesOtherApps)
                .foregroundStyle(.secondary)
                .font(.footnote)
        }
    }
}

extension VCamShortcutBuilderView: MacWindow {
    public var windowTitle: String {
        String(localized: .createShortcut)
    }

    public func configureWindow(_ window: NSWindow) -> NSWindow {
        window.level = .floating
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        return window
    }
}

#Preview {
    VCamShortcutBuilderView(shortcut: .create(configurations: [
        .emoji(configuration: .default),
        .appleScript(configuration: .default)
    ]))
}
