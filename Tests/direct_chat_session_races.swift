import Foundation

// Compile only with the production session state machine, never the app target.
// No CloudKit, Supabase, or Apple credential is needed.
struct KutanaSupabaseChatTransport: Sendable {
    enum Failure: Error { case requestRejected(Int) }
    struct Session: Sendable {
        let id = UUID()
        let validUntil = Date().addingTimeInterval(900)
    }
    struct Thread: Sendable {
        let id: UUID
        let incomingId: UUID?
    }
    let handshake: HandshakeFixture
    func signInSilently() async throws -> Session { await handshake.open() }
    func inbox(session: Session) async throws -> [Thread] { [] }
    func receipt(thread: UUID, message: UUID, read: Bool, session: Session) async throws {}
}

actor HandshakeFixture {
    private var waiting: [CheckedContinuation<KutanaSupabaseChatTransport.Session, Never>] = []
    private(set) var started = 0

    func open() async -> KutanaSupabaseChatTransport.Session {
        started += 1
        return await withCheckedContinuation { waiting.append($0) }
    }

    func waitUntilStarted(_ count: Int) async throws {
        for _ in 0..<100 {
            if started >= count { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw CheckFailure.handshakeMissing
    }

    func finishNext() -> KutanaSupabaseChatTransport.Session {
        precondition(!waiting.isEmpty)
        let grant = KutanaSupabaseChatTransport.Session()
        waiting.removeFirst().resume(returning: grant)
        return grant
    }
}
enum CheckFailure: Error { case handshakeMissing }

@main @MainActor
struct DirectChatSessionRaces {
    static func main() async throws {
        let fixture = HandshakeFixture()
        let identity = KutanaDirectChatSession(transport: .init(handshake: fixture))

        let background = Task { await identity.restore(profileKey: "profile-A"); return identity.session?.id }
        try await fixture.waitUntilStarted(1)
        let notification = Task { await identity.restore(profileKey: "profile-A"); return identity.session?.id }
        try await Task.sleep(for: .milliseconds(35))
        let requests = await fixture.started
        precondition(requests == 1, "Foreground polling and notification must share the same handshake")
        let first = await fixture.finishNext()
        let backgroundID = await background.value
        let notificationID = await notification.value
        precondition(backgroundID == first.id && notificationID == first.id, "Both callers must wait until the grant is usable")

        identity.invalidate(first.id)
        let former = Task { await identity.restore(profileKey: "profile-A"); return identity.session?.id }
        try await fixture.waitUntilStarted(2)
        identity.clear(profileKey: "profile-A")
        let new = Task { await identity.restore(profileKey: "profile-B"); return identity.session?.id }
        try await fixture.waitUntilStarted(3)
        _ = await fixture.finishNext()
        let discarded = await former.value
        precondition(discarded == nil, "A completed grant from the former account must stay discarded")
        let second = await fixture.finishNext()
        let secondID = await new.value
        precondition(secondID == second.id && identity.session?.id == second.id)
        print("Shared chat handshakes and invalidation on account switch passed")
    }
}
