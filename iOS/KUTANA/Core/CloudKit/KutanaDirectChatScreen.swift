#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit

@MainActor
struct KutanaDirectChatScreen: View {
    private typealias Transport = KutanaSupabaseChatTransport
    struct Listing {
        let id: UUID
        let title: String
        let city: String
    }
    let listing: Listing?
    let profileKey: String
    let isCurrentProfile: () -> Bool
    @ObservedObject var identity: KutanaDirectChatSession
    var offlineFixture = false
    var showChatProfiles = false
    var notificationThread: UUID? = nil
    var notificationTitle: String? = nil
    var notificationDraft = ""
    var embeddedInTab = false
    var legacyThreadIDs: [UUID] = []
    var openLegacyThread: ((UUID) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var lifecycle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var didApplyAlertRoute = false
    @State private var activeThread: UUID?
    @State private var selectedThreadTitle: String?
    @State private var participantProfile: Transport.ChatProfile?
    @State private var participantKey: ProfileTarget?
    @State private var threads: [Transport.Thread] = []
    @State private var messages: [Transport.Message] = []
    @FocusState private var composing: Bool
    @State private var draft = ""
    @State private var pending: (id: UUID, body: String)?
    @State private var busy = false
    @State private var introVisible = false
    @State private var awaitedSession = false
    @State private var receiptsInFlight: Set<UUID> = []
    @State private var acknowledgedRead: Set<UUID> = []
    @State private var error: String?
    @State private var loadError: String?

    private var active: Bool { lifecycle == .active && isCurrentProfile() }
    private var conversation: Bool { activeThread != nil || listing != nil }
    var body: some View {
        NavigationStack {
            Group {
                if !isCurrentProfile() {
                    ContentUnavailableView("Conversation fermée", systemImage: "lock")
                } else if lifecycle != .active {
                    ContentUnavailableView("Messagerie privée", systemImage: "bubble.left")
                } else if conversation {
                    VStack(spacing: 0) {
                        recipientContext
                        conversationView(identity.session)
                        composer()
                    }
                } else {
                    List {
                        if active {
                            if identity.session != nil { inbox }
                            if embeddedInTab, let openLegacyThread, !legacyThreadIDs.isEmpty {
                                Section("Anciennes conversations") {
                                    ForEach(legacyThreadIDs, id: \.self) { id in
                                        Button("Conversation privée") { openLegacyThread(id) }
                                    }
                                }
                            }
                            if let message = loadError ?? identity.error {
                                Text(message).foregroundStyle(.secondary)
                                Button("Réessayer") {
                                    Task { await identity.restore(profileKey: profileKey); await load() }
                                }
                            }
                        }
                    }
                    .refreshable { await load() }
                }
            }
            .navigationTitle(conversation ? "Discussion" : "Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embeddedInTab {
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
                            selectedThreadTitle = nil
                            messages = []
                            pending = nil
                            awaitedSession = false
                            acknowledgedRead.removeAll()
                            draft = ""
                        }
                    }
                }
            }
            .onAppear {
                guard !didApplyAlertRoute, let notificationThread, isCurrentProfile() else { return }
                didApplyAlertRoute = true
                activeThread = notificationThread
                selectedThreadTitle = notificationTitle
                draft = notificationDraft
                composing = !draft.isEmpty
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
            .task(id: profileTarget) { await loadParticipantProfile() }
            .onChange(of: identity.session?.id) { _, current in
                guard current != nil, awaitedSession, active else { return }
                awaitedSession = false
                Task { await send() }
            }
            .onChange(of: identity.error) { _, issue in
                if awaitedSession, issue != nil {
                    awaitedSession = false
                    error = "Le message est en attente. Réessaie dans un instant."
                }
            }
            .onChange(of: lifecycle) { _, state in
                if state != .active {
                    messages = []; threads = []; participantProfile = nil; participantKey = nil
                    loadError = nil
                }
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
                Button(thread.title ?? "Conversation") {
                    messages = []
                    activeThread = thread.id
                    selectedThreadTitle = thread.title
                }
            }
        }
    }

    private struct ProfileTarget: Hashable {
        let operation: String
        let reference: UUID
        let session: UUID
    }

    private var profileTarget: ProfileTarget? {
        guard showChatProfiles, active, let session = identity.session else { return nil }
        if let listing { return .init(operation: "listing", reference: listing.id, session: session.id) }
        if let activeThread { return .init(operation: "thread", reference: activeThread, session: session.id) }
        return nil
    }

    private func loadParticipantProfile() async {
        participantProfile = nil
        participantKey = nil
        guard let target = profileTarget, let session = identity.session, !offlineFixture else { return }
        let profile = try? await identity.transport.chatProfile(target.operation, reference: target.reference, session: session)
        guard !Task.isCancelled, profileTarget == target, active else { return }
        participantKey = target
        participantProfile = profile
    }

    private var recipientContext: some View {
        let threadTitle = selectedThreadTitle ?? threads.first(where: { $0.id == activeThread })?.title
        let title = listing?.title ?? threadTitle
        let city = listing?.city.trimmingCharacters(in: .whitespacesAndNewlines)
        let role = listing == nil ? "Contact de l’annonce" : "Vendeur de l’annonce"
        let card: Transport.ChatProfile?
        #if targetEnvironment(simulator)
        if offlineFixture, ProcessInfo.processInfo.arguments.contains("-kutanaChatProfileFixture") {
            card = .init(displayName: "Camille de test", avatarJpeg: nil)
        } else {
            card = participantKey == profileTarget ? participantProfile : nil
        }
        #else
        card = participantKey == profileTarget ? participantProfile : nil
        #endif
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                KutanaChatProfileAvatar(photo: card?.avatarJpeg, size: 46)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if let name = card?.displayName {
                        Text(name).font(.headline.weight(.semibold))
                            .accessibilityIdentifier("kutana-chat-recipient-name")
                    }
                    Text(role)
                        .font(card?.displayName == nil ? .subheadline.weight(.semibold) : .footnote)
                        .foregroundStyle(card?.displayName == nil ? Color.primary : Color.secondary)
                        .accessibilityIdentifier("kutana-chat-recipient-role")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let title, !title.isEmpty {
                HStack(spacing: 11) {
                    Image(systemName: "tag.fill")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 34, height: 34)
                        .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ANNONCE").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(title).font(.subheadline.weight(.semibold))
                            .accessibilityLabel("Annonce : \(title)")
                            .accessibilityIdentifier("kutana-chat-context-listing")
                        if let city, !city.isEmpty {
                            Text(city).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }

    private func conversationView(_ session: Transport.Session?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 9) {
                    if messages.isEmpty && pending == nil {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.title2.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                            Text("Commence la conversation")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 48)
                        .opacity(introVisible ? 1 : 0)
                        .offset(y: introVisible || reduceMotion ? 0 : 7)
                        .accessibilityIdentifier("kutana-chat-intro")
                        .onAppear {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { introVisible = true }
                        }
                    }
                    if listing != nil && messages.isEmpty && pending == nil && draft.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            suggestion("Bonjour, cet article est toujours disponible ?", id: "availability")
                            suggestion("Bonjour, ton prix est-il négociable ?", id: "price")
                            suggestion("Bonjour, où peut-on se retrouver pour la remise ?", id: "pickup")
                            suggestion("Bonjour, pourrais-tu m’envoyer d’autres photos ?", id: "photos")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)
                    }
                    if session != nil {
                        ForEach(messages) { note in
                            VStack(alignment: .trailing, spacing: 3) {
                                bubble(note.body, mine: note.mine)
                                if note.mine, let receipt = note.receipt, receipt != .sent {
                                    receiptMark(receipt)
                                }
                            }
                            .id(note.id)
                            .onAppear { if !note.mine { Task { await acknowledgeRead(note) } } }
                        }
                    }
                    if let pending, !messages.contains(where: { $0.id == pending.id }) {
                        VStack(alignment: .trailing, spacing: 3) {
                            bubble(pending.body, mine: true)
                                .opacity(0.82)
                            if error != nil {
                                Label("Non envoyé", systemImage: "exclamationmark.circle")
                                    .font(.caption2.weight(.semibold)).foregroundStyle(.red)
                            }
                        }
                        .id(pending.id)
                        .transition(reduceMotion ? .identity : .offset(y: 12).combined(with: .opacity))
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
            .onChange(of: pending?.id) { _, marker in
                if marker != nil {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                        reader.scrollTo("kutana-chat-latest", anchor: .bottom)
                    }
                }
            }
        }
    }

    private func suggestion(_ message: String, id: String) -> some View {
        Button {
            guard active, !busy, pending == nil, draft.isEmpty else { return }
            draft = message
            composing = true
        } label: {
            Text(message).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("kutana-chat-suggestion-" + id)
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

    private func receiptMark(_ receipt: Transport.Message.Receipt) -> some View {
        HStack(spacing: -3) {
            Image(systemName: "checkmark")
            Image(systemName: "checkmark")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(receipt == .read ? Color.blue : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(receipt == .read ? "Lu" : "Reçu")
    }

    private func acknowledgeRead(_ note: Transport.Message) async {
        guard active, !offlineFixture, !note.mine, let thread = activeThread,
              let current = identity.session, !acknowledgedRead.contains(note.id),
              receiptsInFlight.insert(note.id).inserted else { return }
        defer { receiptsInFlight.remove(note.id) }
        do {
            try await identity.transport.receipt(thread: thread, message: note.id, read: true, session: current)
            if identity.session?.id == current.id { acknowledgedRead.insert(note.id) }
        } catch { }
    }

    private func composer() -> some View {
        VStack(spacing: 8) {
            if let error = error ?? loadError {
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
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: pending == nil ? "arrow.up" : "arrow.clockwise")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 38, height: 38)
                        .background(canSend ? KutanaTheme.primaryActionTint : Color(uiColor: .tertiarySystemFill), in: Circle())
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(pending == nil ? "Envoyer" : "Réessayer l’envoi")
                .accessibilityIdentifier("kutana-chat-send")
            }
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var canSend: Bool {
        !busy && !awaitedSession && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                loadError = nil
                if let pending, rows.contains(where: { $0.id == pending.id && $0.mine }) {
                    self.pending = nil
                    draft = ""
                    error = nil
                }
            } else if let listing {
                let found = try await identity.transport.existingThread(listing: listing.id, session: session)
                if !Task.isCancelled, active, activeThread == nil, identity.session?.id == session.id {
                    loadError = nil
                    activeThread = found
                }
            } else {
                let rows = try await identity.transport.inbox(session: session)
                if !Task.isCancelled, active, activeThread == nil, identity.session?.id == session.id {
                    threads = rows
                    loadError = nil
                }
            }
        } catch Transport.Failure.requestRejected(401) {
            identity.invalidate(session.id)
            await identity.restore(profileKey: profileKey)
        } catch Transport.Failure.requestRejected(404) {
            // The local composer remains visible. An explicit send reports an unavailable contact.
        } catch {
            if !Task.isCancelled, active, requested == activeThread, identity.session?.id == session.id {
                loadError = "Les messages ne sont pas disponibles pour le moment."
            }
        }
    }

    private func send() async {
        guard active, !busy else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000, text.utf8.count <= 16000 else {
            error = "Le message est vide ou trop long."
            return
        }
        let operation = pending ?? (UUID(), text)
        withAnimation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.87)) {
            pending = operation
        }
        error = nil
        guard let session = identity.session else {
            if offlineFixture { return }
            awaitedSession = true
            await identity.restore(profileKey: profileKey)
            if identity.session == nil, identity.error != nil {
                awaitedSession = false
                self.error = "Le message est en attente. Réessaie dans un instant."
            }
            return
        }
        busy = true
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
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                if !messages.contains(where: { $0.id == result.id }) { messages.append(result) }
                pending = nil
                draft = ""
            }
        } catch Transport.Failure.requestRejected(401) {
            guard !Task.isCancelled, active else { return }
            identity.invalidate(session.id)
            await identity.restore(profileKey: profileKey)
            self.error = "Le message est en attente. Tu peux réessayer."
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
