import CloudKit
import CryptoKit
import Foundation
import os

/// CVs live only in a candidate's per-application private CloudKit zone.
/// The sole non-owner participant is the verified job creator (read-only).
actor KutanaPrivateApplicationTransfer {
    enum Rejection: Error, Equatable {
        case notConfirmed, accountUnavailable, wrongAccount, recipientChanged
        case invalidInvitation, invalidSavedRecord, invalidAccess, missingPDF, ownOffer
        case preparationFailed, saveUnconfirmed, attemptNotFound, pendingDifferentPDF, priorAttemptRequiresCheck
    }

    struct Review: Sendable {
        let id: UUID
        let jobID: UUID
        let applicant: CKRecord.ID
        let recruiter: CKRecord.ID
        fileprivate let pdf: KutanaApplicationPDF
        var pageCount: Int { pdf.pageCount }
        var verification: Verification {
            .init(id: id, jobID: jobID, applicant: applicant, recruiter: recruiter, pageCount: pageCount)
        }

        fileprivate init(id: UUID = UUID(), jobID: UUID, applicant: CKRecord.ID, recruiter: CKRecord.ID,
                         pdf: KutanaApplicationPDF) {
            self.id = id
            self.jobID = jobID
            self.applicant = applicant
            self.recruiter = recruiter
            self.pdf = pdf
        }
    }

    struct Verification: Sendable {
        fileprivate let id: UUID
        fileprivate let jobID: UUID
        fileprivate let applicant: CKRecord.ID
        fileprivate let recruiter: CKRecord.ID
        fileprivate let pageCount: Int
    }

    /// One local attempt per job and verified CloudKit applicant. No document, original filename,
    /// share URL, or clear-text private identifier is retained. The immutable reference is
    /// reserved before the record write, including if its response is lost or the app exits.
    struct Attempt: Codable, Equatable, Sendable {
        let id: UUID
        let recruiterProof: String
        let documentProof: String
        let pageCount: Int

        init(_ review: Review) {
            self.init(id: review.id, recruiter: review.recruiter, document: review.pdf)
        }

        init(id: UUID, recruiter: CKRecord.ID, document: KutanaApplicationPDF) {
            self.id = id
            recruiterProof = Self.proof(recruiter)
            documentProof = Self.digest(document.bytes)
            pageCount = document.pageCount
        }

        func canReuse(recruiter: CKRecord.ID, pdf: KutanaApplicationPDF) -> Bool {
            recruiterProof == Self.proof(recruiter)
                && pageCount == pdf.pageCount && documentProof == Self.digest(pdf.bytes)
        }

        func verification(jobID: UUID, applicant: CKRecord.ID, recruiter: CKRecord.ID) throws -> Verification {
            guard recruiterProof == Self.proof(recruiter) else { throw Rejection.recipientChanged }
            return .init(id: id, jobID: jobID, applicant: applicant, recruiter: recruiter, pageCount: pageCount)
        }

        static func key(jobID: UUID, applicant: CKRecord.ID) -> String {
            "kutana.pendingPrivateCV.v1." + digest(Data((jobID.uuidString + ":" + proof(applicant)).utf8))
        }

        fileprivate static func proof(_ id: CKRecord.ID) -> String {
            let components = [id.recordName, id.zoneID.zoneName, id.zoneID.ownerName]
            return digest(Data(components.map { "\($0.utf8.count):" + $0 }.joined().utf8))
        }

        private static func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// The sender view uses a single actor even as sheets are recreated; route-specific
    /// accounts are always verified, not provided by a client or a persisted marker.
    static let sender = KutanaPrivateApplicationTransfer()
    private var sending = Set<String>()

    private func attempt(jobID: UUID, applicant: CKRecord.ID) throws -> Attempt? {
        let key = Attempt.key(jobID: jobID, applicant: applicant)
        guard let value = UserDefaults.standard.object(forKey: key) else { return nil }
        guard let encoded = value as? Data, let attempt = try? JSONDecoder().decode(Attempt.self, from: encoded) else {
            // Corrupt local state is uncertain, not authorization for a new upload.
            throw Rejection.priorAttemptRequiresCheck
        }
        return attempt
    }

    func pendingVerification(jobID: UUID) async throws -> Verification? {
        let applicant = try await currentAccount()
        guard let attempt = try attempt(jobID: jobID, applicant: applicant) else { return nil }
        let recruiter = try await catalogue.verifiedContactRecipient(id: jobID, subject: .job)
        try await requireAccount(applicant)
        try Self.validateAccountAndRecipient(applicant: applicant, recruiter: recruiter)
        return try attempt.verification(jobID: jobID, applicant: applicant, recruiter: recruiter)
    }

    private static let log = Logger(subsystem: "fr.yaroconsulting.kutana", category: "application-transfer")

    /// Acknowledges a verified CloudKit save, not that a recruiter was notified.
    struct PendingInvitation: Sendable {
        let applicationID: UUID
        let jobID: UUID
        fileprivate let applicant: CKRecord.ID
        fileprivate let recruiter: CKRecord.ID
        fileprivate let shareID: CKRecord.ID
    }

    struct ReceivedApplication: Sendable {
        let applicationID: UUID
        let jobID: UUID
        let pdf: KutanaApplicationPDF
    }

    fileprivate enum Field {
        // These custom fields belong ONLY to PrivateApplicationCV, not PublicJob.
        static let jobID = "jobID"
        static let cv = "cvPDF"
        static let pageCount = "pageCount"
    }

    private let container: CKContainer
    private let catalogue: KutanaCloudCatalogue

    /// Pins catalogue verification, owner session and databases to the very same container.
    init() {
        let pinned = CKContainer(identifier: KutanaCloudCatalogue.identifier)
        self.container = pinned
        self.catalogue = KutanaCloudCatalogue(database: pinned.publicCloudDatabase)
    }

    /// No document data leaves the device while an applicant reviews.
    func review(jobID: UUID, pdf: KutanaApplicationPDF) async throws -> Review {
        let applicant = try await currentAccount()
        let recruiter = try await catalogue.verifiedContactRecipient(id: jobID, subject: .job)
        try await requireAccount(applicant)
        try Self.validateAccountAndRecipient(applicant: applicant, recruiter: recruiter)
        let previous = try attempt(jobID: jobID, applicant: applicant)
        if let previous, !previous.canReuse(recruiter: recruiter, pdf: pdf) {
            throw Rejection.pendingDifferentPDF
        }
        return Review(id: previous?.id ?? UUID(), jobID: jobID, applicant: applicant, recruiter: recruiter, pdf: pdf)
    }

    /// Saves an immutable review and named CKShare together. It does not send an invitation.
    /// Do not auto-retry after an ambiguous error, or create a second review to bypass a conflict.
    func prepareInvitation(for review: Review, confirmed: Bool) async throws -> PendingInvitation {
        guard confirmed else { throw Rejection.notConfirmed }
        try Task.checkCancellation()
        try await requireAccount(review.applicant)
        guard try await catalogue.verifiedContactRecipient(id: review.jobID, subject: .job) == review.recruiter else {
            throw Rejection.recipientChanged
        }

        let key = Attempt.key(jobID: review.jobID, applicant: review.applicant)
        guard sending.insert(key).inserted else { throw Rejection.priorAttemptRequiresCheck }
        defer { sending.remove(key) }
        let marker = Attempt(review)
        if let previous = try attempt(jobID: review.jobID, applicant: review.applicant) {
            guard previous == marker else { throw Rejection.priorAttemptRequiresCheck }
            do { return try await verifyExistingInvitation(review.verification) }
            catch Rejection.attemptNotFound {
                // Reuse the same UUID after a definitive missing record, never overwrite.
            } catch is CancellationError { throw CancellationError() }
            catch { throw Rejection.saveUnconfirmed }
        }

        let db = container.privateCloudDatabase
        let zone = KutanaPrivateCloud.makeZone(kind: .applicationCV, id: review.id)
        let root = KutanaPrivateCloud.makeRoot(kind: .applicationCV, id: review.id, zone: zone)
        let share = KutanaPrivateCloud.makePrivateShare(for: root)
        do {
            let member = try await container.shareParticipant(forUserRecordID: review.recruiter)
            try KutanaPrivateCloud.inviteReadOnly(member, expectedID: review.recruiter, ownerID: review.applicant, to: share)
        } catch {
            if let cloud = error as? CKError {
                Self.log.notice("CV recipient setup CloudKit code: \(cloud.code.rawValue, privacy: .public)")
            }
            throw Rejection.preparationFailed
        }
        try await requireAccount(review.applicant)
        do {
            let savedZone = try await db.save(zone)
            guard savedZone.zoneID == zone.zoneID else { throw Rejection.invalidSavedRecord }
        } catch {
            if let cloud = error as? CKError {
                Self.log.notice("CV private zone CloudKit code: \(cloud.code.rawValue, privacy: .public)")
            }
            throw Rejection.preparationFailed
        }

        // The validated PDF is written only when needed for CKAsset and removed on every
        // ordinary exit. No name, public locator, CV or listing title goes in share metadata.
        let staged = try Self.stage(review.pdf.bytes)
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        root[Field.jobID] = review.jobID.uuidString.lowercased() as CKRecordValue
        root[Field.pageCount] = NSNumber(value: review.pdf.pageCount)
        root[Field.cv] = CKAsset(fileURL: staged)

        // Pin the account again after the asynchronous zone operation.
        try await requireAccount(review.applicant)
        try Task.checkCancellation()
        UserDefaults.standard.set(try JSONEncoder().encode(marker), forKey: key)
        do {
            let update = try await db.modifyRecords(saving: [root, share], deleting: [],
                                                    savePolicy: .ifServerRecordUnchanged, atomically: true)
            guard let savedRoot = try update.saveResults[root.recordID]?.get(),
                  let savedShare = try update.saveResults[share.recordID]?.get() as? CKShare,
                  savedShare.recordID == share.recordID,
                  savedRoot[Field.cv] is CKAsset else { throw Rejection.invalidSavedRecord }
            return try await verifiedInvitation(root: savedRoot, share: savedShare,
                                                expectedRoot: root.recordID, check: review.verification)
        } catch {
            if let cloud = error as? CKError {
                Self.log.notice("CV private save CloudKit code: \(cloud.code.rawValue, privacy: .public)")
            }
            // Read back this exact attempt. Never write another CV after a lost
            // acknowledgement and never retrieve the document bytes to reconcile.
            try Task.checkCancellation()
            do { return try await verifyExistingInvitation(review.verification) }
            catch is CancellationError { throw CancellationError() }
            catch { throw Rejection.saveUnconfirmed }
        }
    }

    func verifyExistingInvitation(_ check: Verification) async throws -> PendingInvitation {
        try await requireAccount(check.applicant)
        guard try await catalogue.verifiedContactRecipient(id: check.jobID, subject: .job) == check.recruiter else {
            throw Rejection.recipientChanged
        }
        try await requireAccount(check.applicant)
        let zone = KutanaPrivateCloud.makeZone(kind: .applicationCV, id: check.id)
        let id = CKRecord.ID(recordName: check.id.uuidString.lowercased(), zoneID: zone.zoneID)
        let db = container.privateCloudDatabase
        let root: CKRecord
        do {
            let data = try await db.records(for: [id], desiredKeys: [Field.jobID, Field.pageCount])
            guard let saved = try data[id]?.get() else { throw Rejection.invalidSavedRecord }
            root = saved
        } catch let error as CKError where error.code == .unknownItem {
            // Only a missing ROOT permits preparing that very same ID again.
            throw Rejection.attemptNotFound
        }
        guard let shareID = root.share?.recordID, shareID.zoneID == id.zoneID,
              let share = try await db.record(for: shareID) as? CKShare, share.recordID == shareID else {
            throw Rejection.invalidSavedRecord
        }
        return try await verifiedInvitation(root: root, share: share, expectedRoot: id, check: check)
    }

    private func verifiedInvitation(root: CKRecord, share: CKShare, expectedRoot: CKRecord.ID,
                                    check: Verification) async throws -> PendingInvitation {
        guard root.recordID == expectedRoot, root.recordType == KutanaPrivateCloud.Kind.applicationCV.rawValue,
              share.recordID.zoneID == root.recordID.zoneID, root.share?.recordID == share.recordID,
              root.creatorUserRecordID == check.applicant,
              root[Field.jobID] as? String == check.jobID.uuidString.lowercased(),
              (root[Field.pageCount] as? NSNumber)?.intValue == check.pageCount,
              share.url != nil else { throw Rejection.invalidSavedRecord }
        try Self.verifyShare(share, applicant: check.applicant, recruiter: check.recruiter, acceptedOnly: false)
        try await requireAccount(check.applicant)
        try Task.checkCancellation()
        return PendingInvitation(applicationID: check.id, jobID: check.jobID, applicant: check.applicant,
                                 recruiter: check.recruiter, shareID: share.recordID)
    }

    /// Re-check the account and current private ACL immediately before giving the system
    /// sharing sheet a private invitation URL. This does not notify the recruiter.
    func privateSharingURL(for invitation: PendingInvitation) async throws -> URL {
        try Task.checkCancellation()
        try await requireAccount(invitation.applicant)
        guard try await catalogue.verifiedContactRecipient(id: invitation.jobID, subject: .job) == invitation.recruiter else {
            throw Rejection.recipientChanged
        }
        let db = container.privateCloudDatabase
        guard let share = try await db.record(for: invitation.shareID) as? CKShare,
              share.recordID == invitation.shareID, let url = share.url else {
            throw Rejection.invalidInvitation
        }
        try Self.verifyShare(share, applicant: invitation.applicant, recruiter: invitation.recruiter, acceptedOnly: false)
        try await requireAccount(invitation.applicant)
        try Task.checkCancellation()
        return url
    }

    /// Call only with CloudKit's inbound metadata (not a URL from a public listing).
    /// Accepts access on explicit confirmation, checks the live share and job, then fetches
    /// the file from the shared database. The PDF is never read from a public CloudKit location.
    func openInvitation(_ metadata: CKShare.Metadata, forJob expectedJobID: UUID? = nil,
                        confirmed: Bool) async throws -> ReceivedApplication {
        guard confirmed else { throw Rejection.notConfirmed }
        let reader = try await currentAccount()
        guard metadata.containerIdentifier == KutanaCloudCatalogue.identifier,
              metadata.share.publicPermission == .none,
              metadata.participantRole == .privateUser, metadata.participantPermission == .readOnly,
              let owner = metadata.ownerIdentity.userRecordID, owner != reader,
              let rootID = metadata.hierarchicalRootRecordID,
              let requestID = UUID(uuidString: rootID.recordName),
              rootID.recordName == requestID.uuidString.lowercased(),
              rootID.zoneID.zoneName == "cv-\(rootID.recordName)",
              rootID.zoneID.ownerName == owner.recordName,
              metadata.share.recordID.zoneID == rootID.zoneID else {
            throw Rejection.invalidInvitation
        }
        if let expectedJobID {
            guard try await catalogue.verifiedContactRecipient(id: expectedJobID, subject: .job) == reader else {
                throw Rejection.invalidAccess
            }
        }
        try await requireAccount(reader)
        switch metadata.participantStatus {
        case .pending:
            let accepted = try await container.accept(metadata)
            guard accepted.recordID == metadata.share.recordID else { throw Rejection.invalidInvitation }
        case .accepted: break
        default: throw Rejection.invalidAccess
        }

        try await requireAccount(reader)
        let db = container.sharedCloudDatabase
        let rootData = try await db.records(for: [rootID], desiredKeys: [Field.jobID, Field.pageCount])
        guard let root = try rootData[rootID]?.get(),
              root.recordID == rootID, root.recordType == KutanaPrivateCloud.Kind.applicationCV.rawValue,
              root.creatorUserRecordID == owner, root.share?.recordID == metadata.share.recordID,
              let jobField = root[Field.jobID] as? String,
              let jobID = UUID(uuidString: jobField), jobField == jobID.uuidString.lowercased(),
              expectedJobID == nil || jobID == expectedJobID,
              let share = try await db.record(for: metadata.share.recordID) as? CKShare,
              share.recordID == metadata.share.recordID else { throw Rejection.invalidAccess }
        try Self.verifyShare(share, applicant: owner, recruiter: reader, acceptedOnly: true)
        guard try await catalogue.verifiedContactRecipient(id: jobID, subject: .job) == reader else {
            throw Rejection.invalidAccess
        }

        try await requireAccount(reader)
        let payload = try await db.records(for: [rootID], desiredKeys: [Field.cv, Field.jobID, Field.pageCount])
        guard let record = try payload[rootID]?.get(), record.recordID == rootID,
              record.recordChangeTag == root.recordChangeTag, record.creatorUserRecordID == owner,
              record.share?.recordID == share.recordID,
              record[Field.jobID] as? String == jobID.uuidString.lowercased(),
              let file = (record[Field.cv] as? CKAsset)?.fileURL else { throw Rejection.missingPDF }
        let pdf = try Self.readStagedAsset(file)
        guard let pageCount = record[Field.pageCount] as? NSNumber, pageCount.intValue == pdf.pageCount else {
            throw Rejection.invalidSavedRecord
        }
        try await requireAccount(reader)
        return ReceivedApplication(applicationID: requestID, jobID: jobID, pdf: pdf)
    }

    /// A snapshot of imported applications only. We do not accept pending
    /// invitations, read any asset field, or look in a public database for CVs.
    /// A broken/inaccessible candidate share fails closed as unavailable.
    func importedApplicationCount(jobID: UUID, expectedRecruiter: CKRecord.ID) async throws -> Int {
        try await requireAccount(expectedRecruiter)
        guard try await catalogue.verifiedContactRecipient(id: jobID, subject: .job) == expectedRecruiter else {
            throw Rejection.invalidAccess
        }

        let database = container.sharedCloudDatabase
        let zones = try await database.allRecordZones()
        let rootIDs = zones.compactMap { Self.importedCVRoot(in: $0.zoneID) }
        var unique = Set<UUID>()
        for start in stride(from: 0, to: rootIDs.count, by: 40) {
            try Task.checkCancellation()
            try await requireAccount(expectedRecruiter)
            let batch = Array(rootIDs[start..<min(start + 40, rootIDs.count)])
            let metadata = try await database.records(for: batch, desiredKeys: [Field.jobID])
            for id in batch {
                guard let root = try metadata[id]?.get() else { throw Rejection.invalidAccess }
                // A successfully fetched foreign/malformed record is not an imported
                // application. A transport/permission failure, in contrast, leaves
                // the snapshot incomplete and must not silently lower the count.
                guard root.recordID == id, root.recordType == KutanaPrivateCloud.Kind.applicationCV.rawValue,
                      let job = root[Field.jobID] as? String, job == jobID.uuidString.lowercased(),
                      let candidate = root.creatorUserRecordID,
                      candidate != expectedRecruiter, candidate.recordName == id.zoneID.ownerName,
                      let shareID = root.share?.recordID, shareID.zoneID == id.zoneID,
                      let applicationID = UUID(uuidString: id.recordName) else { continue }
                guard let share = try await database.record(for: shareID) as? CKShare,
                      share.recordID == shareID else { continue }
                do {
                    try Self.verifyShare(share, applicant: candidate, recruiter: expectedRecruiter, acceptedOnly: true)
                } catch Rejection.invalidAccess {
                    continue
                }
                unique.insert(applicationID)
            }
        }

        try Task.checkCancellation()
        try await requireAccount(expectedRecruiter)
        guard try await catalogue.verifiedContactRecipient(id: jobID, subject: .job) == expectedRecruiter else {
            throw Rejection.invalidAccess
        }
        try await requireAccount(expectedRecruiter)
        return unique.count
    }

    static func importedCVRoot(in zone: CKRecordZone.ID) -> CKRecord.ID? {
        let prefix = KutanaPrivateCloud.Kind.applicationCV.privateZonePrefix + "-"
        guard zone.zoneName.hasPrefix(prefix), !zone.ownerName.isEmpty, zone.ownerName != CKCurrentUserDefaultName,
              let id = UUID(uuidString: String(zone.zoneName.dropFirst(prefix.count))),
              zone.zoneName == prefix + id.uuidString.lowercased() else { return nil }
        return CKRecord.ID(recordName: id.uuidString.lowercased(), zoneID: zone)
    }

    private func currentAccount() async throws -> CKRecord.ID {
        guard try await container.accountStatus() == .available else { throw Rejection.accountUnavailable }
        let identity = try await container.userRecordID()
        guard !identity.recordName.isEmpty, identity.recordName != CKCurrentUserDefaultName else {
            throw Rejection.wrongAccount
        }
        return identity
    }

    private func requireAccount(_ expected: CKRecord.ID) async throws {
        guard try await currentAccount() == expected else { throw Rejection.wrongAccount }
    }

    static func validateAccountAndRecipient(applicant: CKRecord.ID, recruiter: CKRecord.ID) throws {
        guard applicant != recruiter else { throw Rejection.ownOffer }
        guard !recruiter.recordName.isEmpty, recruiter.recordName != CKCurrentUserDefaultName else {
            throw Rejection.invalidAccess
        }
    }

    private static func verifyShare(_ share: CKShare, applicant: CKRecord.ID,
                                    recruiter: CKRecord.ID, acceptedOnly: Bool) throws {
        let owners = share.participants.filter { $0.role == .owner }
        let nonOwners = share.participants.filter { $0.role != .owner }
        try AccessPolicy.verify(publicPermission: share.publicPermission,
                                authenticatedOwner: owners.count == 1 ? owners.first?.userIdentity.userRecordID : nil,
                                peers: nonOwners.map {
                                    .init(id: $0.userIdentity.userRecordID, role: $0.role,
                                          permission: $0.permission, status: $0.acceptanceStatus)
                                }, expectedApplicant: applicant, expectedRecruiter: recruiter, acceptedOnly: acceptedOnly)
    }

    /// Pure form of the live ACL check, available to fake-data smoke tests.
    enum AccessPolicy {
        struct Peer {
            let id: CKRecord.ID?
            let role: CKShare.ParticipantRole
            let permission: CKShare.ParticipantPermission
            let status: CKShare.ParticipantAcceptanceStatus
        }

        static func verify(publicPermission: CKShare.ParticipantPermission, authenticatedOwner: CKRecord.ID?,
                           peers: [Peer], expectedApplicant: CKRecord.ID, expectedRecruiter: CKRecord.ID,
                           acceptedOnly: Bool) throws {
            guard publicPermission == .none, authenticatedOwner == expectedApplicant,
                  expectedApplicant != expectedRecruiter, peers.count == 1, let peer = peers.first,
                  peer.id == expectedRecruiter, peer.role == .privateUser, peer.permission == .readOnly,
                  peer.status == .accepted || (!acceptedOnly && peer.status == .pending) else {
                throw Rejection.invalidAccess
            }
        }
    }

    private static func stage(_ data: Data) throws -> URL {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("kutana-cv-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: NSNumber(value: 0o700)])
        let file = folder.appendingPathComponent("document.pdf")
        do {
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: file, options: [.atomic])
            #endif
            return file
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    private static func readStagedAsset(_ file: URL) throws -> KutanaApplicationPDF {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        // FileHandle can return short reads. Do not accept a partial document.
        var data = Data()
        let limit = KutanaApplicationPDF.maximumBytes + 1
        while data.count < limit {
            let amount = min(65_536, limit - data.count)
            guard let chunk = try handle.read(upToCount: amount), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        return try KutanaApplicationPDF(bytes: data)
    }
}

