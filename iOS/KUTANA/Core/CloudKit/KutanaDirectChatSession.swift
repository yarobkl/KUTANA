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
    private struct Opening {
        let id = UUID()
        let task: Task<Transport.Session, any Error>
    }
    private var opening: Opening?

    init(transport: Transport) { self.transport = transport }

    func restore(profileKey: String) async {
        guard !Task.isCancelled else { return }
        if profile != profileKey {
            clear(profileKey: profile)
            profile = profileKey
        }
        guard (session?.validUntil ?? .distantPast) <= Date().addingTimeInterval(60) else { return }
        let current = revision
        let attempt: Opening
        if let opening {
            attempt = opening
        } else {
            let client = transport
            attempt = Opening(task: Task { try await client.signInSilently() })
            opening = attempt
            working = true
            error = nil
        }
        let result = await attempt.task.result
        guard revision == current, profile == profileKey, opening?.id == attempt.id else { return }
        opening = nil
        working = false
        switch result {
        case .success(let opened): session = opened
        case .failure:
            error = "Messages est temporairement indisponible. Vérifie ta connexion et ton compte iCloud."
        }
    }

    func acknowledgeDelivery(profileKey: String) async {
        await restore(profileKey: profileKey)
        guard !Task.isCancelled, profile == profileKey, let current = session else { return }
        do {
            let recent = try await transport.inbox(session: current)
            for thread in recent {
                guard !Task.isCancelled, profile == profileKey, session?.id == current.id else { return }
                if let incomingId = thread.incomingId {
                    do {
                        try await transport.receipt(thread: thread.id, message: incomingId, read: false, session: current)
                    } catch Transport.Failure.requestRejected(401) {
                        invalidate(current.id)
                        return
                    } catch {
                        // An unavailable or stale conversation must not stop acknowledgements
                        // for the remaining independently verified threads.
                    }
                }
            }
        } catch Transport.Failure.requestRejected(401) {
            invalidate(current.id)
        } catch { }
    }

    func invalidate(_ id: UUID) {
        if session?.id == id { session = nil }
    }

    func clear(profileKey previousKey: String?) {
        revision += 1
        opening?.task.cancel()
        opening = nil
        session = nil
        working = false
        error = nil
        profile = nil
    }
}
#endif
