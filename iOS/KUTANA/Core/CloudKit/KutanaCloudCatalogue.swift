import CloudKit
import Foundation

/// CloudKit catalogue adapter for the Apple-only migration. The read path is
/// deliberately independent of session tokens, profile PII and private records.
actor KutanaCloudCatalogue {
    static let identifier = "iCloud.fr.yaroconsulting.kutana"
    private let database: CKDatabase

    init(database: CKDatabase = CKContainer(identifier: KutanaCloudCatalogue.identifier).publicCloudDatabase) {
        self.database = database
    }

    func publishedJobs(limit: Int = 30) async throws -> [JobRecord] {
        let query = CKQuery(recordType: "PublicJob", predicate: NSPredicate(format: "state == %@", "published"))
        query.sortDescriptors = [NSSortDescriptor(key: "publishedAt", ascending: false)]
        let keys = ["ownerID", "title", "company", "city", "contract", "details", "state", "publishedAt"]
        let page = try await database.records(matching: query, desiredKeys: keys, resultsLimit: min(max(limit, 1), 50))
        return try page.matchResults.map { try KutanaCloudDecoding.job(try $0.1.get()) }
    }

    func publishedListings(limit: Int = 30, now: Date = .now) async throws -> [ListingRecord] {
        let query = CKQuery(recordType: "PublicListing",
                            predicate: NSPredicate(format: "state == %@ AND expiresAt > %@", "published", now as NSDate))
        query.sortDescriptors = [NSSortDescriptor(key: "publishedAt", ascending: false)]
        let keys = ["ownerID", "category", "title", "details", "city", "priceXAF", "state", "publishedAt", "expiresAt"]
        let page = try await database.records(matching: query, desiredKeys: keys, resultsLimit: min(max(limit, 1), 50))
        return try page.matchResults.map { try KutanaCloudDecoding.listing(try $0.1.get(), now: now) }
    }
}

enum KutanaCloudDecoding {
    enum InvalidRecord: Error { case missing(String), notPublic, invalidPrice }
    private static func string(_ record: CKRecord, _ name: String) throws -> String {
        guard let value = record[name] as? String, !value.isEmpty else { throw InvalidRecord.missing(name) }
        return value
    }
    private static func id(_ value: String, _ field: String) throws -> UUID {
        guard let identifier = UUID(uuidString: value) else { throw InvalidRecord.missing(field) }
        return identifier
    }
    private static func date(_ record: CKRecord, _ name: String) throws -> Date {
        guard let value = record[name] as? Date else { throw InvalidRecord.missing(name) }
        return value
    }

    static func job(_ record: CKRecord) throws -> JobRecord {
        guard record.recordType == "PublicJob", try string(record, "state") == "published" else {
            throw InvalidRecord.notPublic
        }
        return JobRecord(id: try id(record.recordID.recordName, "recordName"),
                         author_id: try id(string(record, "ownerID"), "ownerID"),
                         title: try string(record, "title"), company: try string(record, "company"),
                         city: try string(record, "city"), contract_type: try string(record, "contract"),
                         description: try string(record, "details"), status: "published",
                         created_at: try date(record, "publishedAt"))
    }

    static func listing(_ record: CKRecord, now: Date) throws -> ListingRecord {
        let expires = try date(record, "expiresAt")
        guard record.recordType == "PublicListing", try string(record, "state") == "published", expires > now else {
            throw InvalidRecord.notPublic
        }
        guard let price = record["priceXAF"] as? Int64, price >= 0 else { throw InvalidRecord.invalidPrice }
        return ListingRecord(id: try id(record.recordID.recordName, "recordName"),
                             seller_id: try id(string(record, "ownerID"), "ownerID"),
                             category: try string(record, "category"), title: try string(record, "title"),
                             description: try string(record, "details"), city: try string(record, "city"),
                             price_xaf: price, status: "published", created_at: try date(record, "publishedAt"),
                             expires_at: expires)
    }
}
