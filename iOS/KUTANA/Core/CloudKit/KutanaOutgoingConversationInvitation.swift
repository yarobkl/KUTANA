import CloudKit
import Foundation

/// Creates or reopens a stable, private outgoing stream. The access link is
/// returned for an explicit private handoff; never publish it in any record,
/// notification URL, log or analytics. No message is written by this actor.
actor KutanaOutgoingConversationInvitation {
    enum Rejection: Error, Equatable {
        case notConfirmed, wrongAccount, wrongPeer, invalidShare, missingReceipt
    }

    struct Receipt: Sendable {
        let stream: KutanaPrivateMessage.Stream
        let shareID: CKRecord.ID
        let privateInvitationURL: URL
        let peerHasAccepted: Bool
    }

    private let container: CKContainer

    init(containerIdentifier: String = KutanaCloudCatalogue.identifier) {
        self.container = CKContainer(identifier: containerIdentifier)
    }

    /// Supply a recipient resolved from system CloudKit offer metadata, or
    /// from an already accepted incoming stream. Hold on to operationID across
    /// retries and account-scoped app restarts; do not generate a new ID if a
    /// previous write returned an ambiguous outcome.
    func prepare(operationID: UUID, expectedAccount: CKRecord.ID, verifiedPeer: CKRecord.ID,
                 confirmed: Bool) async throws -> Receipt {
        guard confirmed else { throw Rejection.notConfirmed }
        guard expectedAccount != verifiedPeer else { throw Rejection.wrongPeer }
        try await verifyAccount(expectedAccount)
        let database = container.privateCloudDatabase
        let zone = KutanaPrivateCloud.makeZone(kind: .outgoingConversation, id: operationID)
        let root = KutanaPrivateCloud.makeRoot(kind: .outgoingConversation, id: operationID, zone: zone)
        let stream = KutanaPrivateMessage.Stream(rootID: root.recordID, senderID: expectedAccount,
                                                 recipientID: verifiedPeer)
        do {
            return try await readReceipt(stream: stream, in: database)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // Otherwise preserve the uncertain operation, do not blindly write.
        }

        let participant = try await container.shareParticipant(forUserRecordID: verifiedPeer)
        try await verifyAccount(expectedAccount)
        let share = KutanaPrivateCloud.makePrivateShare(for: root)
        try KutanaPrivateCloud.inviteReadOnly(participant, expectedID: verifiedPeer,
                                              ownerID: expectedAccount, to: share)
        let savedZone = try await database.save(zone)
        guard savedZone.zoneID == zone.zoneID else { throw Rejection.missingReceipt }
        try await verifyAccount(expectedAccount)
        let result = try await database.modifyRecords(saving: [root, share], deleting: [],
                                                       savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard let savedRoot = try result.saveResults[root.recordID]?.get(),
              let savedShare = try result.saveResults[share.recordID]?.get() as? CKShare else {
            throw Rejection.missingReceipt
        }
        let receipt = try Self.receipt(root: savedRoot, share: savedShare, stream: stream)
        try await verifyAccount(expectedAccount)
        return receipt
    }

    /// Fetch an existing outgoing share without creating or modifying records.
    func reopen(operationID: UUID, expectedAccount: CKRecord.ID,
                verifiedPeer: CKRecord.ID) async throws -> Receipt {
        guard expectedAccount != verifiedPeer else { throw Rejection.wrongPeer }
        try await verifyAccount(expectedAccount)
        let zone = KutanaPrivateCloud.makeZone(kind: .outgoingConversation, id: operationID)
        let root = KutanaPrivateCloud.makeRoot(kind: .outgoingConversation, id: operationID, zone: zone)
        return try await readReceipt(stream: .init(rootID: root.recordID, senderID: expectedAccount,
                                                  recipientID: verifiedPeer),
                                     in: container.privateCloudDatabase)
    }

    private func readReceipt(stream: KutanaPrivateMessage.Stream, in database: CKDatabase) async throws -> Receipt {
        let root = try await database.record(for: stream.rootID)
        guard let shareID = root.share?.recordID else { throw Rejection.invalidShare }
        let record: CKRecord
        do {
            record = try await database.record(for: shareID)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // The root already exists, so do not reinterpret a missing share
            // as permission to create a replacement.
            throw Rejection.invalidShare
        }
        guard let share = record as? CKShare else { throw Rejection.invalidShare }
        let receipt = try Self.receipt(root: root, share: share, stream: stream)
        try await verifyAccount(stream.senderID)
        return receipt
    }

    private static func receipt(root: CKRecord, share: CKShare,
                                stream: KutanaPrivateMessage.Stream) throws -> Receipt {
        try KutanaPrivateMessage.verify(root: root, share: share, stream: stream)
        guard let reader = share.participants.first(where: { $0.role != .owner }),
              reader.role == .privateUser,
              reader.acceptanceStatus == .pending || reader.acceptanceStatus == .accepted,
              let link = share.url, link.scheme?.lowercased() == "https" else { throw Rejection.invalidShare }
        return Receipt(stream: stream, shareID: share.recordID, privateInvitationURL: link,
                       peerHasAccepted: reader.acceptanceStatus == .accepted)
    }

    private func verifyAccount(_ expected: CKRecord.ID) async throws {
        try Task.checkCancellation()
        guard try await container.accountStatus() == .available,
              try await container.userRecordID() == expected else { throw Rejection.wrongAccount }
    }
}
