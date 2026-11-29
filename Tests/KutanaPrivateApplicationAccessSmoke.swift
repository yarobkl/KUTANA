import CloudKit
import Foundation

/// Call verify() from the existing macOS CloudCatalogueSmoke entry point.
enum KutanaPrivateApplicationAccessSmoke {
    static func verify() throws {
        typealias Policy = KutanaPrivateApplicationTransfer.AccessPolicy
        let applicant = CKRecord.ID(recordName: "synthetic-applicant")
        let recruiter = CKRecord.ID(recordName: "synthetic-recruiter")
        let outsider = CKRecord.ID(recordName: "synthetic-outsider")
        let named = Policy.Peer(id: recruiter, role: .privateUser, permission: .readOnly, status: .accepted)
        let pending = Policy.Peer(id: recruiter, role: .privateUser, permission: .readOnly, status: .pending)
        let wrong = Policy.Peer(id: outsider, role: .privateUser, permission: .readOnly, status: .accepted)
        let broad = Policy.Peer(id: recruiter, role: .publicUser, permission: .readOnly, status: .accepted)
        let editor = Policy.Peer(id: recruiter, role: .privateUser, permission: .readWrite, status: .accepted)
        let revoked = Policy.Peer(id: recruiter, role: .privateUser, permission: .readOnly, status: .removed)

        func check(_ peers: [Policy.Peer], owner: CKRecord.ID? = CKRecord.ID(recordName: "synthetic-applicant"),
                   access: CKShare.ParticipantPermission = .none, acceptedOnly: Bool = true) throws {
            try Policy.verify(publicPermission: access, authenticatedOwner: owner, peers: peers,
                              expectedApplicant: applicant, expectedRecruiter: recruiter, acceptedOnly: acceptedOnly)
        }
        func reject(_ block: () throws -> Void) throws {
            do {
                try block()
                fatalError("Unexpectedly accepted an unsafe private application")
            } catch KutanaPrivateApplicationTransfer.Rejection.invalidAccess {}
        }
        try check([named])
        try check([pending], acceptedOnly: false)
        try reject { try check([pending]) }
        try reject { try check([]) }
        try reject { try check([wrong]) }
        try reject { try check([named, wrong]) }
        try reject { try check([broad]) }
        try reject { try check([editor]) }
        try reject { try check([revoked], acceptedOnly: false) }
        try reject { try check([named], owner: nil) }
        try reject { try check([named], owner: outsider) }
        try reject { try check([named], access: .readOnly) }
        try reject {
            try Policy.verify(publicPermission: .none, authenticatedOwner: recruiter, peers: [named],
                              expectedApplicant: recruiter, expectedRecruiter: recruiter, acceptedOnly: true)
        }
    }
}
