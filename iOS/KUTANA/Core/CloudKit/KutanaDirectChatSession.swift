#if KUTANA_NATIVE_CANDIDATE
import Combine
import Foundation

@MainActor
final class KutanaDirectChatSession: ObservableObject {
    typealias Transport = KutanaSupabaseChatTransport
    @Published private(set) var session: Transport.Session?
    @Published private(set) var working = false
    @Published private(set) var error: String?
    let transport: Transport
    private var profile: String?
    private var revision = 0

    init(transport: Transport) { self.transport = transport }

    func restore(profileKey: String) async {
        if profile != profileKey {
            clear(profileKey: profile)
            profile = profileKey
        }
        guard !working, (session?.validUntil ?? .distantPast) <= Date().addingTimeInterval(60) else { return }
        let current = revision
        working = true
        error = nil
        defer { if revision == current { working = false } }
        do {
            let opened = try await transport.signInSilently()
            guard !Task.isCancelled, revision == current, profile == profileKey else { return }
            session = opened
        } catch {
            if !Task.isCancelled, revision == current {
                self.error = "Messages est temporairement indisponible. Vérifie ta connexion et ton compte iCloud."
            }
        }
    }

    func invalidate(_ id: UUID) {
        if session?.id == id { session = nil }
    }

    func clear(profileKey previousKey: String?) {
        revision += 1
        session = nil
        working = false
        error = nil
        profile = nil
    }
}
#endif
