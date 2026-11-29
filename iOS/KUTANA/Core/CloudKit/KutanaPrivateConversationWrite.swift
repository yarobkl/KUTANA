import CloudKit
import Foundation

/// Staging transport for app-authored outgoing messages. No target may change
/// after review. The recipient only reads the sender's share, never edits it.
actor KutanaPrivateConversationWrite {
    struct Review: Sendable {
        let draft: KutanaPrivateMessage.Draft
        let stream: KutanaPrivateMessage.Stream
        let sentAt: Date
    }

    struct Receipt: Sendable {
        let id: CKRecord.ID
        let creator: CKRecord.ID?
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let currentUser: () async throws -> CKRecord.ID
    private let verifiedWrite: (CKRecord, KutanaPrivateMessage.Stream) async throws -> Receipt

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         currentUser: @escaping () async throws -> CKRecord.ID,
         verifiedWrite: @escaping (CKRecord, KutanaPrivateMessage.Stream) async throws -> Receipt) {
        self.accountStatus = accountStatus
        self.currentUser = currentUser
        self.verifiedWrite = verifiedWrite
    }

    static func live(container: CKContainer) -> KutanaPrivateConversationWrite {
        KutanaPrivateConversationWrite(
            accountStatus: { try await container.accountStatus() },
            currentUser: { try await container.userRecordID() },
            verifiedWrite: { record, stream in
                let db = container.privateCloudDatabase
                let root = try await db.record(for: stream.rootID)
                guard let reference = root.share, let share = try await db.record(for: reference.recordID) as? CKShare else {
                    throw KutanaPrivateMessage.Rejection.invalidStream
                }
                try KutanaPrivateMessage.verify(root: root, share: share, stream: stream)
                guard share.participants.contains(where: {
                    $0.role != .owner && $0.userIdentity.userRecordID == stream.recipientID
                    && $0.acceptanceStatus == .accepted
                }) else { throw KutanaPrivateMessage.Rejection.wrongParticipant }
                guard try await container.userRecordID() == stream.senderID else {
                    throw KutanaPrivateMessage.Rejection.wrongParticipant
                }
                let update = try await db.modifyRecords(saving: [record], deleting: [],
                                                        savePolicy: .ifServerRecordUnchanged, atomically: true)
                guard let saved = try update.saveResults[record.recordID]?.get(),
                      saved.parent?.recordID == stream.rootID else {
                    throw KutanaPrivateMessage.Rejection.unexpectedReceipt
                }
                return Receipt(id: saved.recordID, creator: saved.creatorUserRecordID)
            }
        )
    }

    /// Retry only with the original review/ID. A conflicting change tag or
    /// unclear receipt is not a reason to allocate a different message ID.
    func send(_ review: Review, confirmed: Bool) async throws -> UUID {
        guard confirmed else { throw KutanaPrivateMessage.Rejection.notConfirmed }
        guard try await accountStatus() == .available else { throw KutanaPrivateMessage.Rejection.iCloudUnavailable }
        let owner = review.stream.senderID
        guard try await currentUser() == owner else { throw KutanaPrivateMessage.Rejection.wrongParticipant }
        let record = try KutanaPrivateMessage.makeRecord(review.draft, stream: review.stream, at: review.sentAt)
        let receipt = try await verifiedWrite(record, review.stream)
        guard try await currentUser() == owner, receipt.creator == owner, receipt.id == record.recordID else {
            throw KutanaPrivateMessage.Rejection.unexpectedReceipt
        }
        return review.draft.id
    }
}
