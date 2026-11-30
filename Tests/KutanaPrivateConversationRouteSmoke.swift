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
        try await verifyRoundTrip(sender: sender, recipient: recipient, stranger: stranger,
                                  outgoingA: incoming, outgoingB: outgoing, earlier: earlier, later: later)
        print("KUTANA private message-route contracts passed.")
    }

    /// Two signed-in identities simulated in memory. Production pair, consent,
    /// read, decode and write paths run unchanged apart from injected storage
    /// and the server creator metadata that CKRecord cannot set locally.
    private static func verifyRoundTrip(
        sender: CKRecord.ID, recipient: CKRecord.ID, stranger: CKRecord.ID,
        outgoingA: KutanaPrivateMessage.Stream, outgoingB: KutanaPrivateMessage.Stream,
        earlier: Date, later: Date
    ) async throws {
        func accepted(_ outgoing: KutanaPrivateMessage.Stream,
                      by account: CKRecord.ID) throws -> KutanaPrivateMessage.Stream {
            let facts = KutanaPrivateConversationRoute.InvitationFacts(
                containerIdentifier: KutanaCloudCatalogue.identifier,
                rootID: outgoing.rootID,
                shareID: .init(recordName: "synthetic-accepted-share", zoneID: outgoing.rootID.zoneID),
                ownerID: outgoing.senderID, isPrivateParticipant: true, isReadOnly: true,
                isPending: false, isAccepted: true, publicAccessIsDisabled: true)
            return try facts.stream(containerIdentifier: KutanaCloudCatalogue.identifier,
                                    recipientID: account, expectedSender: outgoing.senderID)
        }

        let pairA = try KutanaConversationPair(outgoing: outgoingA, incoming: accepted(outgoingB, by: sender),
                                               expectedAccount: sender, expectedPeer: recipient)
        let pairB = try KutanaConversationPair(outgoing: outgoingB, incoming: accepted(outgoingA, by: recipient),
                                               expectedAccount: recipient, expectedPeer: sender)
        let ledger = SyntheticMailbox(accepted: [outgoingA, outgoingB])
        let first = try pairA.review(text: "Bonjour, est-ce disponible ?", sentAt: earlier)
        let reply = try pairB.review(text: "Oui, toujours disponible.", sentAt: later)
        let forgedID = UUID()

        func reader(_ account: CKRecord.ID) -> KutanaPrivateConversationRead {
            KutanaPrivateConversationRead(accountStatus: { .available }, currentUser: { account },
                syntheticSystemCreator: { record in
                    // Fixed, out-of-band system metadata for the fixture only;
                    // a writable body/ownerID is never trusted.
                    if record.recordID.recordName == forgedID.uuidString.lowercased() { return stranger }
                    if record.recordID.zoneID == outgoingA.rootID.zoneID { return sender }
                    if record.recordID.zoneID == outgoingB.rootID.zoneID { return recipient }
                    return nil
                },
                verifiedRead: { stream, direction in try await ledger.read(stream, direction: direction, as: account) })
        }

        func writer(_ account: CKRecord.ID) -> KutanaPrivateConversationWrite {
            KutanaPrivateConversationWrite(accountStatus: { .available }, currentUser: { account },
                verifiedWrite: { record, stream in try await ledger.write(record, stream: stream, as: account) })
        }

        let firstReader = await ledger.count
        precondition(firstReader == 0)
        do {
            _ = try await pairA.send(first, using: writer(sender), confirmed: false)
            fatalError("Preparing and pairing shares may not send a message")
        } catch KutanaPrivateMessage.Rejection.notConfirmed {}
        do {
            _ = try await pairA.send(first, using: writer(stranger), confirmed: true)
            fatalError("Third account may not write the sender’s stream")
        } catch KutanaPrivateMessage.Rejection.wrongParticipant {}
        let afterRefusals = await ledger.count
        precondition(afterRefusals == 0)

        // Simulate CloudKit storing the exact record but losing the response.
        // No success is returned to the sender until an authoritative receipt.
        await ledger.withholdReceipt(for: first.draft.id)
        do {
            _ = try await pairA.send(first, using: writer(sender), confirmed: true)
            fatalError("An absent write acknowledgement may not count as a confirmed send")
        } catch SyntheticMailbox.Failure.receiptUnconfirmed {}

        let observedAtRecipient = try await pairB.recent(using: reader(recipient)) { recipient }
        precondition(observedAtRecipient.map { $0.message.id } == [first.draft.id])
        precondition(observedAtRecipient.first?.message.text == first.draft.text)
        precondition(observedAtRecipient.first?.isMine == false)

        // Rechecking or retrying the same immutable draft/UUID cannot create a
        // second stored row. The real live writer remains creator-only.
        let retried = try await pairA.send(first, using: writer(sender), confirmed: true)
        precondition(retried == first.draft.id)
        let afterRetry = await ledger.count
        precondition(afterRetry == 1)

        let confirmedReply = try await pairB.send(reply, using: writer(recipient), confirmed: true)
        precondition(confirmedReply == reply.draft.id)
        let forged = try KutanaPrivateMessage.makeRecord(.init(text: "Créateur invalide", id: forgedID),
                                                         stream: outgoingB, at: later)
        await ledger.seedMalformedRecord(forged)

        // Reopen using the original root pointers (no new share, no real iCloud).
        let reopenedA = try KutanaConversationPair(outgoing: outgoingA, incoming: accepted(outgoingB, by: sender),
                                                   expectedAccount: sender, expectedPeer: recipient)
        let reopenedB = try KutanaConversationPair(outgoing: outgoingB, incoming: accepted(outgoingA, by: recipient),
                                                   expectedAccount: recipient, expectedPeer: sender)
        let viewA = try await reopenedA.recent(using: reader(sender)) { sender }
        let viewB = try await reopenedB.recent(using: reader(recipient)) { recipient }
        precondition(viewA.map { $0.message.id } == [first.draft.id, reply.draft.id])
        precondition(viewB.map { $0.message.id } == [first.draft.id, reply.draft.id])
        precondition(viewA.map(\.isMine) == [true, false] && viewB.map(\.isMine) == [false, true])
        precondition(viewA.last?.message.text == reply.draft.text)
        do {
            _ = try await reopenedA.recent(using: reader(stranger)) { stranger }
            fatalError("A third account may not reopen a paired conversation")
        } catch KutanaConversationPair.Rejection.wrongAccount {}
    }

    private actor SyntheticMailbox {
        enum Failure: Error { case unauthorized, conflictingRetry, receiptUnconfirmed }
        private let accepted: [KutanaPrivateMessage.Stream]
        private var messages: [CKRecord.ID: CKRecord] = [:]
        private var lostReceipt: UUID?
        var count: Int { messages.count }

        init(accepted: [KutanaPrivateMessage.Stream]) { self.accepted = accepted }

        func withholdReceipt(for messageID: UUID) { lostReceipt = messageID }

        func seedMalformedRecord(_ record: CKRecord) { messages[record.recordID] = record }

        func read(_ stream: KutanaPrivateMessage.Stream,
                  direction: KutanaPrivateConversationRead.Direction,
                  as account: CKRecord.ID) throws -> [CKRecord] {
            guard isAccepted(stream), account == (direction == .outgoing ? stream.senderID : stream.recipientID) else {
                throw Failure.unauthorized
            }
            return messages.values.filter { $0.parent?.recordID == stream.rootID }
        }

        func write(_ record: CKRecord, stream: KutanaPrivateMessage.Stream,
                   as account: CKRecord.ID) throws -> KutanaPrivateConversationWrite.Receipt {
            guard isAccepted(stream), account == stream.senderID, record.parent?.recordID == stream.rootID else {
                throw Failure.unauthorized
            }
            if let stored = messages[record.recordID] {
                guard (stored["body"] as? String) == (record["body"] as? String),
                      (stored["sentAt"] as? Date) == (record["sentAt"] as? Date) else {
                    throw Failure.conflictingRetry
                }
            } else {
                messages[record.recordID] = record
            }
            if let lostReceipt, record.recordID.recordName == lostReceipt.uuidString.lowercased() {
                self.lostReceipt = nil
                throw Failure.receiptUnconfirmed
            }
            return .init(id: record.recordID, creator: account)
        }

        private func isAccepted(_ stream: KutanaPrivateMessage.Stream) -> Bool {
            accepted.contains {
                $0.rootID == stream.rootID && $0.senderID == stream.senderID && $0.recipientID == stream.recipientID
            }
        }
    }

    private static func makeRoot(owner: String) -> CKRecord.ID {
        let id = UUID().uuidString.lowercased()
        return CKRecord.ID(recordName: id, zoneID: .init(zoneName: "conversation-\(id)", ownerName: owner))
    }
}
