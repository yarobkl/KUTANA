#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import CryptoKit
import Foundation
import PDFKit
import SwiftUI

/// Only CloudKit identifiers are persisted; no link, message or PDF is cached.
@MainActor
final class KutanaNativeThreadStore: ObservableObject {
    struct Reference: Codable {
        let name: String
        let zone: String
        let zoneOwner: String

        init(_ id: CKRecord.ID) {
            name = id.recordName
            zone = id.zoneID.zoneName
            zoneOwner = id.zoneID.ownerName
        }
        var id: CKRecord.ID {
            CKRecord.ID(recordName: name, zoneID: .init(zoneName: zone, ownerName: zoneOwner))
        }
    }

    struct Thread: Identifiable, Codable {
        let id: UUID
        let peer: Reference
        var incomingRoot: Reference?
        var incomingShare: Reference?
        var outgoingPrepared = false
        var incoming: KutanaPrivateConversationView.IncomingPointer? {
            guard let incomingRoot, let incomingShare else { return nil }
            return .init(rootID: incomingRoot.id, shareID: incomingShare.id)
        }
    }

    @Published private(set) var threads: [Thread] = []
    private let keychain = SecureTokenStore()
    private var storageKey: String?
    // Uncertain sends retain the same reviewed UUID across a sheet close within
    // this session. Nothing in this dictionary is written to Keychain.
    private var pendingWrites: [UUID: KutanaPrivateConversationWrite.Review] = [:]

    func load(profileKey: String, account: CKRecord.ID) {
        let scope = Data(("kutana.thread.v1:" + profileKey + ":" + account.recordName).utf8)
        let key = "kutana.threads." + SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined()
        guard key != storageKey else { return }
        storageKey = key
        pendingWrites = [:]
        threads = keychain.load(account: key).flatMap { try? JSONDecoder().decode([Thread].self, from: $0) } ?? []
    }

    func clearDisplay() { storageKey = nil; threads = []; pendingWrites = [:] }

    func pendingWrite(threadID: UUID) -> KutanaPrivateConversationWrite.Review? {
        pendingWrites[threadID]
    }

    func keepPendingWrite(_ review: KutanaPrivateConversationWrite.Review?, threadID: UUID) {
        guard storageKey != nil, threads.contains(where: { $0.id == threadID }) else { return }
        pendingWrites[threadID] = review
    }

    func canAttach(_ incoming: KutanaPrivateConversationView.IncomingPointer, from peer: CKRecord.ID) -> Bool {
        guard storageKey != nil else { return false }
        let existing = threads.first(where: { $0.peer.id == peer })
        return existing?.incoming == nil || existing?.incoming == incoming
    }

    func open(peer: CKRecord.ID) -> UUID? {
        guard storageKey != nil else { return nil }
        if let existing = threads.first(where: { $0.peer.id == peer }) { return existing.id }
        guard threads.count < 100 else { return nil }
        let new = Thread(id: UUID(), peer: Reference(peer))
        var copy = threads
        copy.append(new)
        return write(copy) ? new.id : nil
    }

    /// Each account/peer has one local private thread. A different incoming
    /// root is never silently used to replace an already paired conversation.
    func attach(_ incoming: KutanaPrivateConversationView.IncomingPointer, from peer: CKRecord.ID) -> UUID? {
        guard canAttach(incoming, from: peer), let id = open(peer: peer),
              let index = threads.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = threads
        copy[index].incomingRoot = Reference(incoming.rootID)
        copy[index].incomingShare = Reference(incoming.shareID)
        return write(copy) ? id : nil
    }

    func prepared(_ id: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == id }) else { return }
        var copy = threads
        copy[index].outgoingPrepared = true
        _ = write(copy)
    }

    private func write(_ candidate: [Thread]) -> Bool {
        guard let storageKey, let data = try? JSONEncoder().encode(candidate),
              keychain.save(data, account: storageKey) == 0 else { return false }
        threads = candidate
        return true
    }
}

@MainActor
struct KutanaReceivedCVSheet: View {
    let metadata: CKShare.Metadata
    let stillSignedIn: () -> Bool
    @Environment(\.scenePhase) private var scene
    @State private var pdf: KutanaApplicationPDF?
    @State private var failure: String?
    @State private var busy = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        Group {
            if let pdf {
                KutanaCVPDFPreview(bytes: pdf.bytes).privacySensitive()
            } else {
                Form {
                    Text("Une candidature t’a été partagée. Ouvre-la uniquement si tu reconnais l’expéditeur.")
                    Button("Vérifier et ouvrir le CV") { open() }.disabled(busy)
                    if busy { ProgressView() }
                    if let failure { Text(failure).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("CV privé")
        .onChange(of: scene) { _, phase in
            if phase != .active { reset() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in reset() }
        .onDisappear { reset() }
    }

    private func open() {
        guard !busy, stillSignedIn() else { return }
        busy = true
        failure = nil
        task = Task { @MainActor in
            defer { busy = false }
            do {
                let receipt = try await KutanaPrivateApplicationTransfer().openInvitation(metadata, confirmed: true)
                guard !Task.isCancelled, stillSignedIn() else { return }
                pdf = receipt.pdf
            } catch {
                if !Task.isCancelled { failure = "Ce CV n’a pas pu être ouvert avec le compte iCloud autorisé." }
            }
        }
    }

    private func reset() { task?.cancel(); task = nil; pdf = nil; busy = false }
}

private struct KutanaCVPDFPreview: UIViewRepresentable {
    let bytes: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: bytes)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
    static func dismantleUIView(_ view: PDFView, coordinator: ()) { view.document = nil }
}
#endif
