import CloudKit
import Foundation

/// Read native messages from one explicitly approved stream. No listing record,
/// global public query, external service or sharing side effect is involved.
actor KutanaPrivateConversationRead {
    enum Direction: Equatable, Sendable { case outgoing, incoming }
    enum Rejection: Error, Equatable { case noICloud, wrongAccount, missingShare }

    struct Message: Identifiable, Sendable {
        let id: UUID
        let text: String
        let sentAt: Date
        let isMine: Bool
    }

    private let accountStatus: () async throws -> CKAccountStatus
    private let currentUser: () async throws -> CKRecord.ID
    private let syntheticSystemCreator: (CKRecord) -> CKRecord.ID?
    private let verifiedRead: (KutanaPrivateMessage.Stream, Direction) async throws -> [CKRecord]

    init(accountStatus: @escaping () async throws -> CKAccountStatus,
         currentUser: @escaping () async throws -> CKRecord.ID,
         syntheticSystemCreator: @escaping (CKRecord) -> CKRecord.ID? = { _ in nil },
         verifiedRead: @escaping (KutanaPrivateMessage.Stream, Direction) async throws -> [CKRecord]) {
        self.accountStatus = accountStatus
        self.currentUser = currentUser
        self.syntheticSystemCreator = syntheticSystemCreator
        self.verifiedRead = verifiedRead
    }

    static func live(container: CKContainer) -> KutanaPrivateConversationRead {
        KutanaPrivateConversationRead(
            accountStatus: { try await container.accountStatus() },
            currentUser: { try await container.userRecordID() },
            verifiedRead: { stream, direction in
                let database = direction == .outgoing ? container.privateCloudDatabase : container.sharedCloudDatabase
                let root = try await database.record(for: stream.rootID)
                guard let reference = root.share,
                      let share = try await database.record(for: reference.recordID) as? CKShare else {
                    throw Rejection.missingShare
                }
                try KutanaPrivateMessage.verify(root: root, share: share, stream: stream)
                // Zone is dedicated to a single outgoing stream. Still check each
                // record's parent, actual system creator, ID and bounded contents.
                let query = CKQuery(recordType: "PrivateMessage", predicate: NSPredicate(value: true))
                query.sortDescriptors = [NSSortDescriptor(key: "sentAt", ascending: false)]
                let page = try await database.records(matching: query, inZoneWith: stream.rootID.zoneID,
                                                      desiredKeys: ["body", "sentAt"], resultsLimit: 40)
                return try page.matchResults.map { try $0.1.get() }
            }
        )
    }

    func recent(_ stream: KutanaPrivateMessage.Stream, direction: Direction) async throws -> [Message] {
        guard KutanaPrivateMessage.validRoot(stream.rootID), stream.senderID != stream.recipientID else {
            throw KutanaPrivateMessage.Rejection.invalidStream
        }
        guard try await accountStatus() == .available else { throw Rejection.noICloud }
        let expectedAccount = direction == .outgoing ? stream.senderID : stream.recipientID
        guard try await currentUser() == expectedAccount else { throw Rejection.wrongAccount }
        let records = try await verifiedRead(stream, direction)
        try Task.checkCancellation()
        guard try await currentUser() == expectedAccount else { throw Rejection.wrongAccount }
        // The live factory never supplies a stand-in. Real records must pass
        // the immutable CloudKit creator check in decode(_:for:isMine:).
        return records.compactMap {
            Self.decode($0, for: stream, isMine: direction == .outgoing, syntheticCreator: syntheticSystemCreator($0))
        }
            .sorted { $0.sentAt == $1.sentAt ? $0.id.uuidString < $1.id.uuidString : $0.sentAt < $1.sentAt }
    }

    static func decode(_ record: CKRecord, for stream: KutanaPrivateMessage.Stream,
                       isMine: Bool, syntheticCreator: CKRecord.ID? = nil) -> Message? {
        guard record.recordType == "PrivateMessage",
              record.recordID.zoneID == stream.rootID.zoneID,
              record.parent?.recordID == stream.rootID,
              (syntheticCreator ?? record.creatorUserRecordID) == stream.senderID,
              let id = UUID(uuidString: record.recordID.recordName),
              let body = record["body"] as? String,
              let validDraft = try? KutanaPrivateMessage.Draft(text: body, id: id),
              let date = record["sentAt"] as? Date else { return nil }
        return Message(id: id, text: validDraft.text, sentAt: date, isMine: isMine)
    }
}
