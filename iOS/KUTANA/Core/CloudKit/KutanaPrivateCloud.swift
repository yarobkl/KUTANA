import CloudKit
import Foundation

/// Scope boundaries for the migration. A CV and an outgoing conversation stream
/// are never in the public database and never share a zone with other recipients.
/// A two-way chat will combine two streams: each sender owns their own and gives
/// the other person only read permission. A recipient cannot edit the sender's text.
enum KutanaPrivateCloud {
    enum Kind: String, Sendable {
        case outgoingConversation = "PrivateOutgoingConversation"
        case applicationCV = "PrivateApplicationCV"

        var privateZonePrefix: String {
            switch self {
            case .outgoingConversation: "conversation"
            case .applicationCV: "cv"
            }
        }
    }

    enum BoundaryError: Error { case invalidIdentity, unsafeShare }

    static func makeZone(kind: Kind, id: UUID) -> CKRecordZone {
        CKRecordZone(zoneName: "\(kind.privateZonePrefix)-\(id.uuidString.lowercased())")
    }

    static func makeRoot(kind: Kind, id: UUID, zone: CKRecordZone) -> CKRecord {
        let record = CKRecord(recordType: kind.rawValue,
                              recordID: CKRecord.ID(recordName: id.uuidString.lowercased(), zoneID: zone.zoneID))
        if case .outgoingConversation = kind {
            record["schemaVersion"] = NSNumber(value: 1)
        }
        return record
    }

    static func makePrivateShare(for root: CKRecord) -> CKShare {
        let share = CKShare(rootRecord: root)
        share.publicPermission = .none
        // Deliberately do not copy document names, listing titles or chat text
        // into the invitation metadata.
        share[CKShare.SystemFieldKey.title] = "KUTANA" as CKRecordValue
        return share
    }

    /// Called only with a participant resolved by CloudKit after an explicit
    /// user action. This method never widens the share to a public link.
    static func inviteReadOnly(_ participant: CKShare.Participant, expectedID: CKRecord.ID,
                               ownerID: CKRecord.ID, to share: CKShare) throws {
        guard participant.userIdentity.userRecordID == expectedID, expectedID != ownerID,
              participant.role != .owner else { throw BoundaryError.invalidIdentity }
        guard share.publicPermission == .none else { throw BoundaryError.unsafeShare }
        participant.permission = .readOnly
        share.addParticipant(participant)
    }
}
