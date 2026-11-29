import CloudKit
import Foundation

@main struct CloudCatalogueSmoke {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let owner = UUID()
        let listingID = UUID()
        let listing = CKRecord(recordType: "PublicListing", recordID: .init(recordName: listingID.uuidString))
        listing["state"] = "published" as CKRecordValue
        listing["ownerID"] = owner.uuidString as CKRecordValue
        listing["title"] = "Vélo de test" as CKRecordValue
        listing["details"] = "Donnée fictive destinée aux tests" as CKRecordValue
        listing["category"] = "Véhicules" as CKRecordValue
        listing["city"] = "Brazzaville" as CKRecordValue
        listing["priceXAF"] = NSNumber(value: 25000)
        listing["publishedAt"] = now as CKRecordValue
        listing["expiresAt"] = now.addingTimeInterval(600) as CKRecordValue
        let item = try KutanaCloudDecoding.listing(listing, now: now)
        precondition(item.id == listingID && item.seller_id == owner && item.price_xaf == 25000)
        do {
            _ = try KutanaCloudDecoding.listing(listing, now: now.addingTimeInterval(700))
            fatalError("Expired listing was included")
        } catch KutanaCloudDecoding.InvalidRecord.notPublic {}

        listing["state"] = "draft" as CKRecordValue
        do {
            _ = try KutanaCloudDecoding.listing(listing, now: now)
            fatalError("Draft was included")
        } catch KutanaCloudDecoding.InvalidRecord.notPublic {}

        let jobID = UUID()
        let job = CKRecord(recordType: "PublicJob", recordID: .init(recordName: jobID.uuidString))
        job["state"] = "published" as CKRecordValue
        job["ownerID"] = owner.uuidString as CKRecordValue
        job["title"] = "Offre de test" as CKRecordValue
        job["company"] = "Entreprise fictive" as CKRecordValue
        job["city"] = "Pointe-Noire" as CKRecordValue
        job["contract"] = "CDI" as CKRecordValue
        job["details"] = "Donnée fictive destinée aux tests" as CKRecordValue
        job["publishedAt"] = now as CKRecordValue
        let offer = try KutanaCloudDecoding.job(job)
        precondition(offer.id == jobID && offer.author_id == owner)
        print("Native CloudKit catalogue decoding: OK (synthetic records; no iCloud account or server used)")
    }
}
