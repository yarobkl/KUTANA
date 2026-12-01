#if KUTANA_NATIVE_CANDIDATE
import AuthenticationServices
import CloudKit
import Combine
import Foundation
import Security

@MainActor
final class KutanaDirectChatSession: ObservableObject {
    typealias Transport = KutanaSupabaseChatTransport
    @Published private(set) var session: Transport.Session?
    @Published private(set) var working = false
    @Published private(set) var error: String?
    let transport: Transport
    private let store = SecureTokenStore()
    private var profile: String?
    private var nonce: Transport.Nonce?
    private var revision = 0

    init(transport: Transport) { self.transport = transport }

    func configure(_ request: ASAuthorizationAppleIDRequest) {
        nonce = try? Transport.Nonce.make()
        request.nonce = nonce?.encoded
    }

    /// Scoped to the account that is already signed in to KUTANA.
    func complete(_ result: Result<ASAuthorization, any Error>, profileKey: String) async {
        defer { nonce = nil }
        guard !working,
              case .success(let authorization) = result,
              let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let jwt = credential.identityToken,
              let nonce,
              KutanaLocalAvatar.key(for: credential.user) == profileKey else {
            error = "Utilise le même compte Apple que dans KUTANA."
            return
        }
        let current = revision
        working = true
        error = nil
        defer { working = false }
        do {
            let opened = try await transport.signIn(appleIdentityToken: jwt, nonce: nonce)
            try await transport.bindCloudKit(session: opened)
            guard !Task.isCancelled, revision == current else { return }
            try save(opened, key: profileKey)
        } catch {
            if revision == current { self.error = "Impossible d’activer la messagerie pour ce compte pour le moment." }
        }
    }

    func restore(profileKey: String) async {
        guard !working, session == nil,
              let data = store.load(account: account(profileKey)),
              let saved = try? JSONDecoder().decode(Transport.Session.self, from: data) else { return }
        let current = revision
        working = true
        defer { working = false }
        do {
            let fresh = try await transport.refresh(session: saved)
            guard !Task.isCancelled, revision == current else { return }
            try save(fresh, key: profileKey)
        } catch let failure as Transport.Failure {
            if revision == current,
               case .requestRejected(let code) = failure, [400, 401, 403].contains(code) {
                store.remove(account: account(profileKey))
            }
        } catch {}
    }

    func clear(profileKey previousKey: String?) {
        revision += 1
        if let key = previousKey ?? profile { store.remove(account: account(key)) }
        session = nil
        nonce = nil
        error = nil
        profile = nil
    }

    private func account(_ key: String) -> String { "kutana.chat.v1." + key }
    private func save(_ value: Transport.Session, key: String) throws {
        let data = try JSONEncoder().encode(value)
        guard store.save(data, account: account(key)) == errSecSuccess else { throw Transport.Failure.identity }
        profile = key
        session = value
    }
}
#endif
