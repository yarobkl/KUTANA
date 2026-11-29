import CloudKit
import Foundation
import CryptoKit

/// Shapes the data intended for public projection. It has no access to the
/// private database, Keychain, CVs, profile data, or message records.
enum KutanaPublicRecordFactory {
    /// An application-scoped display ID, never an authorisation credential.
    /// Ownership must come from CKRecord.creatorUserRecordID and CloudKit roles.
    static func displayID(for creator: CKRecord.ID) -> UUID {
        let key = "KUTANA.PublicAuthor.v1:" + creator.recordName
        let d = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        return UUID(uuid: (d[0], d[1], d[2], d[3], d[4], d[5], (d[6] & 0x0F) | 0x80, d[7],
                           (d[8] & 0x3F) | 0x80, d[9], d[10], d[11], d[12], d[13], d[14], d[15]))
    }

    static func listing(_ input: ListingDraftInput, id: UUID, displayID: UUID,
                        publishedAt: Date) -> CKRecord {
        let record = makeRecord("PublicListing", id: id, displayID: displayID,
                                publishedAt: publishedAt)
        record["category"] = input.p_category as CKRecordValue
        record["title"] = input.p_title as CKRecordValue
        record["details"] = input.p_description as CKRecordValue
        record["city"] = input.p_city as CKRecordValue
        record["searchPrefixes"] = KutanaCloudSearch.prefixes([input.p_title, input.p_category, input.p_city]) as CKRecordValue
        record["priceXAF"] = NSNumber(value: input.p_price_xaf)
        record["expiresAt"] = publishedAt.addingTimeInterval(30 * 24 * 60 * 60) as CKRecordValue
        return record
    }

    static func job(_ input: JobDraftInput, id: UUID, displayID: UUID,
                    publishedAt: Date) -> CKRecord {
        let record = makeRecord("PublicJob", id: id, displayID: displayID,
                                publishedAt: publishedAt)
        record["title"] = input.p_title as CKRecordValue
        record["company"] = input.p_company as CKRecordValue
        record["city"] = input.p_city as CKRecordValue
        record["contract"] = input.p_contract_type as CKRecordValue
        record["searchPrefixes"] = KutanaCloudSearch.prefixes([input.p_title, input.p_company, input.p_city, input.p_contract_type]) as CKRecordValue
        record["details"] = input.p_description as CKRecordValue
        return record
    }

    private static func makeRecord(_ type: String, id: UUID, displayID: UUID,
                                   publishedAt: Date) -> CKRecord {
        let record = CKRecord(recordType: type, recordID: .init(recordName: id.uuidString.lowercased()))
        record["ownerID"] = displayID.uuidString.lowercased() as CKRecordValue
        record["state"] = "published" as CKRecordValue
        record["publishedAt"] = publishedAt as CKRecordValue
        return record
    }
}
