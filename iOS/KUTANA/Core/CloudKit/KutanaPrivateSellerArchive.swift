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

    struct StoredIntent: Sendable {
        let lifecycle: KutanaSellerLifecycle
        let revision: String
    }

    struct Receipt: Sendable {
        let id: CKRecord.ID
        let creator: CKRecord.ID?
        let revision: String?
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let userID: () async throws -> CKRecord.ID
    private let loadPrivateRecord: ((CKRecord.ID, [String]) async throws -> CKRecord?)?
    private let savePrivateRecord: (CKRecord, CKRecordZone, String?) async throws -> Receipt

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         userID: @escaping () async throws -> CKRecord.ID,
         loadPrivateRecord: ((CKRecord.ID, [String]) async throws -> CKRecord?)? = nil,
         savePrivateRecord: @escaping (CKRecord, CKRecordZone, String?) async throws -> Receipt) {
        self.accountStatus = accountStatus
        self.userID = userID
        self.loadPrivateRecord = loadPrivateRecord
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

    /// Resume a known listing operation without downloading photographs or
    /// reusing an old intent owned by another iCloud account.
    func recoverIntent(listingID: UUID, expectedOwner: CKRecord.ID) async throws -> StoredIntent {
        guard try await accountStatus() == .available else { throw Rejection.iCloudUnavailable }
        guard try await userID() == expectedOwner else { throw Rejection.invalidScope }
        let id = CKRecord.ID(recordName: listingID.uuidString.lowercased(), zoneID: Self.zone().zoneID)
        guard let fetch = loadPrivateRecord, let record = try await fetch(id, ["operation", "lifecycleState"])
        else { throw Rejection.unknownArchive }
        guard record.creatorUserRecordID == expectedOwner else { throw Rejection.invalidScope }
        return try Self.decodeIntent(record: record, requestedID: id, listingID: listingID)
    }

    static func decodeIntent(record: CKRecord, requestedID: CKRecord.ID, listingID: UUID,
                             revision: String? = nil) throws -> StoredIntent {
        guard record.recordType == "PrivateSellerListing", record.recordID == requestedID,
              record.recordID.zoneID == Self.zone().zoneID,
              let version = revision ?? record.recordChangeTag, !version.isEmpty,
              let bytes = record["operation"] as? Data else { throw Rejection.invalidScope }
        let lifecycle = try JSONDecoder().decode(KutanaSellerLifecycle.self, from: bytes)
        guard lifecycle.listingID == listingID,
              record["lifecycleState"] as? String == lifecycle.originalState.rawValue else {
            throw Rejection.invalidScope
        }
        return StoredIntent(lifecycle: lifecycle, revision: version)
    }

    static func live(container: CKContainer) -> KutanaPrivateSellerArchive {
        KutanaPrivateSellerArchive(
            accountStatus: { try await container.accountStatus() },
            userID: { try await container.userRecordID() },
            loadPrivateRecord: { id, keys in
                let result = try await container.privateCloudDatabase.records(for: [id], desiredKeys: keys)
                do {
                    return try result[id]?.get()
                } catch let error as CKError where error.code == .unknownItem {
                    return nil
                }
            },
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
