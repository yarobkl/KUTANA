import CloudKit
import Foundation

/// An isolated staging adapter. Only an explicitly confirmed immutable draft
/// may cross the public boundary. It has no access to private data.
actor KutanaCloudPublication {
    enum Draft: Sendable {
        case listing(ListingDraftInput, photos: [KutanaListingPhotoDraft] = [])
        case job(JobDraftInput)
    }

    struct Review: Sendable {
        let draft: Draft
        fileprivate let id: UUID

        init(_ draft: Draft, id: UUID = UUID()) {
            self.draft = draft
            self.id = id
        }
    }

    struct SavedRecord: Sendable {
        let id: CKRecord.ID
        let creator: CKRecord.ID?
    }

    enum Rejection: Error, Equatable {
        case notConfirmed, iCloudUnavailable, unexpectedSavedRecord
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let creatorID: () async throws -> CKRecord.ID
    private let createRecord: (CKRecord) async throws -> SavedRecord

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         creatorID: @escaping () async throws -> CKRecord.ID,
         createRecord: @escaping (CKRecord) async throws -> SavedRecord) {
        self.accountStatus = accountStatus
        self.creatorID = creatorID
        self.createRecord = createRecord
    }

    /// This transport relies on server-side role assignments; a release still
    /// requires verification that only the verified creator can edit or delete.
    static func live(container: CKContainer) -> KutanaCloudPublication {
        KutanaCloudPublication(
            accountStatus: { try await container.accountStatus() },
            creatorID: { try await container.userRecordID() },
            createRecord: { newRecord in
                // Only submit a new record without a change tag. Never fetch and
                // overwrite after a conflict. CloudKit enforces Creator rights.
                let result = try await container.publicCloudDatabase.modifyRecords(
                    saving: [newRecord], deleting: [],
                    savePolicy: .ifServerRecordUnchanged, atomically: true
                )
                guard let saved = try result.saveResults[newRecord.recordID]?.get() else {
                    throw Rejection.unexpectedSavedRecord
                }
                return SavedRecord(id: saved.recordID, creator: saved.creatorUserRecordID)
            }
        )
    }

    @discardableResult
    func publish(_ review: Review, confirmed: Bool, now: Date = .now) async throws -> UUID {
        guard confirmed else { throw Rejection.notConfirmed }
        guard try await accountStatus() == .available else { throw Rejection.iCloudUnavailable }
        let creator = try await creatorID()
        let displayID = KutanaPublicRecordFactory.displayID(for: creator)
        let record: CKRecord
        var directory: URL?
        defer { KutanaCloudListingMedia.remove(directory) }
        switch review.draft {
        case .listing(let input, let photos):
            record = KutanaPublicRecordFactory.listing(input, id: review.id, displayID: displayID, publishedAt: now)
            directory = try KutanaCloudListingMedia.prepare(photos, for: record)
        case .job(let input):
            record = KutanaPublicRecordFactory.job(input, id: review.id, displayID: displayID, publishedAt: now)
        }
        let saved = try await createRecord(record)
        // A response mismatch is an uncertain outcome, not a signal to retry
        // with a new ID. Reconcile against this review's original record first.
        guard saved.id == record.recordID, saved.creator == creator else {
            throw Rejection.unexpectedSavedRecord
        }
        return review.id
    }
}
