import CloudKit
import Foundation

struct KutanaPrivateConversationRouteSmoke {
    static func verify() async throws {
        let sender = CKRecord.ID(recordName: "test-sender")
        let recipient = CKRecord.ID(recordName: "test-recipient")
        let stranger = CKRecord.ID(recordName: "test-other-account")
        let root = makeRoot(owner: sender.recordName)
        let peerReply = makeRoot(owner: recipient.recordName)
        let share = CKRecord.ID(recordName: "mock-share", zoneID: root.zoneID)
        let container = KutanaCloudCatalogue.identifier

        enum Variant {
            case valid, accepted, wrongContainer, noRoot, cvRoot, shareIsRoot, wrongZone
            case noOwner, selfOwner, wrongOwner, publicRole, writePermission, bothStatuses
            case neitherStatus, publicAccess
        }
        func facts(_ variant: Variant = .valid) -> KutanaPrivateConversationRoute.InvitationFacts {
            let cvRoot = CKRecord.ID(recordName: root.recordName,
                                     zoneID: .init(zoneName: "cv-\(root.recordName)", ownerName: sender.recordName))
            let shareID: CKRecord.ID
            switch variant {
            case .shareIsRoot: shareID = root
            case .wrongZone: shareID = CKRecord.ID(recordName: "share", zoneID: peerReply.zoneID)
            default: shareID = share
            }
            let ownerID: CKRecord.ID?
            switch variant {
            case .noOwner: ownerID = nil
            case .selfOwner: ownerID = recipient
            case .wrongOwner: ownerID = stranger
            default: ownerID = sender
            }
            return .init(containerIdentifier: variant == .wrongContainer ? "iCloud.other" : container,
                         rootID: variant == .noRoot ? nil : variant == .cvRoot ? cvRoot : root,
                         shareID: shareID, ownerID: ownerID,
                         isPrivateParticipant: variant != .publicRole, isReadOnly: variant != .writePermission,
                         isPending: variant != .accepted && variant != .neitherStatus,
                         isAccepted: variant == .bothStatuses || variant == .accepted,
                         publicAccessIsDisabled: variant != .publicAccess)
        }

        let incoming = try facts().stream(containerIdentifier: container, recipientID: recipient, expectedSender: sender)
        precondition(incoming.rootID == root && incoming.senderID == sender && incoming.recipientID == recipient)
        _ = try facts(.accepted).stream(containerIdentifier: container, recipientID: recipient)
        let invalid: [Variant] = [
            .wrongContainer, .noRoot, .cvRoot, .shareIsRoot, .wrongZone,
            .noOwner, .selfOwner, .wrongOwner, .publicRole, .writePermission,
            .bothStatuses, .neitherStatus, .publicAccess
        ]
        for fixture in invalid {
            do {
                _ = try facts(fixture).stream(containerIdentifier: container, recipientID: recipient, expectedSender: sender)
                fatalError("Invalid invitation allowed")
            } catch KutanaPrivateConversationRoute.Rejection.invalidInvitation {}
        }

        let outgoing = KutanaPrivateMessage.Stream(rootID: peerReply, senderID: recipient, recipientID: sender)
        let pair = try KutanaConversationPair(outgoing: outgoing, incoming: incoming,
                                              expectedAccount: recipient, expectedPeer: sender)
        do {
            _ = try KutanaConversationPair(outgoing: outgoing, incoming: incoming,
                                           expectedAccount: stranger, expectedPeer: sender)
            fatalError("Third account got a paired conversation")
        } catch KutanaConversationPair.Rejection.invalidPair {}
        do {
            _ = try KutanaConversationPair(outgoing: incoming, incoming: incoming,
                                           expectedAccount: recipient, expectedPeer: sender)
            fatalError("An incoming share may never be a writable outbox")
        } catch KutanaConversationPair.Rejection.invalidPair {}

        let earlier = Date(timeIntervalSince1970: 1000)
        let later = earlier.addingTimeInterval(1)
        let commonID = UUID()
        let mine = KutanaPrivateConversationRead.Message(id: commonID, text: "M", sentAt: later, isMine: true)
        let theirs = KutanaPrivateConversationRead.Message(id: commonID, text: "T", sentAt: earlier, isMine: false)
        let combined = try KutanaConversationPair.merge(mine: [mine], theirs: [theirs])
        precondition(combined.first?.message.text == "T" && combined.last?.message.text == "M")
        precondition(combined.first?.id != combined.last?.id)
        do {
            _ = try KutanaConversationPair.merge(mine: [theirs], theirs: [mine])
            fatalError("Contradictory direction was accepted")
        } catch KutanaConversationPair.Rejection.inconsistentRead {}

        let immutable = try pair.review(text: " Bonjour ", messageID: commonID, sentAt: earlier)
        precondition(immutable.draft.id == commonID && immutable.draft.text == "Bonjour")
        precondition(immutable.stream.rootID == peerReply && immutable.sentAt == earlier)
        let noWrites = KutanaPrivateConversationWrite(accountStatus: { .available }, currentUser: { recipient },
            verifiedWrite: { _, _ in fatalError("Invalid or declined review reached the writer") })
        do {
            let switched = KutanaPrivateConversationWrite.Review(draft: immutable.draft, stream: incoming, sentAt: earlier)
            _ = try await pair.send(switched, using: noWrites, confirmed: true)
            fatalError("An incoming stream was accepted for sending")
        } catch KutanaConversationPair.Rejection.invalidPair {}
        do {
            _ = try await pair.send(immutable, using: noWrites, confirmed: false)
            fatalError("No confirmation was required")
        } catch KutanaPrivateMessage.Rejection.notConfirmed {}
        print("KUTANA private message-route contracts passed.")
    }

    private static func makeRoot(owner: String) -> CKRecord.ID {
        let id = UUID().uuidString.lowercased()
        return CKRecord.ID(recordName: id, zoneID: .init(zoneName: "conversation-\(id)", ownerName: owner))
    }
}
