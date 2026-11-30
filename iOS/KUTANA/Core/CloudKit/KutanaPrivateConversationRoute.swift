import CloudKit
import Foundation

/// An invitation supplied by CloudKit, not by a public catalogue field. This
/// route never reads or writes the public database and does not dispatch links.
actor KutanaPrivateConversationRoute {
    enum Rejection: Error, Equatable {
        case notConfirmed, unavailable, wrongAccount, invalidInvitation, missingReadOnlyShare
    }

    /// Small value for the consent screen and for deterministic contract tests.
    /// The live adapter only creates it from system CloudKit metadata.
    struct InvitationFacts: Sendable {
        let containerIdentifier: String
        let rootID: CKRecord.ID?
        let shareID: CKRecord.ID
        let ownerID: CKRecord.ID?
        let isPrivateParticipant: Bool
        let isReadOnly: Bool
        let isPending: Bool
        let isAccepted: Bool
        let publicAccessIsDisabled: Bool

        init(metadata: CKShare.Metadata) {
            self.init(containerIdentifier: metadata.containerIdentifier,
                      rootID: metadata.hierarchicalRootRecordID,
                      shareID: metadata.share.recordID,
                      ownerID: metadata.ownerIdentity.userRecordID,
                      isPrivateParticipant: metadata.participantRole == .privateUser,
                      isReadOnly: metadata.participantPermission == .readOnly,
                      isPending: metadata.participantStatus == .pending,
                      isAccepted: metadata.participantStatus == .accepted,
                      publicAccessIsDisabled: metadata.share.publicPermission == .none)
        }

        init(containerIdentifier: String, rootID: CKRecord.ID?, shareID: CKRecord.ID,
             ownerID: CKRecord.ID?, isPrivateParticipant: Bool, isReadOnly: Bool,
             isPending: Bool, isAccepted: Bool, publicAccessIsDisabled: Bool) {
            self.containerIdentifier = containerIdentifier
            self.rootID = rootID
            self.shareID = shareID
            self.ownerID = ownerID
            self.isPrivateParticipant = isPrivateParticipant
            self.isReadOnly = isReadOnly
            self.isPending = isPending
            self.isAccepted = isAccepted
            self.publicAccessIsDisabled = publicAccessIsDisabled
        }

        func stream(containerIdentifier expectedContainer: String, recipientID: CKRecord.ID,
                    expectedSender: CKRecord.ID? = nil) throws -> KutanaPrivateMessage.Stream {
            guard containerIdentifier == expectedContainer,
                  let rootID, KutanaPrivateMessage.validRoot(rootID),
                  shareID.zoneID == rootID.zoneID, shareID != rootID,
                  let ownerID, ownerID != recipientID, rootID.zoneID.ownerName == ownerID.recordName,
                  (expectedSender == nil || ownerID == expectedSender),
                  isPrivateParticipant, isReadOnly, isPending != isAccepted,
                  publicAccessIsDisabled else { throw Rejection.invalidInvitation }
            return .init(rootID: rootID, senderID: ownerID, recipientID: recipientID)
        }
    }

    private let container: CKContainer
    private let containerIdentifier: String

    init(containerIdentifier: String = KutanaCloudCatalogue.identifier) {
        self.containerIdentifier = containerIdentifier
        self.container = CKContainer(identifier: containerIdentifier)
    }

    /// Call after the app's own Apple sign-in check and an explicit consent
    /// on a securely received invitation. Capture the active account before
    /// rendering consent so a later account switch cannot accept it.
    func accept(_ metadata: CKShare.Metadata, expectedAccount: CKRecord.ID,
                expectedSender: CKRecord.ID? = nil, confirmed: Bool) async throws -> KutanaPrivateMessage.Stream {
        guard confirmed else { throw Rejection.notConfirmed }
        let facts = InvitationFacts(metadata: metadata)
        let stream = try facts.stream(containerIdentifier: containerIdentifier, recipientID: expectedAccount,
                                      expectedSender: expectedSender)
        try await verifyAccount(expectedAccount)
        try Self.verifyShare(metadata.share, expectedShareID: facts.shareID, stream: stream,
                             allowPending: facts.isPending)
        if facts.isPending {
            let accepted = try await container.accept(metadata)
            try Self.verifyShare(accepted, expectedShareID: facts.shareID, stream: stream, allowPending: false)
        }
        return try await openIncoming(rootID: stream.rootID, shareID: facts.shareID,
                                      expectedAccount: expectedAccount, expectedSender: stream.senderID)
    }

    /// Reopen a previously accepted stream. Persist pointers only in
    /// account-scoped private storage; this always revalidates current ACLs.
    func openIncoming(rootID: CKRecord.ID, shareID: CKRecord.ID,
                      expectedAccount: CKRecord.ID, expectedSender: CKRecord.ID? = nil) async throws -> KutanaPrivateMessage.Stream {
        guard KutanaPrivateMessage.validRoot(rootID), rootID != shareID, rootID.zoneID == shareID.zoneID else {
            throw Rejection.invalidInvitation
        }
        try await verifyAccount(expectedAccount)
        let database = container.sharedCloudDatabase
        let root = try await database.record(for: rootID)
        guard let sender = root.creatorUserRecordID, sender != expectedAccount,
              rootID.zoneID.ownerName == sender.recordName,
              expectedSender == nil || sender == expectedSender,
              root.share?.recordID == shareID,
              let share = try await database.record(for: shareID) as? CKShare else {
            throw Rejection.missingReadOnlyShare
        }
        let stream = KutanaPrivateMessage.Stream(rootID: rootID, senderID: sender, recipientID: expectedAccount)
        try KutanaPrivateMessage.verify(root: root, share: share, stream: stream)
        try Self.verifyShare(share, expectedShareID: shareID, stream: stream, allowPending: false)
        try await verifyAccount(expectedAccount)
        return stream
    }

    func currentAccount() async throws -> CKRecord.ID {
        guard try await container.accountStatus() == .available else { throw Rejection.unavailable }
        return try await container.userRecordID()
    }

    private func verifyAccount(_ expected: CKRecord.ID) async throws {
        try Task.checkCancellation()
        guard try await currentAccount() == expected else { throw Rejection.wrongAccount }
    }

    private static func verifyShare(_ share: CKShare, expectedShareID: CKRecord.ID,
                                    stream: KutanaPrivateMessage.Stream, allowPending: Bool) throws {
        guard share.recordID == expectedShareID, share.publicPermission == .none else {
            throw Rejection.missingReadOnlyShare
        }
        let invited = share.participants.filter { $0.role != .owner }
        guard invited.count == 1, let reader = invited.first,
              reader.role == .privateUser, reader.userIdentity.userRecordID == stream.recipientID,
              reader.permission == .readOnly,
              reader.acceptanceStatus == .accepted || (allowPending && reader.acceptanceStatus == .pending) else {
            throw Rejection.missingReadOnlyShare
        }
    }
}

/// A conversation is two explicitly associated one-direction shares. Never
/// search by peer alone; the app must bind the exact pair chosen for this
/// thread. The incoming root always stays read-only.
struct KutanaConversationPair: Sendable {
    enum Rejection: Error, Equatable { case invalidPair, wrongAccount, inconsistentRead }

    let outgoing: KutanaPrivateMessage.Stream
    let incoming: KutanaPrivateMessage.Stream
    let account: CKRecord.ID

    init(outgoing: KutanaPrivateMessage.Stream, incoming: KutanaPrivateMessage.Stream,
         expectedAccount: CKRecord.ID, expectedPeer: CKRecord.ID) throws {
        guard expectedAccount != expectedPeer,
              KutanaPrivateMessage.validRoot(outgoing.rootID), KutanaPrivateMessage.validRoot(incoming.rootID),
              outgoing.rootID != incoming.rootID, outgoing.rootID.zoneID != incoming.rootID.zoneID,
              outgoing.senderID == expectedAccount, outgoing.recipientID == expectedPeer,
              incoming.senderID == expectedPeer, incoming.recipientID == expectedAccount else {
            throw Rejection.invalidPair
        }
        self.outgoing = outgoing
        self.incoming = incoming
        self.account = expectedAccount
    }

    struct Entry: Identifiable, Sendable {
        /// Avoid cross-stream UUID collisions, including attacker-chosen IDs
        /// in the peer's own stream.
        var id: String { "\(isMine ? "mine" : "peer"):\(message.id.uuidString)" }
        var isMine: Bool { message.isMine }
        let message: KutanaPrivateConversationRead.Message
    }

    func recent(using reader: KutanaPrivateConversationRead,
                currentAccount: () async throws -> CKRecord.ID) async throws -> [Entry] {
        guard try await currentAccount() == account else { throw Rejection.wrongAccount }
        async let sent = reader.recent(outgoing, direction: .outgoing)
        async let received = reader.recent(incoming, direction: .incoming)
        let (mine, theirs) = try await (sent, received)
        try Task.checkCancellation()
        guard try await currentAccount() == account else { throw Rejection.wrongAccount }
        return try Self.merge(mine: mine, theirs: theirs)
    }

    static func merge(mine: [KutanaPrivateConversationRead.Message],
                      theirs: [KutanaPrivateConversationRead.Message]) throws -> [Entry] {
        guard mine.allSatisfy(\.isMine), theirs.allSatisfy({ !$0.isMine }) else { throw Rejection.inconsistentRead }
        return (mine + theirs).map { Entry(message: $0) }.sorted {
            if $0.message.sentAt != $1.message.sentAt { return $0.message.sentAt < $1.message.sentAt }
            return $0.id < $1.id
        }
    }

    /// Preserve this review across retries; never allocate a new ID after an
    /// uncertain write. The writer rechecks an accepted peer on the same share.
    func review(text: String, messageID: UUID = UUID(), sentAt: Date = .now) throws -> KutanaPrivateConversationWrite.Review {
        .init(draft: try .init(text: text, id: messageID), stream: outgoing, sentAt: sentAt)
    }

    func send(_ review: KutanaPrivateConversationWrite.Review, using writer: KutanaPrivateConversationWrite,
              confirmed: Bool) async throws -> UUID {
        guard review.stream.rootID == outgoing.rootID, review.stream.senderID == outgoing.senderID,
              review.stream.recipientID == outgoing.recipientID else { throw Rejection.invalidPair }
        return try await writer.send(review, confirmed: confirmed)
    }
}
