import SwiftUI
import VRoidSDK

/// The model's art, replaced by an interactive 3D preview on request. The preview
/// download shares the SDK's encrypted cache, so using the model afterwards does
/// not download it again
public struct VRoidHubModelPreviewPane: View {
    let model: VRoidCharacterModel
    @Binding var previewedModel: DecryptedVRoidModel?
    let download: (VRoidCharacterModel) async throws -> DecryptedVRoidModel
    let onDownloadFailure: (any Error) -> Void

    @State private var isLoadingPreview = false
    @State private var previewFailed = false

    /// - Parameters:
    ///   - previewedModel: Kept by the caller so that using the model after a preview skips a second decrypt
    ///   - onDownloadFailure: Reports why the download failed. The button stays enabled, since a retry
    ///     succeeds once the connection is back
    public init(
        model: VRoidCharacterModel,
        previewedModel: Binding<DecryptedVRoidModel?>,
        download: @escaping (VRoidCharacterModel) async throws -> DecryptedVRoidModel,
        onDownloadFailure: @escaping (any Error) -> Void
    ) {
        self.model = model
        _previewedModel = previewedModel
        self.download = download
        self.onDownloadFailure = onDownloadFailure
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            if let previewedModel {
                VRoidPreviewView(modelData: previewedModel.data) {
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
    }

    @ViewBuilder
    private var previewButton: some View {
        let button = Button {
            loadPreview()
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
