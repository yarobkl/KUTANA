import AuthenticationServices
import Combine
import Foundation
import Security

/// A local Apple sign-in session for the native prototype. The identifier here
/// is not a CloudKit user record ID and never grants access to CloudKit records.
@MainActor
final class KutanaNativeAppleSession: ObservableObject {
    enum State: Equatable {
        case signedOut
        case signedIn
        case temporarilyUnavailable
    }

    @Published private(set) var state: State = .signedOut
    private(set) var profileKey: String?
    private let keychain = SecureTokenStore()
    private let accountKey = "kutana.native.applesignin"
    private var revision = 0

    func restore() async {
        let initialRevision = revision
        guard let data = keychain.load(account: accountKey),
              let identifier = String(data: data, encoding: .utf8), !identifier.isEmpty else {
            profileKey = nil
            state = .signedOut
            return
        }
        do {
            let result = try await ASAuthorizationAppleIDProvider().credentialState(forUserID: identifier)
            guard initialRevision == revision else { return }
            switch result {
            case .authorized:
                profileKey = KutanaLocalAvatar.key(for: identifier)
                state = .signedIn
            case .notFound, .revoked, .transferred:
                signOut()
            @unknown default:
                state = .temporarilyUnavailable
            }
        } catch {
            if initialRevision == revision { state = .temporarilyUnavailable }
        }
    }

    func consume(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  !credential.user.isEmpty else {
                signOut()
                return
            }
            revision += 1
            if keychain.save(Data(credential.user.utf8), account: accountKey) == errSecSuccess {
                let key = KutanaLocalAvatar.key(for: credential.user)
                if let name = credential.fullName, let store = try? KutanaLocalAvatar.system() {
                    // Apple may only share this on initial authorization. Missing or
                    // invalid details never block sign-in and are not retrieved from iCloud.
                    try? store.prefillAppleName(name, for: key)
                }
                profileKey = key
                state = .signedIn
            } else {
                state = .temporarilyUnavailable
            }
        case .failure(let error):
            guard (error as? ASAuthorizationError)?.code != .canceled else { return }
            revision += 1
            state = .temporarilyUnavailable
        }
    }

    func signOut() {
        revision += 1
        keychain.remove(account: accountKey)
        profileKey = nil
        state = .signedOut
    }
}
