import SwiftUI
import VCamVRoidHubCore
import VRoidSDK

struct VRoidHubModelDetailView: View {
    let client: VRoidHubClient
    let modelID: String
    let summary: VRoidCharacterModel?
    let onFinished: () -> Void

    @State private var detail: VRoidCharacterModelDetail?
    @State private var loadFailed = false
    @State private var useModelFailed = false
    @State private var useModelErrorMessage = ""
    /// Kept so that using the model after a 3D preview skips a second decrypt
    @State private var previewedModel: DecryptedVRoidModel?

    private var model: VRoidCharacterModel? {
        detail?.characterModel ?? summary
    }

    private var modelLoader: VRoidHubModelLoader? { VRoidHub.modelLoader }

    var body: some View {
        Group {
            if let model {
                content(model: model)
            } else if loadFailed {
                VRoidHubLoadFailedView {
                    await load()
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await load() }
    }

    private func content(model: VRoidCharacterModel) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VRoidHubModelPreviewPane(
                model: model,
                previewedModel: $previewedModel,
                download: { try await client.decryptedModel($0) },
                onDownloadFailure: showFailure
            )
                .aspectRatio(3 / 4, contentMode: .fit)
                .frame(maxWidth: 560, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 12) {
                VRoidHubModelHeader(model: model)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let description = detail?.description, !description.isEmpty {
                            Text(verbatim: description)
                                .font(.callout)
                                .textSelection(.enabled)
                        }

                        VRoidHubUsageConditionsView(conditions: model.usageConditions)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)

                HStack {
                    Spacer()

                    Button {
                        useModel(model)
                    } label: {
                        if modelLoader?.isLoading == true {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(.useThisModel)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(modelLoader?.isLoading ?? true)
                }
            }
        }
        .padding()
        .alert(.useModelFailed, isPresented: $useModelFailed) {} message: {
            Text(verbatim: useModelErrorMessage)
        }
    }

    private func useModel(_ model: VRoidCharacterModel) {
        guard let modelLoader else { return }
        Task {
            do {
                if let previewedModel {
                    try await modelLoader.useModel(preloaded: previewedModel)
                } else {
                    // Prefer the fetched detail so the latest model version is downloaded
                    let downloadable: any VRoidCharacterModelDownloadable = detail ?? model
                    try await modelLoader.useModel(downloadable)
                }
                onFinished()
            } catch {
                showFailure(error)
            }
        }
    }

    /// The server decides whether this model can be used; show its reason when given
    private func showFailure(_ error: any Error) {
        if case VRoidHubError.api(_, let message) = error {
            useModelErrorMessage = message
        } else {
            useModelErrorMessage = ""
        }
        useModelFailed = true
    }

    private func load() async {
        loadFailed = false
        do {
            detail = try await client.characterModel(id: modelID)
        } catch {
            loadFailed = true
        }
    }
}
