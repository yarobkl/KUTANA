import CloudKit
import CryptoKit
import Foundation
import os

/// Public publication only. Reconciliation always uses the same immutable record ID,
/// never a catalogue search (which can lag or be filtered), never an overwrite.
actor KutanaCloudPublication {
    enum Kind: String, Sendable {
        case listing = "PublicListing"
        case job = "PublicJob"
    }

    enum Draft: Sendable {
        case listing(ListingDraftInput, photos: [KutanaListingPhotoDraft] = [])
        case job(JobDraftInput)

        var kind: Kind {
            switch self { case .listing: .listing; case .job: .job }
        }
    }

    struct Review: Sendable {
        let draft: Draft
        let id: UUID

        init(_ draft: Draft, id: UUID = UUID()) {
            self.draft = draft
            self.id = id
        }
    }

    struct SavedRecord: Sendable {
        let id: CKRecord.ID
        let creator: CKRecord.ID?
        let kind: String
        let state: String?

        init(id: CKRecord.ID, creator: CKRecord.ID?, kind: String, state: String?) {
            self.id = id
            self.creator = creator
            self.kind = kind
            self.state = state
        }

        init(_ record: CKRecord) {
            self.init(id: record.recordID, creator: record.creatorUserRecordID,
                      kind: record.recordType, state: record["state"] as? String)
        }
    }

    enum Rejection: Error, Equatable {
        case notConfirmed, iCloudUnavailable, unexpectedSavedRecord, serverRefused, localPreparationFailed, pendingDraftMismatch
    }

    enum Verification: Equatable, Sendable {
        case published, missing, unresolved
    }

    nonisolated static func shouldSignalSuccess(from wasConfirmed: Bool, to isConfirmed: Bool) -> Bool {
        !wasConfirmed && isConfirmed
    }

    /// Only a random ID and one-way digests are retained; never store the
    /// form fields, images, CloudKit system ID or Apple sign-in ID.
    struct Pending: Codable, Equatable, Sendable {
        let id: UUID
        let content: String
        let owner: String
        var feedbackPresented: Bool? = nil

        func matchesIntent(_ other: Self) -> Bool {
            id == other.id && content == other.content && owner == other.owner
        }
    }

    /// Consumed only once, on the main actor after the UI receives a confirmed
    /// receipt. Keeps the vibration one-shot even if the sheet or app reopens
    /// before the person dismisses the receipt.
    @MainActor static func claimSuccessFeedback(_ id: UUID, kind: Kind, scope: String) -> Bool {
        guard var receipt = pending(kind: kind, scope: scope), receipt.id == id,
              receipt.feedbackPresented != true else { return false }
        receipt.feedbackPresented = true
        store(receipt, kind: kind, scope: scope)
        return true
    }

    nonisolated static func pending(kind: Kind, scope: String) -> Pending? {
        guard let data = UserDefaults.standard.data(forKey: pendingKey(kind, scope)) else { return nil }
        return try? JSONDecoder().decode(Pending.self, from: data)
    }

    private nonisolated static func pendingKey(_ kind: Kind, _ scope: String) -> String {
        "kutana.pendingPublication.v1." + kind.rawValue + "." + digest(Data(scope.utf8))
    }

    private nonisolated static func store(_ pending: Pending?, kind: Kind, scope: String) {
        let key = pendingKey(kind, scope)
        if let pending, let encoded = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(encoded, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func fingerprint(_ draft: Draft) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        switch draft {
        case .job(let input):
            return digest(try encoder.encode(input))
        case .listing(let input, let photos):
            let parts = [digest(try encoder.encode(input))] + photos.map { digest($0.jpeg) }
            return digest(Data(parts.joined(separator: ":").utf8))
        }
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let creatorID: () async throws -> CKRecord.ID
    private let createRecord: (CKRecord) async throws -> SavedRecord
    private let prepareMedia: ([KutanaListingPhotoDraft], CKRecord) throws -> URL?
    private let fetchRecord: (CKRecord.ID) async throws -> SavedRecord?
    private static let log = Logger(subsystem: "fr.yaroconsulting.kutana", category: "publication")

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         creatorID: @escaping () async throws -> CKRecord.ID,
         createRecord: @escaping (CKRecord) async throws -> SavedRecord,
         fetchRecord: @escaping (CKRecord.ID) async throws -> SavedRecord? = { _ in nil },
         prepareMedia: @escaping ([KutanaListingPhotoDraft], CKRecord) throws -> URL? = KutanaCloudListingMedia.prepare) {
        self.accountStatus = accountStatus
        self.creatorID = creatorID
        self.createRecord = createRecord
        self.fetchRecord = fetchRecord
        self.prepareMedia = prepareMedia
    }

    static func live(container: CKContainer) -> KutanaCloudPublication {
        KutanaCloudPublication(
            accountStatus: { try await container.accountStatus() },
            creatorID: { try await container.userRecordID() },
            createRecord: { newRecord in
                let result = try await container.publicCloudDatabase.modifyRecords(
                    saving: [newRecord], deleting: [],
                    savePolicy: .ifServerRecordUnchanged, atomically: true
                )
                guard let saved = try result.saveResults[newRecord.recordID]?.get() else {
                    throw Rejection.unexpectedSavedRecord
                }
                return SavedRecord(saved)
            },
            fetchRecord: { id in
                do {
                    let result = try await container.publicCloudDatabase.records(for: [id], desiredKeys: ["state"])
                    guard let record = try result[id]?.get() else { throw Rejection.unexpectedSavedRecord }
                    return SavedRecord(record)
                } catch let error as CKError where error.code == .unknownItem {
                    return nil
                }
            }
        )
    }

    @discardableResult
    func publish(_ review: Review, confirmed: Bool, scope: String? = nil, now: Date = .now) async throws -> UUID {
        guard confirmed else { throw Rejection.notConfirmed }
        let creator = try await currentCreator()
        let displayID = KutanaPublicRecordFactory.displayID(for: creator)
        let kind = review.draft.kind
        let pending = scope.flatMap { Self.pending(kind: kind, scope: $0) }
        let marker = Pending(id: review.id, content: try Self.fingerprint(review.draft),
                             owner: displayID.uuidString)
        if let pending, !pending.matchesIntent(marker) { throw Rejection.pendingDraftMismatch }
        let retrying = pending != nil
        let recordID = CKRecord.ID(recordName: review.id.uuidString.lowercased())
        if retrying {
            switch await verify(recordID, kind: kind, creator: creator) {
            case .published:
                guard try await currentCreator() == creator else { throw Rejection.iCloudUnavailable }
                return review.id
            case .unresolved: throw Rejection.unexpectedSavedRecord
            case .missing: break
            }
        }

        let record: CKRecord
        var directory: URL?
        defer { KutanaCloudListingMedia.remove(directory) }
        switch review.draft {
        case .listing(let input, let photos):
            record = KutanaPublicRecordFactory.listing(input, id: review.id, displayID: displayID, publishedAt: now)
            // Confirm an existing publication before touching temporary photo files.
            do { directory = try prepareMedia(photos, record) }
            catch { throw Rejection.localPreparationFailed }
        case .job(let input):
            record = KutanaPublicRecordFactory.job(input, id: review.id, displayID: displayID, publishedAt: now)
        }

        guard try await currentCreator() == creator else { throw Rejection.iCloudUnavailable }
        try Task.checkCancellation()
        if let scope {
            // Another caller may have advanced the journal during the awaits above.
            let latest = Self.pending(kind: kind, scope: scope)
            guard latest == pending else { throw Rejection.pendingDraftMismatch }
            Self.store(latest ?? marker, kind: kind, scope: scope)
        }
        do {
            let saved = try await createRecord(record)
            if matches(saved, id: record.recordID, kind: kind, creator: creator) {
                guard (try? await currentCreator()) == creator else { throw Rejection.unexpectedSavedRecord }
                return review.id
            }
            Self.log.notice("Save response lacked matching authoritative publication metadata")
        } catch {
            // Diagnostics must never include record IDs, account IDs, draft fields, or raw CloudKit error strings.
            if let cloudError = Self.itemError(error, id: record.recordID) as? CKError {
                Self.log.notice("Publication save CloudKit error code: \(cloudError.code.rawValue, privacy: .public)")
                if !retrying && Self.isDefinitiveRefusal(cloudError.code) {
                    if let scope { Self.store(nil, kind: kind, scope: scope) }
                    throw Rejection.serverRefused
                }
            }
        }

        if await verify(record.recordID, kind: kind, creator: creator) == .published,
           (try? await currentCreator()) == creator { return review.id }
        throw Rejection.unexpectedSavedRecord
    }

    /// Safe to expose as a "Vérifier" button: no CloudKit write ever occurs here.
    func check(_ id: UUID, kind: Kind, scope: String? = nil) async throws -> Verification {
        let creator = try await currentCreator()
        if let scope {
            guard let marker = Self.pending(kind: kind, scope: scope), marker.id == id,
                  marker.owner == KutanaPublicRecordFactory.displayID(for: creator).uuidString
            else { return .unresolved }
        }
        let result = await verify(CKRecord.ID(recordName: id.uuidString.lowercased()), kind: kind, creator: creator)
        guard try await currentCreator() == creator else { throw Rejection.iCloudUnavailable }
        return result
    }

    /// Keep the receipt across process interruption until the verified success
    /// screen is acknowledged explicitly, including after a sheet swipe.
    nonisolated static func acknowledge(_ id: UUID, kind: Kind, scope: String) {
        guard pending(kind: kind, scope: scope)?.id == id else { return }
        store(nil, kind: kind, scope: scope)
    }

    private func currentCreator() async throws -> CKRecord.ID {
        do {
            guard try await accountStatus() == .available else { throw Rejection.iCloudUnavailable }
            return try await creatorID()
        } catch { throw Rejection.iCloudUnavailable }
    }

    private func verify(_ id: CKRecord.ID, kind: Kind, creator: CKRecord.ID) async -> Verification {
        do {
            guard let saved = try await fetchRecord(id) else { return .missing }
            return matches(saved, id: id, kind: kind, creator: creator) ? .published : .unresolved
        } catch {
            if let cloudError = error as? CKError {
                Self.log.notice("Publication verification CloudKit error code: \(cloudError.code.rawValue, privacy: .public)")
            }
            return .unresolved
        }
    }

    private func matches(_ saved: SavedRecord, id: CKRecord.ID, kind: Kind, creator: CKRecord.ID) -> Bool {
        saved.id == id && saved.creator == creator && saved.kind == kind.rawValue && saved.state == "published"
    }

    private static func itemError(_ error: Error, id: CKRecord.ID) -> Error {
        guard let cloudError = error as? CKError, cloudError.code == .partialFailure else { return error }
        return cloudError.partialErrorsByItemID?[id] ?? error
    }

    private static func isDefinitiveRefusal(_ code: CKError.Code) -> Bool {
        switch code {
        case .permissionFailure, .invalidArguments, .constraintViolation, .badContainer, .missingEntitlement, .quotaExceeded, .notAuthenticated:
            true
        default:
            false
        }
    }
}
