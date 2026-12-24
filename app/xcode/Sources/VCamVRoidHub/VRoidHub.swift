import SwiftUI
import VCamData
import VCamEntity
import VCamLogger
import VCamVRoidHubCore
import VRoidSDK

/// The API credential, the model install pipeline and the renderer of the 3D
/// preview are injected at startup from outside the open source modules; until
/// then the feature is unavailable and the UI entry points should be hidden.
@MainActor
public enum VRoidHub {
    /// Loads decrypted model data into the running app
    public typealias ModelInstaller = (_ data: Data, _ reference: VRoidHubModelReference) async throws -> Void

    private struct Integration {
        let credential: VRoidCredential
        let installModel: ModelInstaller
        let previewRenderer: VRoidPreviewRenderer
    }

    private static var integration: Integration?
    private static var sharedClient: VRoidHubClient?
    private static var sharedModelLoader: VRoidHubModelLoader?

    public static var isAvailable: Bool { integration != nil }

    public static func configure(
        clientID: String,
        clientSecret: String,
        installModel: @escaping ModelInstaller,
        previewRenderer: @escaping VRoidPreviewRenderer
    ) {
        integration = Integration(
            credential: VRoidCredential(clientID: clientID, clientSecret: clientSecret),
            installModel: installModel,
            previewRenderer: previewRenderer
        )
    }

    /// The single client of the app: the SDK coalesces concurrent downloads and
    /// token refreshes per instance, so browsing and restoring must share one
    static var client: VRoidHubClient? {
        guard let integration else { return nil }
        if let sharedClient { return sharedClient }
        let client = VRoidHubClient(configuration: VRoidHubConfiguration(
            credential: integration.credential,
            // The URI registered on the VRoid Hub application settings page;
            // the SDK rewrites the port at runtime
            callback: .loopbackServer(redirectURI: URL(string: "http://127.0.0.1")!)
        ))
        sharedClient = client
        return client
    }

    /// Shared so that a launch restore and a user's selection never install at once
    static var modelLoader: VRoidHubModelLoader? {
        guard let integration, let client else { return nil }
        if let sharedModelLoader { return sharedModelLoader }
        let loader = VRoidHubModelLoader(client: client, installModel: integration.installModel)
        sharedModelLoader = loader
        return loader
    }

    /// Draws a model with the injected renderer
    static func makePreview(_ configuration: VRoidPreviewConfiguration) -> AnyView {
        integration?.previewRenderer(configuration) ?? AnyView(EmptyView())
    }

    /// Decrypts the VRoid Hub model currently in use into memory without ever
    /// writing a plaintext file. Returns nil when the current avatar is not from VRoid
    /// Hub or the session cannot be restored; restoring the session verifies
    /// the account over the network, the model itself resolves from the
    /// encrypted cache while its license is valid
    public static func currentModelData() async throws -> Data? {
        guard let client, let reference = VRoidHubModelReference.lastUsed else { return nil }
        guard try await client.restoreSession() != nil else { return nil }
        return try await client.decryptedModel(reference).data
    }

    /// Whether a VRoid Hub model will be installed right after launch; see `LaunchAvatarRestore`
    public static var hasPendingRestore: Bool {
        integration != nil && VRoidHubModelReference.lastUsed != nil
    }

    /// Reloads the last used VRoid Hub model through the SDK's encrypted cache,
    /// giving up on any failure — signing in again or reselecting the model recovers.
    /// `LaunchAvatarRestore` guarantees this runs at most once per launch
    public static func restoreLastModelOnLaunch() {
        guard let client, let modelLoader, let reference = VRoidHubModelReference.lastUsed else { return }

        Task {
            do {
                guard try await client.restoreSession() != nil else { return }
                try await modelLoader.useModel(reference)
                Logger.log("Restored the last VRoid Hub model")
            } catch {
                Logger.log("VRoid Hub model restoration failed: \(error)")
            }
        }
    }
}
