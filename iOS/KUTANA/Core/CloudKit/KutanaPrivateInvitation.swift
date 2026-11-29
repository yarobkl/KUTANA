import CloudKit
import Foundation

/// Creates an empty, invitation-only CloudKit root. It never transfers a CV,
/// sends an invitation, or writes in the public/shared database.
actor KutanaPrivateInvitation {
    struct Review: Sendable {
        let kind: KutanaPrivateCloud.Kind
        let recipientID: CKRecord.ID
        fileprivate let id = UUID()
    }

    enum Rejection: Error, Equatable {
        case notConfirmed, iCloudUnavailable, invalidRecipient, missingSavedShare
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let ownerID: () async throws -> CKRecord.ID
    private let savePrivateShare: (Review, CKRecord.ID) async throws -> URL

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         ownerID: @escaping () async throws -> CKRecord.ID,
         savePrivateShare: @escaping (Review, CKRecord.ID) async throws -> URL) {
        self.accountStatus = accountStatus
        self.ownerID = ownerID
        self.savePrivateShare = savePrivateShare
    }

    /// Kept disconnected until two signed-in development accounts have proved
    /// invite receipt, permissions, retry reconciliation and revocation.
    static func live(container: CKContainer) -> KutanaPrivateInvitation {
        KutanaPrivateInvitation(
            accountStatus: { try await container.accountStatus() },
            ownerID: { try await container.userRecordID() },
            savePrivateShare: { review, owner in
                let member = try await container.shareParticipant(forUserRecordID: review.recipientID)
                let database = container.privateCloudDatabase
                let zone = KutanaPrivateCloud.makeZone(kind: review.kind, id: review.id)
                let root = KutanaPrivateCloud.makeRoot(kind: review.kind, id: review.id, zone: zone)
                let share = KutanaPrivateCloud.makePrivateShare(for: root)
                try KutanaPrivateCloud.inviteReadOnly(member, expectedID: review.recipientID,
                                                      ownerID: owner, to: share)
                let savedZone = try await database.save(zone)
                guard savedZone.zoneID == zone.zoneID else { throw Rejection.missingSavedShare }
                let result = try await database.modifyRecords(saving: [root, share], deleting: [],
                                                              savePolicy: .ifServerRecordUnchanged,
                                                              atomically: true)
                let savedRoot = try result.saveResults[root.recordID]?.get()
                guard savedRoot?.creatorUserRecordID == owner,
                      let savedShare = try result.saveResults[share.recordID]?.get() as? CKShare,
                      savedShare.publicPermission == .none,
                      savedShare.participants.filter({ $0.role != .owner }).count == 1,
                      savedShare.participants.contains(where: {
                          $0.userIdentity.userRecordID == review.recipientID && $0.permission == .readOnly
                      }),
                      let url = savedShare.url else { throw Rejection.missingSavedShare }
                return url
            }
        )
    }

    func prepare(_ review: Review, confirmed: Bool) async throws -> URL {
        guard confirmed else { throw Rejection.notConfirmed }
        guard try await accountStatus() == .available else { throw Rejection.iCloudUnavailable }
        let owner = try await ownerID()
        guard owner != review.recipientID else { throw Rejection.invalidRecipient }
        // URL is protected by CKShare participant ACL; do not log it, put it in
        // public metadata, or send it except to the explicitly chosen recipient.
        return try await savePrivateShare(review, owner)
    }
}
