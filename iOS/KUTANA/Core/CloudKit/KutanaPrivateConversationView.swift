import CloudKit
import SwiftUI

/// Root supplies an account-scoped local thread and a verified contact. An
/// anonymous listing identifier is not a CloudKit recipient and must never
/// be accepted as a substitute.
@MainActor
struct KutanaPrivateConversationView: View {
    struct Recipient {
        let id: CKRecord.ID
        let displayName: String
    }

    struct IncomingPointer: Equatable {
        let rootID: CKRecord.ID
        let shareID: CKRecord.ID
    }

    let account: CKRecord.ID
    let recipient: Recipient? // nil means contact identity is not verified
    let outgoingOperationID: UUID // stable local UUID, not regenerated on reopen
    let incoming: IncomingPointer? // already associated with this exact local thread
    let containerIdentifier: String
    let hasExistingOutgoing: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var receipt: KutanaOutgoingConversationInvitation.Receipt?
    @State private var pair: KutanaConversationPair?
    @State private var rows: [KutanaConversationPair.Entry] = []
    @State private var draft = ""
    @State private var pendingSend: KutanaPrivateConversationWrite.Review?
    @State private var askingToSend = false
    @State private var busy = false
    @State private var linked = false
    @State private var note: String?
    @State private var failure: String?

    init(account: CKRecord.ID, recipient: Recipient?, outgoingOperationID: UUID,
         incoming: IncomingPointer?, hasExistingOutgoing: Bool = false,
         containerIdentifier: String = KutanaCloudCatalogue.identifier) {
        self.account = account
        self.recipient = recipient
        self.outgoingOperationID = outgoingOperationID
        self.incoming = incoming
        self.containerIdentifier = containerIdentifier
        self.hasExistingOutgoing = hasExistingOutgoing
    }

    private var router: KutanaPrivateConversationRoute { .init(containerIdentifier: containerIdentifier) }
    private var inviter: KutanaOutgoingConversationInvitation { .init(containerIdentifier: containerIdentifier) }
    private var container: CKContainer { CKContainer(identifier: containerIdentifier) }

    var body: some View {
        List {
            if !linked && !busy {
                Section {
                    Text("Cette conversation ne peut pas encore être ouverte.")
                        .foregroundStyle(.secondary)
                }
            }

            if scenePhase == .active, linked {
                Section("Messages récents") {
                    if rows.isEmpty {
                        Text("Aucun message récent.").foregroundStyle(.secondary)
                    }
                    ForEach(rows) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(entry.isMine ? "Moi" : recipient?.displayName ?? "Contact",
                                  systemImage: entry.isMine ? "arrow.up" : "arrow.down")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(entry.message.text).textSelection(.enabled)
                            Text(entry.message.sentAt, format: .dateTime.day().month().hour().minute())
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Nouveau message") {
                    TextField("Écrire un message", text: $draft, axis: .vertical)
                        .lineLimit(1...5).disabled(pendingSend != nil || busy)
                    if pendingSend != nil {
                        Button("Vérifier le message", systemImage: "arrow.clockwise") {
                            Task { await refresh() }
                        }
                        .disabled(busy)
                        Button("Réessayer avec le même message") { askingToSend = true }
                            .disabled(busy)
                    } else {
                        Button("Envoyer", systemImage: "arrow.up.circle.fill") { askingToSend = true }
                            .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            if busy { ProgressView("Vérification iCloud…") }
            if let note { Text(note).font(.footnote) }
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle(recipient?.displayName ?? "Conversation privée")
        .toolbar {
            Button("Actualiser", systemImage: "arrow.clockwise") { Task { await refresh() } }
                .disabled(busy || (receipt == nil && !hasExistingOutgoing) || scenePhase != .active)
        }
        .confirmationDialog("Envoyer à \(recipient?.displayName ?? "ce contact") ?", isPresented: $askingToSend,
                            titleVisibility: .visible) {
            Button("Envoyer le message") { Task { await send() } }
        } message: { Text(draft) }
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: incoming) { _, _ in
            rows = []
            pair = nil
            linked = false
            Task { await refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refresh() }
            } else {
                rows = []
                linked = false
            }
        }
    }

    private func refresh() async {
        guard !busy, scenePhase == .active, let recipient, (receipt != nil || hasExistingOutgoing) else { return }
        busy = true
        failure = nil
        defer { busy = false }
        do {
            // Reopen only. Refresh cannot create an invitation implicitly.
            let opened = try await inviter.reopen(operationID: outgoingOperationID,
                                                  expectedAccount: account, verifiedPeer: recipient.id)
            receipt = opened
            try await load(opened, recipient: recipient)
        } catch {
            hideMessages()
            failure = "Impossible de vérifier la conversation privée. Aucun accès n’a été confirmé."
        }
    }

    private func load(_ opened: KutanaOutgoingConversationInvitation.Receipt, recipient: Recipient) async throws {
        guard try await router.currentAccount() == account else {
            throw KutanaPrivateConversationRoute.Rejection.wrongAccount
        }
        guard opened.peerHasAccepted, let pointer = incoming else { hideMessages(); return }
        let received = try await router.openIncoming(rootID: pointer.rootID, shareID: pointer.shareID,
                                                     expectedAccount: account, expectedSender: recipient.id)
        let candidate = try KutanaConversationPair(outgoing: opened.stream, incoming: received,
                                                    expectedAccount: account, expectedPeer: recipient.id)
        let route = router
        let loadedRows = try await candidate.recent(using: .live(container: container)) {
            try await route.currentAccount()
        }
        guard scenePhase == .active, incoming == pointer else { hideMessages(); return }
        pair = candidate
        linked = true
        rows = loadedRows
        if let pendingSend, loadedRows.contains(where: { $0.isMine && $0.message.id == pendingSend.draft.id }) {
            self.pendingSend = nil
            draft = ""
            note = "Message enregistré dans la conversation."
        }
    }

    private func send() async {
        guard !busy, linked, scenePhase == .active, let pair else { return }
        guard let review = pendingSend ?? (try? pair.review(text: draft)) else { failure = "Ce message est vide ou trop long."; return }
        busy = true
        failure = nil
        note = nil
        pendingSend = review
        defer { busy = false }
        do {
            _ = try await pair.send(review, using: .live(container: container), confirmed: true)
            pendingSend = nil
            draft = ""
            note = "Message enregistré dans la conversation."
            if let receipt, let recipient {
                do { try await load(receipt, recipient: recipient) }
                catch {
                    hideMessages()
                    failure = "Le message a été enregistré, mais la liste n’a pas pu être actualisée."
                }
            }
        } catch {
            // A network failure might occur after a write. Do not append a
            // synthetic bubble, claim delivery, or allocate a second ID.
            failure = "iCloud n’a pas confirmé l’envoi. Vérifie la conversation avant de réessayer."
        }
    }

    private func hideMessages() {
        rows = []
        pair = nil
        linked = false
    }
}
