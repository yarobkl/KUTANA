import CloudKit
import Foundation

enum KutanaModerationReport {
    enum Subject: Equatable, Sendable {
        case listing(UUID), job(UUID), conversation(UUID), appProblem

        var kind: String {
            switch self {
            case .listing: "listing"
            case .job: "job"
            case .conversation: "conversation"
            case .appProblem: "appProblem"
            }
        }

        private var reference: UUID? {
            switch self {
            case .listing(let id), .job(let id), .conversation(let id): id
            case .appProblem: nil
            }
        }

        var recordReference: String? { reference?.uuidString.lowercased() }
    }

    enum Reason: String, CaseIterable, Sendable {
        case misleading, abuse, prohibited, technical, other
        var label: String {
            switch self {
            case .misleading: "Information trompeuse"
            case .abuse: "Abus ou harcèlement"
            case .prohibited: "Contenu inapproprié"
            case .technical: "Problème technique"
            case .other: "Autre"
            }
        }
    }

    enum Rejection: Error { case invalidDetails, invalidReason }

    struct Draft: Identifiable, Sendable {
        let id: UUID
        let subject: Subject
        let reason: Reason
        let details: String

        init(subject: Subject, reason: Reason, details: String, id: UUID = UUID()) throws {
            let note = details.trimmingCharacters(in: .whitespacesAndNewlines)
            guard note.count <= 2000, note.utf8.count <= 12_000 else { throw Rejection.invalidDetails }
            if subject == .appProblem {
                guard reason == .technical || reason == .other else { throw Rejection.invalidReason }
                guard !note.isEmpty else { throw Rejection.invalidDetails }
            } else if reason == .technical {
                throw Rejection.invalidReason
            }
            self.subject = subject
            self.reason = reason
            self.details = note
            self.id = id
        }
    }

    /// Never create this record type in the public DB. Sharing with a verified,
    /// configured moderator has to be a separate explicitly reviewed action.
    static func privateRecord(_ draft: Draft, now: Date) -> CKRecord {
        let zone = CKRecordZone(zoneName: "report-\(draft.id.uuidString.lowercased())")
        let id = CKRecord.ID(recordName: draft.id.uuidString.lowercased(), zoneID: zone.zoneID)
        let record = CKRecord(recordType: "PrivateModerationReport", recordID: id)
        record["subjectKind"] = draft.subject.kind as CKRecordValue
        if let ref = draft.subject.recordReference { record["subjectRef"] = ref as CKRecordValue }
        record["reason"] = draft.reason.rawValue as CKRecordValue
        record["details"] = draft.details as CKRecordValue
        record["createdAt"] = now as CKRecordValue
        return record
    }
}
