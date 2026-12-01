import CloudKit
import Foundation

/// CloudKit catalogue adapter for the Apple-only migration. The read path is
/// deliberately independent of session tokens, profile PII and private records.
actor KutanaCloudCatalogue {
    static let identifier = "iCloud.fr.yaroconsulting.kutana"
    private let database: CKDatabase
    private nonisolated let covers = KutanaPublicListingCoverCache()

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
        let result = try await database.records(for: [key], desiredKeys: KutanaCloudListingMedia.galleryKeys)
        guard let record = try result[key]?.get(), isVisibleListing(record, now: now) else { return [] }
        return try KutanaCloudListingMedia.readGallery(from: record)
    }

    nonisolated func readyListingCover(id: UUID) -> Data? {
        covers.peek(id)
    }

    func listingCover(id: UUID) async throws -> Data? {
        try await covers.read(id) { [self] in try await loadListingCover(id) }
    }

    /// Placeholder for a gallery already in flight; this never starts a thumbnail request.
    func cachedListingCover(id: UUID) async -> Data? {
        covers.peek(id)
    }

    /// Schedules only the leading rows, never waits for a photo before showing text.
    func primeListingCovers(_ identifiers: [UUID]) async {
        await covers.prime(identifiers) { [self] id in try await loadListingCover(id) }
    }

    private func loadListingCover(_ id: UUID) async throws -> KutanaPublicListingCoverCache.Payload? {
        let key = CKRecord.ID(recordName: id.uuidString.lowercased())
        let records = try await database.records(for: [key], desiredKeys: ["state", "expiresAt", KutanaCloudListingMedia.coverKey])
        guard let item = records[key] else { throw CoverError.missingResult }
        let record: CKRecord
        do { record = try item.get() }
        catch let error as CKError where error.code == .unknownItem { return nil }
        guard record.recordID == key, isVisibleListing(record, now: .now),
              let expiry = record["expiresAt"] as? Date else { return nil }
        let bytes = try KutanaCloudListingMedia.read(record[KutanaCloudListingMedia.coverKey] as? CKAsset, maximumBytes: 180_000)
        return .init(bytes: bytes, expiresAt: expiry)
    }

    private enum CoverError: Error { case missingResult }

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

/// A short-lived RAM cache exclusively for verified public listing thumbnails. Shared
/// tasks survive cancelled tab/row view work, and network failures are not cached as empty.
actor KutanaPublicListingCoverCache {
    struct Payload: Sendable { let bytes: Data?; let expiresAt: Date }
    private struct Entry {
        let payload: Payload
        let validUntil: Date
        var lastAccess: Date
    }
    private struct Flight {
        let token: UUID
        let task: Task<Payload?, Error>
    }

    // Short, memory-only critical section shared with the first SwiftUI render.
    // CloudKit access and in-flight request handling remain asynchronous.
    private final class ReadyRows: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [UUID: Entry] = [:]

        func update<T>(_ change: (inout [UUID: Entry]) -> T) -> T {
            lock.withLock { change(&entries) }
        }
    }

    private nonisolated let clock: @Sendable () -> Date
    private nonisolated let rows = ReadyRows()
    private var active: [UUID: Flight] = [:]
    private static let leadingLimit = 4
    private static let maximumConcurrent = 8
    private static let maximumEntries = 48
    private static let maximumBytes = 5_000_000

    init(clock: @escaping @Sendable () -> Date = { .now }) { self.clock = clock }

    nonisolated func peek(_ id: UUID) -> Data? { hit(id)?.payload.bytes }

    func read(_ id: UUID, using fetch: @escaping @Sendable () async throws -> Payload?) async throws -> Data? {
        try Task.checkCancellation()
        if let hit = hit(id) { return hit.payload.bytes }
        while active[id] == nil, active.count >= Self.maximumConcurrent, let running = active.values.first {
            _ = await running.task.result
            try Task.checkCancellation()
            if let hit = hit(id) { return hit.payload.bytes }
        }
        let result = try await (active[id] ?? start(id, using: fetch)).task.value
        try Task.checkCancellation()
        guard let result, result.expiresAt > clock() else { return nil }
        return result.bytes
    }

    func prime(_ identifiers: [UUID], using fetch: @escaping @Sendable (UUID) async throws -> Payload?) {
        var seen = Set<UUID>()
        for id in identifiers.filter({ seen.insert($0).inserted }).prefix(Self.leadingLimit) {
            if active.count >= Self.maximumConcurrent { return }
            if hit(id) == nil, active[id] == nil { _ = start(id) { try await fetch(id) } }
        }
    }

    private nonisolated func hit(_ id: UUID) -> Entry? {
        let now = clock()
        return rows.update { entries in
            guard var entry = entries[id] else { return nil }
            guard entry.validUntil > now else { entries[id] = nil; return nil }
            entry.lastAccess = now
            entries[id] = entry
            return entry
        }
    }

    private func start(_ id: UUID, using fetch: @escaping @Sendable () async throws -> Payload?) -> Flight {
        let token = UUID()
        let task = Task<Payload?, Error>(priority: .userInitiated) {
            do {
                let payload = try await fetch()
                finish(id, token: token, payload: payload)
                return payload
            } catch {
                finish(id, token: token, payload: nil)
                throw error
            }
        }
        let flight = Flight(token: token, task: task)
        active[id] = flight
        return flight
    }

    private func finish(_ id: UUID, token: UUID, payload: Payload?) {
        guard active[id]?.token == token else { return }
        active[id] = nil
        let now = clock()
        guard let payload, payload.expiresAt > now, (payload.bytes?.count ?? 0) <= 180_000 else { return }
        let ttl: TimeInterval = payload.bytes == nil ? 20 : 90
        rows.update { entries in
            entries = entries.filter { $0.value.validUntil > now }
            entries[id] = Entry(payload: payload, validUntil: min(payload.expiresAt, now.addingTimeInterval(ttl)), lastAccess: now)
            while entries.count > Self.maximumEntries || entries.values.reduce(0, { $0 + ($1.payload.bytes?.count ?? 0) }) > Self.maximumBytes {
                guard let oldest = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key else { break }
                entries[oldest] = nil
            }
        }
    }
}

enum KutanaCatalogueReadFeedback: Equatable {
    case loading, ready, stale, unavailable

    init(hasMatchingSnapshot: Bool, isRefreshing: Bool, currentScopeFailed: Bool) {
        if hasMatchingSnapshot {
            self = !isRefreshing && currentScopeFailed ? .stale : .ready
        } else {
            self = !isRefreshing && currentScopeFailed ? .unavailable : .loading
        }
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
