import CloudKit
import SwiftUI
import UIKit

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
    let onOutgoingPrepared: (UUID) -> Void
    let shortcut: KutanaConversationShortcut?
    let onPendingWrite: (KutanaPrivateConversationWrite.Review?) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var receipt: KutanaOutgoingConversationInvitation.Receipt?
    @State private var pair: KutanaConversationPair?
    @State private var rows: [KutanaConversationPair.Entry] = []
    @State private var draft = ""
    @State private var pendingSend: KutanaPrivateConversationWrite.Review?
    @State private var askingForInvitation = false
    @State private var askingToSend = false
    @State private var busy = false
    @State private var linked = false
    @State private var contactChecked = false
    @State private var handoff: PrivateHandoff?
    @State private var note: String?
    @State private var failure: String?

    init(account: CKRecord.ID, recipient: Recipient?, outgoingOperationID: UUID,
         incoming: IncomingPointer?, hasExistingOutgoing: Bool = false,
         containerIdentifier: String = KutanaCloudCatalogue.identifier,
         shortcut: KutanaConversationShortcut? = nil,
         pendingWrite: KutanaPrivateConversationWrite.Review? = nil,
         onPendingWrite: @escaping (KutanaPrivateConversationWrite.Review?) -> Void = { _ in },
         onOutgoingPrepared: @escaping (UUID) -> Void = { _ in }) {
        self.account = account
        self.recipient = recipient
        self.outgoingOperationID = outgoingOperationID
        self.incoming = incoming
        self.containerIdentifier = containerIdentifier
        self.hasExistingOutgoing = hasExistingOutgoing
        self.onOutgoingPrepared = onOutgoingPrepared
        self.shortcut = shortcut
        self.onPendingWrite = onPendingWrite
        _pendingSend = State(initialValue: pendingWrite)
        _draft = State(initialValue: pendingWrite?.draft.text ?? "")
    }

    private var router: KutanaPrivateConversationRoute { .init(containerIdentifier: containerIdentifier) }
    private var inviter: KutanaOutgoingConversationInvitation { .init(containerIdentifier: containerIdentifier) }
    private var container: CKContainer { CKContainer(identifier: containerIdentifier) }

    var body: some View {
        List {
            if let recipient {
                Section("Invitation iCloud privée") {
                    Text("Seul le compte iCloud de ce contact peut ouvrir l’invitation.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let receipt, scenePhase == .active, contactChecked {
                        Button("Partager l’invitation privée", systemImage: "square.and.arrow.up") {
                            Task { await share() }
                        }
                        .disabled(busy)
                        Text("Choisis \(recipient.displayName) dans Messages ou Mail. KUTANA n’envoie rien à ta place.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if !receipt.peerHasAccepted {
                            Text("iCloud n’a pas encore confirmé l’acceptation de l’invitation.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if !linked {
                            Text("Pour discuter dans les deux sens, associe l’invitation de retour à cette conversation.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        Button("Préparer l’invitation privée") { askingForInvitation = true }
                            .disabled(busy || scenePhase != .active)
                    }
                }
            } else {
                Section {
                    Text("Connecte d’abord cette conversation à un contact iCloud vérifié. Une annonce publique ne suffit pas à identifier le destinataire.")
                        .font(.footnote)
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
                    if let shortcut, pendingSend == nil {
                        Button(shortcut.title, systemImage: "text.bubble") { draft = shortcut.apply(to: draft) }
                            .disabled(busy || !draft.isEmpty)
                            .accessibilityIdentifier("kutana-contextual-message-shortcut")
                            .accessibilityHint("Remplit le brouillon. Rien n’est envoyé.")
                    }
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
        .confirmationDialog("Créer une invitation privée ?", isPresented: $askingForInvitation,
                            titleVisibility: .visible) {
            Button("Préparer l’invitation") { Task { await prepare() } }
        } message: {
            Text("L’accès sera réservé à \(recipient?.displayName ?? "ce contact"). Aucun message ne sera envoyé.")
        }
        .confirmationDialog("Envoyer à \(recipient?.displayName ?? "ce contact") ?", isPresented: $askingToSend,
                            titleVisibility: .visible) {
            Button("Envoyer le message") { Task { await send() } }
        } message: { Text(draft) }
        .sheet(item: $handoff) { item in KutanaPrivateLinkActivityView(url: item.url) }
        .task { await refresh() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // Only refresh while this screen is visible and active. This does
            // not push notifications and never creates an invitation.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                if receipt != nil || hasExistingOutgoing { await refresh() }
            }
        }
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
                handoff = nil
                rows = []
                linked = false
                contactChecked = false
            }
        }
    }

    private func prepare() async {
        guard !busy, scenePhase == .active, let recipient else { return }
        busy = true
        failure = nil
        note = nil
        defer { busy = false }
        do {
            let opened = try await inviter.prepare(operationID: outgoingOperationID,
                                                   expectedAccount: account, verifiedPeer: recipient.id, confirmed: true)
            receipt = opened
            onOutgoingPrepared(outgoingOperationID)
            try await load(opened, recipient: recipient)
        } catch {
            hideMessages()
            contactChecked = false
            failure = "Impossible de préparer ou de vérifier l’invitation privée. Réessaie avec le même compte iCloud."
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
            contactChecked = false
            failure = "Impossible de vérifier la conversation privée. Aucun accès n’a été confirmé."
        }
    }

    private struct PrivateHandoff: Identifiable {
        let id = UUID()
        let url: URL
    }

    private func share() async {
        guard !busy, scenePhase == .active, let recipient, receipt != nil else { return }
        busy = true
        failure = nil
        defer { busy = false }
        do {
            let opened = try await inviter.reopen(operationID: outgoingOperationID,
                                                  expectedAccount: account, verifiedPeer: recipient.id)
            guard scenePhase == .active else { return }
            receipt = opened
            handoff = PrivateHandoff(url: opened.privateInvitationURL)
        } catch {
            hideMessages()
            contactChecked = false
            failure = "Le lien privé n’a pas été vérifié. Rien n’a été partagé."
        }
    }

    private func load(_ opened: KutanaOutgoingConversationInvitation.Receipt, recipient: Recipient) async throws {
        guard try await router.currentAccount() == account else {
            throw KutanaPrivateConversationRoute.Rejection.wrongAccount
        }
        contactChecked = scenePhase == .active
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
            onPendingWrite(nil)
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
        onPendingWrite(review)
        defer { busy = false }
        do {
            _ = try await pair.send(review, using: .live(container: container), confirmed: true)
            pendingSend = nil
            onPendingWrite(nil)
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

/// Deliberately has no completion handler: displaying/dismissing the activity
/// sheet does not establish that an invitation reached its recipient.
private struct KutanaPrivateLinkActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Display this only for native CKShare.Metadata received from iOS. Root owns
/// consent presentation, actual thread selection and account-scoped storage.
@MainActor
struct KutanaPrivateInvitationReviewView: View {
    let metadata: CKShare.Metadata
    let account: CKRecord.ID
    let existingRecipient: KutanaPrivateConversationView.Recipient?
    let containerIdentifier: String
    var canAccept: (KutanaPrivateConversationView.IncomingPointer, CKRecord.ID) -> Bool = { _, _ in true }
    let onAccepted: (KutanaPrivateConversationView.IncomingPointer, CKRecord.ID) -> Void

    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section("Invitation privée") {
                if let existingRecipient {
                    Text("Une invitation attend ta confirmation pour la conversation avec \(existingRecipient.displayName).")
                } else {
                    Text("N’accepte que si tu reconnais le contact qui t’a envoyé le lien. Accepter te donne accès en lecture ; aucun message ni lien de retour ne sera envoyé.")
                }
                Button("Accepter l’invitation") { Task { await accept() } }
                    .disabled(busy)
                if busy { ProgressView() }
                if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Invitation iCloud")
    }

    private func accept() async {
        guard !busy else { return }
        busy = true
        failure = nil
        defer { busy = false }
        let router = KutanaPrivateConversationRoute(containerIdentifier: containerIdentifier)
        do {
            let facts = KutanaPrivateConversationRoute.InvitationFacts(metadata: metadata)
            let proposed = try facts.stream(containerIdentifier: containerIdentifier, recipientID: account,
                                            expectedSender: existingRecipient?.id)
            let pointer = KutanaPrivateConversationView.IncomingPointer(rootID: proposed.rootID, shareID: facts.shareID)
            guard canAccept(pointer, proposed.senderID) else {
                failure = "Cette invitation ne correspond pas à la conversation déjà associée."
                return
            }
            let stream = try await router.accept(metadata, expectedAccount: account,
                                                 expectedSender: existingRecipient?.id, confirmed: true)
            onAccepted(.init(rootID: stream.rootID, shareID: metadata.share.recordID), stream.senderID)
        } catch {
            failure = "Cette invitation n’a pas pu être vérifiée. Vérifie que tu utilises le compte iCloud invité."
        }
    }
}
