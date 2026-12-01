#if KUTANA_NATIVE_CANDIDATE
import AuthenticationServices
import SwiftUI

@MainActor
struct KutanaDirectChatScreen: View {
    private typealias Transport = KutanaSupabaseChatTransport
    struct Listing {
        let id: UUID
        let title: String
    }
    let listing: Listing?
    let profileKey: String
    let isCurrentProfile: () -> Bool
    @ObservedObject var identity: KutanaDirectChatSession
    @Environment(\.scenePhase) private var lifecycle
    @State private var activeThread: UUID?
    @State private var threads: [Transport.Thread] = []
    @State private var messages: [Transport.Message] = []
    @State private var draft = ""
    @State private var pending: (id: UUID, body: String)?
    @State private var busy = false
    @State private var error: String?

    private var active: Bool { lifecycle == .active && isCurrentProfile() }
    private var conversation: Bool { activeThread != nil || listing != nil }
    var body: some View {
        NavigationStack {
            List {
                if active {
                    if let session = identity.session {
                        if conversation { chat(session) } else { inbox }
                    } else if identity.working {
                        ProgressView("Connexion…")
                    } else {
                        SignInWithAppleButton(.continue, onRequest: identity.configure) { result in
                            Task { await identity.complete(result, profileKey: profileKey) }
                        }.frame(height: 48)
                    }
                    if let message = error ?? identity.error {
                        Text(message).foregroundStyle(.secondary)
                    }
                    if busy { ProgressView() }
                }
            }
            .navigationTitle(listing?.title ?? (activeThread == nil ? "Messages" : "Conversation"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if listing == nil && activeThread != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Messages") {
                            guard !busy else { return }
                            activeThread = nil
                            messages = []
                            pending = nil
                            draft = ""
                        }
                    }
                }
            }
            .refreshable { await load() }
            .task(id: lifecycle == .active ? profileKey : nil) {
                guard active else { return }
                await identity.restore(profileKey: profileKey)
            }
            .task(id: Refresh(active: active, thread: activeThread, account: identity.session?.user.id)) {
                guard active, identity.session != nil else { return }
                while !Task.isCancelled {
                    await load()
                    do { try await Task.sleep(for: .seconds(12)) } catch { return }
                }
            }
            .onChange(of: lifecycle) { _, state in
                if state != .active { messages = []; threads = [] }
            }
        }
    }

    private struct Refresh: Equatable {
        let active: Bool
        let thread: UUID?
        let account: UUID?
    }

    private var inbox: some View {
        Section {
            if threads.isEmpty { Text("Aucun message pour le moment.") }
            ForEach(threads) { thread in
                Button("Conversation") {
                    messages = []
                    activeThread = thread.id
                }
            }
        }
    }

    private func chat(_ session: Transport.Session) -> some View {
        Group {
            ForEach(messages) { message in
                VStack(alignment: .leading, spacing: 3) {
                    Text(message.senderId == session.user.id ? "Moi" : "Contact")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(message.body).textSelection(.enabled)
                }
            }
            Section {
                TextField("Écrire un message", text: $draft, axis: .vertical)
                    .disabled(pending != nil).lineLimit(1...4)
                Button(pending == nil ? "Envoyer" : "Réessayer l’envoi", systemImage: "arrow.up.circle.fill") {
                    Task { await send() }
                }
                .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func load() async {
        guard active, !busy, let session = identity.session else { return }
        let requested = activeThread
        do {
            if let requested {
                let rows = try await identity.transport.messages(thread: requested, session: session)
                guard !Task.isCancelled, active, requested == activeThread,
                      identity.session?.user.id == session.user.id else { return }
                messages = Array(rows.reversed())
                if let pending, rows.contains(where: { $0.id == pending.id && $0.senderId == session.user.id }) {
                    self.pending = nil
                    draft = ""
                    error = nil
                }
            } else if listing == nil {
                let rows = try await identity.transport.inbox(session: session)
                if !Task.isCancelled, active, activeThread == nil { threads = rows }
            }
        } catch {
            if !Task.isCancelled, active, self.error == nil { self.error = "Les messages ne sont pas disponibles pour le moment." }
        }
    }

    private func send() async {
        guard active, !busy, let session = identity.session else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000, text.utf8.count <= 16000 else {
            error = "Le message est vide ou trop long."
            return
        }
        let operation = pending ?? (UUID(), text)
        pending = operation
        busy = true
        error = nil
        defer { busy = false }
        do {
            let result: Transport.Message
            if let thread = activeThread {
                result = try await identity.transport.send(thread: thread, id: operation.id,
                                                           body: operation.body, session: session)
            } else if let listing {
                result = try await identity.transport.sendFromListing(listing.id, id: operation.id,
                                                                      body: operation.body, session: session)
            } else { return }
            guard !Task.isCancelled, active, identity.session?.user.id == session.user.id else { return }
            if let thread = result.threadId { activeThread = thread }
            if !messages.contains(where: { $0.id == result.id }) { messages.append(result) }
            pending = nil
            draft = ""
        } catch {
            if !Task.isCancelled, active { self.error = "Envoi non confirmé. Tu peux réessayer sans créer de doublon." }
        }
    }
}
#endif
