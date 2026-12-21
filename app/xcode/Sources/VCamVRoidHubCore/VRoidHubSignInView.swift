import SwiftUI
import VRoidSDK

public struct VRoidHubSignInView: View {
    let session: VRoidHubSession
    /// Called when a sign-in attempt ends, with the error unless it succeeded
    let onFinished: ((any Error)?) -> Void

    @State private var signInFailed = false

    public init(session: VRoidHubSession, onFinished: @escaping ((any Error)?) -> Void = { _ in }) {
        self.session = session
        self.onFinished = onFinished
    }

    private var isSigningIn: Bool {
        if case .signingIn = session.phase { return true }
        return false
    }

    public var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text(.vroidHubSignInDescription)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Button {
                signIn()
            } label: {
                if isSigningIn {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text(.signInToVRoidHub)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSigningIn)
            .accessibilityIdentifier("vroid_hub_sign_in")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert(Text(.signInFailed), isPresented: $signInFailed) {}
    }

    private func signIn() {
        Task {
            do {
                try await session.signIn()
                onFinished(nil)
            } catch {
                // Closing the browser is not worth an alert
                if case VRoidHubError.authenticationCancelled = error {} else {
                    signInFailed = true
                }
                onFinished(error)
            }
        }
    }
}
