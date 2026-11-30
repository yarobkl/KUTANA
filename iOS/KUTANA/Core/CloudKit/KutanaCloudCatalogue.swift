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

    struct Page<Item: Sendable>: Sendable {
        let items: [Item]
        let cursor: CKQueryOperation.Cursor?
    }

    private static let jobKeys = ["ownerID", "title", "company", "city", "contract", "details", "state", "publishedAt"]
    private static let listingKeys = ["ownerID", "category", "title", "details", "city", "priceXAF", "state", "publishedAt", "expiresAt", KutanaCloudListingMedia.countKey]

    func publishedJobs(limit: Int = 30, cursor: CKQueryOperation.Cursor? = nil, search: KutanaCloudSearch = .init()) async throws -> Page<JobRecord> {
        let page: (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?)
        if let cursor {
            page = try await database.records(continuingMatchFrom: cursor, desiredKeys: Self.jobKeys,
                                              resultsLimit: min(max(limit, 1), 50))
        } else {
            let base = NSPredicate(format: "state == %@", "published")
            let query = CKQuery(recordType: "PublicJob", predicate: search.predicate(base: base, filterKey: "contract"))
            query.sortDescriptors = [NSSortDescriptor(key: "publishedAt", ascending: false)]
            page = try await database.records(matching: query, desiredKeys: Self.jobKeys, resultsLimit: min(max(limit, 1), 50))
        }
        return Page(items: try page.matchResults.compactMap {
            let record = try $0.1.get()
            return try? KutanaCloudDecoding.job(record)
        }, cursor: page.queryCursor)
    }

    func publishedListings(limit: Int = 30, cursor: CKQueryOperation.Cursor? = nil,
                           search: KutanaCloudSearch = .init(), now: Date = .now) async throws -> Page<ListingRecord> {
        let page: (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?)
        if let cursor {
            page = try await database.records(continuingMatchFrom: cursor, desiredKeys: Self.listingKeys,
                                              resultsLimit: min(max(limit, 1), 50))
        } else {
            let base = NSPredicate(format: "state == %@ AND expiresAt > %@", "published", now as NSDate)
            let query = CKQuery(recordType: "PublicListing", predicate: search.predicate(base: base, filterKey: "category"))
            query.sortDescriptors = [NSSortDescriptor(key: "publishedAt", ascending: false)]
            page = try await database.records(matching: query, desiredKeys: Self.listingKeys, resultsLimit: min(max(limit, 1), 50))
        }
        return Page(items: try page.matchResults.compactMap {
            let record = try $0.1.get()
            return try? KutanaCloudDecoding.listing(record, now: now)
        }, cursor: page.queryCursor)
    }

    /// Pagination of the currently public catalogue, restricted using the
    /// immutable server creator on each result. The currently deployed search
    /// uses state/expiry; it does not depend on a new index on ___createdBy.
    func myPublishedJobs(creator: CKRecord.ID, cursor: CKQueryOperation.Cursor? = nil) async throws -> Page<JobRecord> {
        try await myPublished(creator: creator, subject: .job, keys: Self.jobKeys, cursor: cursor,
                             matching: NSPredicate(format: "state == %@", "published"), decode: KutanaCloudDecoding.job)
    }

    func myPublishedListings(creator: CKRecord.ID, cursor: CKQueryOperation.Cursor? = nil,
                             now: Date = .now) async throws -> Page<ListingRecord> {
        try await myPublished(creator: creator, subject: .listing, keys: Self.listingKeys, cursor: cursor,
                             matching: NSPredicate(format: "state == %@ AND expiresAt > %@", "published", now as NSDate)) {
            try KutanaCloudDecoding.listing($0, now: now)
        }
    }

    private func myPublished<Item: Sendable>(
        creator: CKRecord.ID, subject: KutanaCatalogueRecipient.Subject, keys: [CKRecord.FieldKey],
        cursor: CKQueryOperation.Cursor?, matching predicate: NSPredicate, decode: (CKRecord) throws -> Item
    ) async throws -> Page<Item> {
        let response: (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?)
        if let cursor {
            response = try await database.records(continuingMatchFrom: cursor, desiredKeys: keys, resultsLimit: 50)
        } else {
            let query = CKQuery(recordType: subject.rawValue, predicate: predicate)
            query.sortDescriptors = [NSSortDescriptor(key: "publishedAt", ascending: false)]
            response = try await database.records(matching: query, desiredKeys: keys, resultsLimit: 50)
        }
        let items: [Item] = try response.matchResults.compactMap { id, result in
            let record = try result.get()
            guard Self.isMyPublication(record, expectedID: id, subject: subject,
                                       systemCreator: record.creatorUserRecordID, account: creator) else { return nil }
            return try decode(record)
        }
        return Page(items: items, cursor: response.queryCursor)
    }

    static func isMyPublication(_ record: CKRecord, expectedID: CKRecord.ID,
                                subject: KutanaCatalogueRecipient.Subject, systemCreator: CKRecord.ID?,
                                account: CKRecord.ID) -> Bool {
        record.recordID == expectedID && record.recordType == subject.rawValue
            && record["state"] as? String == "published"
            && !account.recordName.isEmpty && account.recordName != CKCurrentUserDefaultName
            && systemCreator == account
    }

    /// Resolve a recipient from CloudKit system metadata, never the writable
    /// public ownerID or an email typed in a client form.
    func verifiedContactRecipient(id: UUID, subject: KutanaCatalogueRecipient.Subject, now: Date = .now) async throws -> CKRecord.ID {
        let recordID = CKRecord.ID(recordName: id.uuidString.lowercased())
        let response = try await database.records(for: [recordID], desiredKeys: ["state", "expiresAt"])
        guard let record = try response[recordID]?.get() else { throw KutanaCatalogueRecipient.Rejection.invalidTarget }
        return try KutanaCatalogueRecipient.resolve(record: record, expectedID: recordID, subject: subject,
                                                    systemCreator: record.creatorUserRecordID, now: now)
    }

    /// Gallery bytes are fetched on the detail screen only, for currently public listings.
    func listingGallery(id: UUID, now: Date = .now) async throws -> [Data] {
        let key = CKRecord.ID(recordName: id.uuidString.lowercased())
        let publicKeys = ["state", "expiresAt", KutanaCloudListingMedia.countKey]
        let metadata = try await database.records(for: [key], desiredKeys: publicKeys)
        guard let record = try metadata[key]?.get(), isVisibleListing(record, now: now),
              let count = record[KutanaCloudListingMedia.countKey] as? Int,
              (1...KutanaCloudListingMedia.imageKeys.count).contains(count) else { return [] }
        let imageKeys = Array(KutanaCloudListingMedia.imageKeys.prefix(count))
        let metadataWithImages = try await database.records(for: [key], desiredKeys: publicKeys + imageKeys)
        guard let withImages = try metadataWithImages[key]?.get(), isVisibleListing(withImages, now: now) else { return [] }
        return try imageKeys.compactMap { key in
            try KutanaCloudListingMedia.read(withImages[key] as? CKAsset, maximumBytes: 1_500_000)
        }
    }

    func listingCover(id: UUID, now: Date = .now) async throws -> Data? {
        let key = CKRecord.ID(recordName: id.uuidString.lowercased())
        let records = try await database.records(for: [key], desiredKeys: ["state", "expiresAt", KutanaCloudListingMedia.coverKey])
        guard let record = try records[key]?.get(), isVisibleListing(record, now: now) else { return nil }
        return try KutanaCloudListingMedia.read(record[KutanaCloudListingMedia.coverKey] as? CKAsset, maximumBytes: 180_000)
    }

    private func isVisibleListing(_ record: CKRecord, now: Date) -> Bool {
        record.recordType == "PublicListing" && (record["state"] as? String) == "published"
            && ((record["expiresAt"] as? Date).map { $0 > now } ?? false)
    }

    func bookmarkedJobs(_ ids: [UUID]) async throws -> [JobRecord] {
        try await bookmarked(ids, keys: Self.jobKeys, decode: KutanaCloudDecoding.job)
    }

    func bookmarkedListings(_ ids: [UUID], now: Date = .now) async throws -> [ListingRecord] {
        try await bookmarked(ids, keys: Self.listingKeys) { try KutanaCloudDecoding.listing($0, now: now) }
    }

    private func bookmarked<Item>(_ ids: [UUID], keys: [CKRecord.FieldKey], decode: (CKRecord) throws -> Item) async throws -> [Item] {
        var items: [Item] = []
        let recordIDs = ids.map { CKRecord.ID(recordName: $0.uuidString.lowercased()) }
        for start in stride(from: 0, to: recordIDs.count, by: 50) {
            let batch = Array(recordIDs[start..<min(start + 50, recordIDs.count)])
            let records = try await database.records(for: batch, desiredKeys: keys)
            for id in batch {
                guard let result = records[id] else { continue }
                do {
                    let record = try result.get()
                    if let value = try? decode(record) { items.append(value) }
                } catch let error as CKError where error.code == .unknownItem {
                    // Removed or inaccessible record: retain its local identifier for now.
                }
            }
        }
        return items
    }
}

/// Search the whole published collection without indexing details, mail,
/// CV content, private drafts, or other irrelevant fields.
struct KutanaCloudSearch: Equatable, Sendable {
    var text: String = ""
    var filter: String? = nil

    static func words(from text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "fr"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    var tokens: [String] {
        // Bound query size and keep the most specific words.
        let unique: Set<String> = Set(Self.words(from: text).map { word in String(word.prefix(24)) })
        let sorted = unique.sorted { left, right in
            if left.count == right.count { return left < right }
            return left.count > right.count
        }
        return Array(sorted.prefix(5))
    }

    static func prefixes(_ values: [String]) -> [String] {
        var unique = Set<String>()
        for value in values {
            let words = words(from: value)
            for word in words {
                let length = min(word.count, 24)
                guard length > 0 else { continue }
                for size in 1...length { unique.insert(String(word.prefix(size))) }
            }
        }
        return unique.sorted()
    }

    func predicate(base: NSPredicate, filterKey: String) -> NSPredicate {
        var terms = [base]
        if let filter {
            terms.append(NSPredicate(format: "%K == %@", filterKey, filter))
        }
        for token in tokens {
            terms.append(NSPredicate(format: "searchPrefixes CONTAINS %@", token))
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: terms)
    }
}

enum KutanaCatalogueResults {
    /// Ignore a previous server scope during the debounce of a new search.
    /// Local simulator fixtures are an unpaginated collection.
    static func canShow(loaded: KutanaCloudSearch?, requested: KutanaCloudSearch, inFixtures: Bool) -> Bool {
        inFixtures || loaded == requested
    }

    static func merge<T: Identifiable>(_ current: [T], with extra: [T]) -> [T] {
        var known = Set<T.ID>()
        return (current + extra).filter { known.insert($0.id).inserted }
    }

    static func matches(_ query: String, values: [String]) -> Bool {
        let indexedWords = values.flatMap(KutanaCloudSearch.words)
        return KutanaCloudSearch.words(from: query).allSatisfy { token in
            indexedWords.contains { $0.hasPrefix(token) }
        }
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
                             expires_at: expires, photo_count: record[KutanaCloudListingMedia.countKey] as? Int)
    }
}


/// This boundary must be used before creating a share or transferring a CV.
enum KutanaCatalogueRecipient {
    enum Subject: String, Sendable { case job = "PublicJob", listing = "PublicListing" }
    enum Rejection: Error, Equatable { case invalidTarget, creatorUnavailable }
    /// Call only after both IDs were obtained from the same real CloudKit
    /// container: the current account and the record's verified system creator.
    static func isCurrentAccount(_ creator: CKRecord.ID, account: CKRecord.ID) -> Bool {
        creator == account
    }

    static func resolve(record: CKRecord, expectedID: CKRecord.ID, subject: Subject,
                        systemCreator: CKRecord.ID?, now: Date) throws -> CKRecord.ID {
        guard record.recordID == expectedID, record.recordType == subject.rawValue,
              record["state"] as? String == "published" else { throw Rejection.invalidTarget }
        if subject == .listing {
            guard let expiry = record["expiresAt"] as? Date, expiry > now else { throw Rejection.invalidTarget }
        }
        guard let systemCreator, !systemCreator.recordName.isEmpty,
              systemCreator.recordName != CKCurrentUserDefaultName else { throw Rejection.creatorUnavailable }
        return systemCreator
    }
}
