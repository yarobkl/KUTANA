import CloudKit
import Foundation

/// CloudKit's iCloud account is the authorisation boundary, not a Google or
/// historical Supabase identity supplied by the app.
actor KutanaCloudIdentity {
    enum Access: Equatable, Sendable {
        case browseOnly
        case accountAvailable
        case temporarilyUnavailable
    }

    private let container: CKContainer

    init(container: CKContainer = CKContainer(identifier: KutanaCloudCatalogue.identifier)) {
        self.container = container
    }

    func access() async throws -> Access {
        switch try await container.accountStatus() {
        case .available:
            return .accountAvailable
        case .noAccount, .restricted:
            return .browseOnly
        case .couldNotDetermine, .temporarilyUnavailable:
            return .temporarilyUnavailable
        @unknown default:
            return .temporarilyUnavailable
        }
    }
}
