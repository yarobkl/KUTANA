import CloudKit
import Foundation

/// Seller snapshots stay in the owner's unshared private database. This adapter
/// is deliberately disconnected from the UI and public lifecycle transport.
actor KutanaPrivateSellerArchive {
    enum Rejection: Error, Equatable {
        case notConfirmed, iCloudUnavailable, invalidScope, unknownArchive, staleArchive
    }

    struct Snapshot: Sendable {
        let lifecycle: KutanaSellerLifecycle
        let input: ListingDraftInput
        let photos: [KutanaListingPhotoDraft]
    }

    struct Receipt: Sendable {
        let id: CKRecord.ID
        let creator: CKRecord.ID?
        let revision: String?
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let userID: () async throws -> CKRecord.ID
    private let savePrivateRecord: (CKRecord, CKRecordZone, String?) async throws -> Receipt

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         userID: @escaping () async throws -> CKRecord.ID,
         savePrivateRecord: @escaping (CKRecord, CKRecordZone, String?) async throws -> Receipt) {
        self.accountStatus = accountStatus
        self.userID = userID
        self.savePrivateRecord = savePrivateRecord
    }

    static func zone() -> CKRecordZone {
        CKRecordZone(zoneName: "kutana-seller-private-v1")
    }

    // Strictly distinct from PublicListing. No sharing or public index.
    static func makeRecord(_ snapshot: Snapshot, in zone: CKRecordZone) throws -> CKRecord {
        let id = CKRecord.ID(recordName: snapshot.lifecycle.listingID.uuidString.lowercased(), zoneID: zone.zoneID)
        let record = CKRecord(recordType: "PrivateSellerListing", recordID: id)
        record["title"] = snapshot.input.p_title as CKRecordValue
        record["details"] = snapshot.input.p_description as CKRecordValue
        record["category"] = snapshot.input.p_category as CKRecordValue
        record["city"] = snapshot.input.p_city as CKRecordValue
        record["priceXAF"] = NSNumber(value: snapshot.input.p_price_xaf)
        record["lifecycleState"] = snapshot.lifecycle.originalState.rawValue as CKRecordValue
        record["operation"] = try JSONEncoder().encode(snapshot.lifecycle) as CKRecordValue
        return record
    }

    func preserve(_ snapshot: Snapshot, confirmed: Bool, expectedRevision: String? = nil) async throws -> Receipt {
        guard confirmed else { throw Rejection.notConfirmed }
        guard try await accountStatus() == .available else { throw Rejection.iCloudUnavailable }
        let owner = try await userID()
        let zone = Self.zone()
        let record = try Self.makeRecord(snapshot, in: zone)
        let directory = try KutanaCloudListingMedia.prepare(snapshot.photos, for: record)
        defer { KutanaCloudListingMedia.remove(directory) }
        let saved = try await savePrivateRecord(record, zone, expectedRevision)
        guard saved.id == record.recordID, saved.creator == owner, let revision = saved.revision, !revision.isEmpty else {
            throw Rejection.invalidScope
        }
        return saved
    }

    static func live(container: CKContainer) -> KutanaPrivateSellerArchive {
        KutanaPrivateSellerArchive(
            accountStatus: { try await container.accountStatus() },
            userID: { try await container.userRecordID() },
            savePrivateRecord: { pending, zone, revision in
                guard pending.recordID.zoneID == zone.zoneID, pending.recordType == "PrivateSellerListing" else {
                    throw Rejection.invalidScope
                }
                let database = container.privateCloudDatabase
                let candidate: CKRecord
                if let revision {
                    let result = try await database.records(for: [pending.recordID], desiredKeys: [])
                    guard let current = try result[pending.recordID]?.get() else { throw Rejection.unknownArchive }
                    guard current.recordChangeTag == revision && current.recordType == pending.recordType else {
                        throw Rejection.staleArchive
                    }
                    let mediaKeys = [KutanaCloudListingMedia.coverKey, KutanaCloudListingMedia.countKey]
                        + KutanaCloudListingMedia.imageKeys
                    // Explicitly clear deleted images during the replacement.
                    for key in mediaKeys { current[key] = nil }
                    for key in pending.allKeys() { current[key] = pending[key] }
                    candidate = current
                } else {
                    let savedZone = try await database.save(zone)
                    guard savedZone.zoneID == zone.zoneID else { throw Rejection.invalidScope }
                    candidate = pending
                }
                let result = try await database.modifyRecords(saving: [candidate], deleting: [],
                                                              savePolicy: .ifServerRecordUnchanged, atomically: true)
                guard let stored = try result.saveResults[pending.recordID]?.get() else { throw Rejection.invalidScope }
                return Receipt(id: stored.recordID, creator: stored.creatorUserRecordID, revision: stored.recordChangeTag)
            }
        )
    }
}
