import CloudKit
import Foundation

/// A short-lived chat session bootstrapped from the active native iCloud account.
struct KutanaSupabaseChatTransport: Sendable {
    enum Failure: Error { case configuration, identity, invalidResponse, unavailable, requestRejected(Int) }
    struct Session: Sendable {
        let token: String
        let validUntil: Date
        let id = UUID()
    }
    struct Message: Decodable, Identifiable, Sendable {
        enum Receipt: String, Decodable, Sendable { case sent, delivered, read }
        let receipt: Receipt?
        let id: UUID
        let mine: Bool
        let body: String
        let threadId: UUID?
        let sentAt: String
    }
    struct Thread: Decodable, Identifiable, Sendable {
        let threadId: UUID
        let title: String?
        let incomingId: UUID?
        let lastMessageAt: String
        var id: UUID { threadId }
    }
    private struct Configuration: Decodable { let appleApiToken: String }
    private struct Grant: Decodable { let token: String; let expiresIn: Int }
    private struct Opened: Decodable { let threadId: UUID? }

    private let endpoint = URL(string: "https://xwhjzftrzikgqweowtus.supabase.co/functions/v1/kutana-chat-auto")!
    private let publishableKey: String
    private let http: URLSession

    init(publishableKey: String) throws {
        guard publishableKey.hasPrefix("sb_publishable_") else { throw Failure.configuration }
        self.publishableKey = publishableKey
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        http = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    func signInSilently() async throws -> Session {
        let config: Configuration = try await request(["action": "configuration"])
        guard !config.appleApiToken.isEmpty else { throw Failure.configuration }
        let container = CKContainer(identifier: "iCloud.fr.yaroconsulting.kutana")
        let appleToken = try await webToken(config.appleApiToken, container: container)
        try Task.checkCancellation()
        let grant: Grant
        do {
            grant = try await request(["action": "session", "web_auth_token": appleToken])
        } catch Failure.requestRejected(401) {
            // No second sign-in: prove the system creator of a short-lived,
            // owner-only CloudKit record using a fresh single-use Apple token.
            grant = try await proofGrant(apiToken: config.appleApiToken, container: container)
        }
        guard grant.token.utf8.count == 64, grant.expiresIn > 0 else { throw Failure.invalidResponse }
        return Session(token: grant.token, validUntil: Date().addingTimeInterval(TimeInterval(min(grant.expiresIn, 900))))
    }

    private func webToken(_ apiToken: String, container: CKContainer) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let operation = CKFetchWebAuthTokenOperation(apiToken: apiToken)
            operation.fetchWebAuthTokenResultBlock = { continuation.resume(with: $0) }
            operation.qualityOfService = .userInitiated
            operation.configuration.timeoutIntervalForRequest = 5
            operation.configuration.timeoutIntervalForResource = 8
            container.privateCloudDatabase.add(operation)
        }
    }

    private func proofGrant(apiToken: String, container: CKContainer) async throws -> Grant {
        try Task.checkCancellation()
        let ownerBefore = try await container.userRecordID()
        let proofID = UUID()
        let recordID = CKRecord.ID(recordName: "kchat-" + proofID.uuidString.lowercased())
        let record = CKRecord(recordType: "ChatIdentityProof", recordID: recordID)
        record["proofVersion"] = NSNumber(value: 1)
        let database = container.publicCloudDatabase
        let saved = try await database.save(record)
        defer { Task { _ = try? await database.deleteRecord(withID: recordID) } }
        guard saved.recordID == recordID, try await container.userRecordID() == ownerBefore else { throw Failure.identity }
        let freshToken = try await webToken(apiToken, container: container)
        try Task.checkCancellation()
        guard try await container.userRecordID() == ownerBefore else { throw Failure.identity }
        return try await request(["action":"proof_session", "reference":proofID.uuidString,
                                  "web_auth_token":freshToken])
    }

    func existingThread(listing id: UUID, session: Session) async throws -> UUID? {
        let opened: Opened = try await request(["action":"open_listing","reference":id.uuidString], session: session)
        return opened.threadId
    }
    func sendFromListing(_ listing: UUID, id: UUID, body: String, session: Session) async throws -> Message {
        try await send(action: "send_listing", reference: listing, id: id, body: body, session: session)
    }
    func send(thread: UUID, id: UUID, body: String, session: Session) async throws -> Message {
        try await send(action: "send", reference: thread, id: id, body: body, session: session)
    }
    private func send(action: String, reference: UUID, id: UUID, body: String, session: Session) async throws -> Message {
        let result: Message = try await request(["action":action,"reference":reference.uuidString,"id":id.uuidString,"body":body], session: session)
        guard result.id == id, result.mine, result.threadId != nil else { throw Failure.invalidResponse }
        return result
    }
    func receipt(thread: UUID, message: UUID, read: Bool, session: Session) async throws {
        let ok: Bool = try await request(["action": read ? "read" : "delivered",
            "reference": thread.uuidString, "id": message.uuidString], session: session)
        guard ok else { throw Failure.invalidResponse }
    }
    func registerPushDevice(installation: String, token: String, messages: Bool, applications: Bool,
                            session: Session) async throws {
        let registered: Bool = try await request(["action": "push_device", "operation": "register",
            "installation": installation, "token": token, "messages": messages, "applications": applications],
            session: session)
        guard registered else { throw Failure.invalidResponse }
    }

    func removePushDevice(installation: String) async throws {
        let removed: Bool = try await request(["action": "push_device", "operation": "remove", "installation": installation])
        guard removed else { throw Failure.invalidResponse }
    }

    func alerts(session: Session) async throws -> KutanaAlertFeed {
        try await request(["action": "alerts", "operation": "list"], session: session)
    }

    func openAlert(_ id: UUID, session: Session) async throws -> KutanaAlertDestination {
        try await request(["action": "alerts", "operation": "open", "reference": id.uuidString], session: session)
    }

    func inbox(session: Session) async throws -> [Thread] {
        try await request(["action":"inbox"], session: session)
    }
    func messages(thread: UUID, session: Session) async throws -> [Message] {
        try await request(["action":"messages","reference":thread.uuidString], session: session)
    }

    struct QuickReceipt: Decodable, Sendable {
        let submitted: Bool
        let alreadySubmitted: Bool
    }
    struct QuickApplicant: Decodable, Sendable {
        let givenName: String
        let familyName: String
        let phone: String
        let receivedAt: String
    }

    func quickApply(job: UUID, given: String, family: String, phone: String,
                    session: Session) async throws -> QuickReceipt {
        let receipt: QuickReceipt = try await request(["action":"quick_apply","reference":job.uuidString,
             "given_name":given,"family_name":family,"phone":phone], session: session)
        guard receipt.submitted else { throw Failure.invalidResponse }
        return receipt
    }

    func quickApplications(job: UUID, before: String?, session: Session) async throws -> [QuickApplicant] {
        var payload = ["action":"quick_applications","reference":job.uuidString]
        if let before { payload["before"] = before }
        return try await request(payload, session: session)
    }

    struct Engagement: Decodable, Sendable {
        let views: Int
        let favorites: Int
        let isFavorite: Bool?
    }

    func engagement(_ publication: UUID, kind: String, operation: String,
                    favorite: Bool? = nil, session: Session? = nil) async throws -> Engagement {
        var payload: [String: any Sendable] = ["action": "engagement", "reference": publication.uuidString,
                                                  "kind": kind, "operation": operation]
        if let favorite { payload["favorite"] = favorite }
        return try await request(payload, session: session)
    }

    struct ChatProfile: Decodable, Equatable, Sendable {
        let displayName: String?
        let avatarJpeg: Data?
    }

    func chatProfile(_ operation: String, reference: UUID? = nil, name: String? = nil,
                     avatar: Data? = nil, session: Session) async throws -> ChatProfile {
        var payload = ["action": "chat_profile", "operation": operation]
        if let reference { payload["reference"] = reference.uuidString }
        if let name { payload["display_name"] = name }
        if let avatar { payload["avatar_jpeg"] = avatar.base64EncodedString() }
        return try await request(payload, session: session)
    }

    private struct ModerationReceipt: Decodable { let id: UUID }

    func submitModerationReport(_ draft: KutanaModerationReport.Draft, session: Session) async throws {
        var payload = ["action": "moderation_report", "id": draft.id.uuidString,
                       "kind": draft.subject.kind, "reason": draft.reason.rawValue, "details": draft.details]
        if let reference = draft.subject.recordReference { payload["reference"] = reference }
        let receipt: ModerationReceipt = try await request(payload, session: session)
        guard receipt.id == draft.id else { throw Failure.invalidResponse }
    }

    private func request<T: Decodable>(_ body: [String: any Sendable], session: Session? = nil) async throws -> T {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: body["action"] as? String == "configuration" ? 5 : 10)
        request.httpMethod = "POST"
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let session { request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, reply) = try await http.data(for: request)
        guard let reply = reply as? HTTPURLResponse, reply.url == endpoint else { throw Failure.unavailable }
        guard 200..<300 ~= reply.statusCode else { throw Failure.requestRejected(reply.statusCode) }
        guard data.count <= 2_000_000 else { throw Failure.invalidResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }
}

