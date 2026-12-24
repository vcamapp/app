import SwiftUI
import VRoidSDK

/// The model's art, replaced by an interactive 3D preview on request. VRoid Hub
/// requires the model's conditions of use to be shown before the model is
/// displayed in 3D, so the request first presents them. The preview download
/// shares the SDK's encrypted cache, so using the model afterwards does not
/// download it again
public struct VRoidHubModelPreviewPane: View {
    let model: VRoidCharacterModel
    @Binding var previewedModel: DecryptedVRoidModel?
    let renderer: VRoidPreviewRenderer
    let download: (VRoidCharacterModel) async throws -> DecryptedVRoidModel
    let onDownloadFailure: (any Error) -> Void

    @State private var isConfirmingConditions = false
    @State private var isLoadingPreview = false
    @State private var previewFailed = false

    /// - Parameters:
    ///   - previewedModel: Kept by the caller so that using the model after a preview skips a second decrypt
    ///   - renderer: Draws the model once it is downloaded
    ///   - onDownloadFailure: Reports why the download failed. The button stays enabled, since a retry
    ///     succeeds once the connection is back
    public init(
        model: VRoidCharacterModel,
        previewedModel: Binding<DecryptedVRoidModel?>,
        renderer: @escaping VRoidPreviewRenderer,
        download: @escaping (VRoidCharacterModel) async throws -> DecryptedVRoidModel,
        onDownloadFailure: @escaping (any Error) -> Void
    ) {
        self.model = model
        _previewedModel = previewedModel
        self.renderer = renderer
        self.download = download
        self.onDownloadFailure = onDownloadFailure
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            if let previewedModel {
                VRoidPreviewView(modelData: previewedModel.data, renderer: renderer) {
                    self.previewedModel = nil
                    previewFailed = true
                }
            } else {
                // Whole-body art must not be cropped; the grid cells keep the filled look
                VRoidHubModelImage(imageSet: model.fullBodyImage ?? model.portraitImage, contentMode: .fit, prefersLargeImage: true)
            }

            if previewedModel == nil {
                previewButton
                    .disabled(isLoadingPreview || previewFailed)
                    .padding(8)
            }
        }
        .sheet(isPresented: $isConfirmingConditions) {
            PreviewConditionsSheet(model: model) {
                isConfirmingConditions = false
                loadPreview()
            }
        }
        .aspectRatio(3 / 4, contentMode: .fit)
    }

    @ViewBuilder
    private var previewButton: some View {
        let button = Button {
            isConfirmingConditions = true
        } label: {
            Group {
                if isLoadingPreview {
                    ProgressView()
                        .controlSize(.small)
                } else if previewFailed {
                    Text(.previewFailed)
                } else {
                    Label {
                        Text(.preview3D)
                    } icon: {
                        Image(systemName: "rotate.3d")
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("vroid_hub_preview_3d")

        if #available(macOS 26.0, iOS 26.0, *) {
            button.buttonStyle(.glass)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    private func loadPreview() {
        isLoadingPreview = true
        Task {
            defer { isLoadingPreview = false }
            do {
                previewedModel = try await download(model)
            } catch {
                onDownloadFailure(error)
            }
        }
    }
}

/// The model's conditions of use, confirmed before the 3D preview downloads and shows the model
private struct PreviewConditionsSheet: View {
    let model: VRoidCharacterModel
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 0
    @State private var buttonsHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    VRoidHubUsageConditionsView(conditions: model.usageConditions)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }

            buttons
                .controlSize(.large)
                .padding()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
        }
        #if os(macOS)
        .frame(width: 420, height: 600)
        #else
        .presentationDetents(contentHeight > 0 ? [.height(contentHeight + buttonsHeight)] : [.large])
        #endif
    }

    @ViewBuilder
    private var buttons: some View {
        #if os(macOS)
        HStack {
            cancelButton
            confirmButton
        }
        #else
        VStack(spacing: 8) {
            confirmButton
            cancelButton
        }
        #endif
    }

    private var cancelButton: some View {
        Button(role: .cancel) {
            dismiss()
        } label: {
            Text(.cancel)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .keyboardShortcut(.cancelAction)
    }

    private var confirmButton: some View {
        Button(action: onConfirm) {
            Label {
                Text(.showPreview3D)
            } icon: {
                Image(systemName: "rotate.3d")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("vroid_hub_show_preview_3d")
    }

    private var header: some View {
        HStack(spacing: 12) {
            VRoidHubModelImage(imageSet: model.portraitImage)
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: model.displayName)
                    .font(.headline)
                    .lineLimit(2)
                Text(.checkUsageConditions)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
