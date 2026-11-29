import CloudKit
import Foundation

/// One message belongs to one explicitly shared outgoing stream. It is never
/// stored on a listing, public user profile or public database.
enum KutanaPrivateMessage {
    enum Rejection: Error, Equatable {
        case invalidText, invalidStream, wrongParticipant, notConfirmed, iCloudUnavailable, unexpectedReceipt
    }

    struct Draft: Sendable {
        let id: UUID
        let text: String

        init(text: String, id: UUID = UUID()) throws {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count <= 2000, clean.utf8.count <= 12_000 else { throw Rejection.invalidText }
            self.id = id
            self.text = clean
        }
    }

    struct Stream: Sendable {
        let rootID: CKRecord.ID
        let senderID: CKRecord.ID
        let recipientID: CKRecord.ID
    }

    static func makeRecord(_ draft: Draft, stream: Stream, at date: Date) throws -> CKRecord {
        guard validRoot(stream.rootID), stream.senderID != stream.recipientID else { throw Rejection.invalidStream }
        let id = CKRecord.ID(recordName: draft.id.uuidString.lowercased(), zoneID: stream.rootID.zoneID)
        let message = CKRecord(recordType: "PrivateMessage", recordID: id)
        message.parent = CKRecord.Reference(recordID: stream.rootID, action: .none)
        message["body"] = draft.text as CKRecordValue
        message["sentAt"] = date as CKRecordValue
        return message
    }

    static func validRoot(_ rootID: CKRecord.ID) -> Bool {
        guard let id = UUID(uuidString: rootID.recordName) else { return false }
        let expected = KutanaPrivateCloud.makeZone(kind: .outgoingConversation, id: id).zoneID.zoneName
        return rootID.zoneID.zoneName == expected
    }

    /// Does not trust a mutable sender key. Before saving, require CloudKit's
    /// system creator and the one explicitly invited reader on the same share.
    static func verify(root: CKRecord, share: CKShare, stream: Stream) throws {
        guard root.recordType == KutanaPrivateCloud.Kind.outgoingConversation.rawValue,
              root.recordID == stream.rootID, validRoot(stream.rootID),
              root.creatorUserRecordID == stream.senderID,
              root.share?.recordID == share.recordID, share.publicPermission == .none else {
            throw Rejection.invalidStream
        }
        let readers = share.participants.filter { $0.role != .owner }
        guard readers.count == 1, let reader = readers.first,
              reader.userIdentity.userRecordID == stream.recipientID, reader.permission == .readOnly else {
            throw Rejection.wrongParticipant
        }
    }
}
