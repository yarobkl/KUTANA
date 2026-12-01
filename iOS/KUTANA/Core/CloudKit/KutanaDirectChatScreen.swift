#if KUTANA_NATIVE_CANDIDATE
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
    var offlineFixture = false
    var usesExistingNavigation = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var lifecycle
    @State private var activeThread: UUID?
    @State private var threads: [Transport.Thread] = []
    @State private var messages: [Transport.Message] = []
    @FocusState private var composing: Bool
    @State private var draft = ""
    @State private var pending: (id: UUID, body: String)?
    @State private var busy = false
    @State private var error: String?

    private var active: Bool { lifecycle == .active && isCurrentProfile() }
    private var conversation: Bool { activeThread != nil || listing != nil }
    var body: some View {
        if usesExistingNavigation { content } else { NavigationStack { content } }
    }

    private var content: some View {
            Group {
                if !isCurrentProfile() {
                    ContentUnavailableView("Conversation fermée", systemImage: "lock")
                } else if lifecycle != .active {
                    ContentUnavailableView("Messagerie privée", systemImage: "bubble.left")
                } else if conversation {
                    conversationView(identity.session)
                } else {
                    List {
                        if active {
                            if identity.session != nil { inbox } else { activation }
                            if let message = error ?? identity.error {
                                Text(message).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .refreshable { await load() }
                }
            }
            .navigationTitle(listing?.title ?? (activeThread == nil ? "Messages" : "Conversation"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !usesExistingNavigation {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Fermer", systemImage: "xmark.circle.fill") { dismiss() }
                            .labelStyle(.iconOnly)
                    }
                }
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
            .task(id: lifecycle == .active ? profileKey : nil) {
                guard active, !offlineFixture else { return }
                await identity.restore(profileKey: profileKey)
            }
            .task(id: Refresh(active: active, thread: activeThread, account: identity.session?.id)) {
                guard active, !offlineFixture, identity.session != nil else { return }
                while !Task.isCancelled {
                    await identity.restore(profileKey: profileKey)
                    await load()
                    do { try await Task.sleep(for: .seconds(12)) } catch { return }
                }
            }
            .onChange(of: lifecycle) { _, state in
                if state != .active { messages = []; threads = [] }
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
                Button(thread.title ?? "Conversation") {
                    messages = []
                    activeThread = thread.id
                }
            }
        }
    }

    private var activation: some View {
        VStack(spacing: 12) {
            if let issue = identity.error {
                Text(issue).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Réessayer") { Task { await identity.restore(profileKey: profileKey) } }
            } else {
                ProgressView("Connexion en arrière-plan…").font(.footnote)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func conversationView(_ session: Transport.Session?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 9) {
                    if messages.isEmpty {
                        if session == nil { activation.padding(.top, 9) }
                        Text("Commence la conversation")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 44)
                    }
                    if session != nil {
                        ForEach(messages) { note in
                            bubble(note.body, mine: note.mine)
                                .id(note.id)
                        }
                    }
                    Color.clear.frame(height: 1).id("kutana-chat-latest")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemBackground))
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.last?.id) { _, last in
                if last != nil { reader.scrollTo("kutana-chat-latest", anchor: .bottom) }
            }
            .onChange(of: composing) { _, focused in
                if focused { reader.scrollTo("kutana-chat-latest", anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composer(isReady: session != nil)
        }
        .accessibilityIdentifier("kutana-direct-conversation")
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        HStack(spacing: 0) {
            if mine { Spacer(minLength: 44) }
            Text(text)
                .font(.body)
                .foregroundStyle(mine ? Color.white : Color.primary)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(mine ? Color.accentColor : Color(uiColor: .secondarySystemBackground), in: Capsule())
                .textSelection(.enabled)
                .accessibilityLabel((mine ? "Toi : " : "Contact : ") + text)
            if !mine { Spacer(minLength: 44) }
        }
    }

    private func composer(isReady: Bool) -> some View {
        VStack(spacing: 8) {
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.vertical, 9)
                    .padding(.leading, 14)
                    .focused($composing)
                    .disabled(pending != nil)
                    .accessibilityIdentifier("kutana-chat-compose")
                if busy {
                    ProgressView().frame(width: 44, height: 44)
                } else {
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: pending == nil ? "arrow.up.circle.fill" : "arrow.clockwise.circle.fill")
                            .font(.system(size: 30))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(canSend(isReady) ? Color.accentColor : Color.secondary)
                    .disabled(!canSend(isReady))
                    .accessibilityLabel(pending == nil ? "Envoyer" : "Réessayer l’envoi")
                    .accessibilityIdentifier("kutana-chat-send")
                }
            }
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func canSend(_ ready: Bool) -> Bool {
        ready && !busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func load() async {
        guard active, !busy, let session = identity.session else { return }
        let requested = activeThread
        do {
            if let requested {
                let rows = try await identity.transport.messages(thread: requested, session: session)
                guard !Task.isCancelled, active, requested == activeThread,
                      identity.session?.id == session.id else { return }
                messages = Array(rows.reversed())
                if let pending, rows.contains(where: { $0.id == pending.id && $0.mine }) {
                    self.pending = nil
                    draft = ""
                    error = nil
                }
            } else if let listing {
                let found = try await identity.transport.existingThread(listing: listing.id, session: session)
                if !Task.isCancelled, active, activeThread == nil, identity.session?.id == session.id {
                    activeThread = found
                }
            } else {
                let rows = try await identity.transport.inbox(session: session)
                if !Task.isCancelled, active, activeThread == nil { threads = rows }
            }
        } catch Transport.Failure.requestRejected(401) {
            identity.invalidate(session.id)
            await identity.restore(profileKey: profileKey)
        } catch Transport.Failure.requestRejected(404) {
            // The local composer remains visible. An explicit send reports an unavailable contact.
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
            guard !Task.isCancelled, active, identity.session?.id == session.id else { return }
            if let thread = result.threadId { activeThread = thread }
            if !messages.contains(where: { $0.id == result.id }) { messages.append(result) }
            pending = nil
            draft = ""
        } catch Transport.Failure.requestRejected(401) {
            guard !Task.isCancelled, active else { return }
            identity.invalidate(session.id)
            await identity.restore(profileKey: profileKey)
            self.error = "Session renouvelée. Ton brouillon est conservé."
        } catch Transport.Failure.requestRejected(404) {
            guard !Task.isCancelled, active else { return }
            pending = nil
            self.error = listing != nil
                ? "Cette annonce ou ce contact n’est plus disponible. Ton brouillon est conservé."
                : "Cette conversation n’est plus disponible."
        } catch {
            if !Task.isCancelled, active { self.error = "Envoi non confirmé. Tu peux réessayer sans créer de doublon." }
        }
    }
}
#endif
