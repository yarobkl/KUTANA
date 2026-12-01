import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation
import Security

/// Build-time staging client. Never supplies a service-role key, an alleged
/// seller ID, a CloudKit owner assertion, or an account UUID to the gateway.
struct KutanaSupabaseChatTransport: Sendable {
    enum Failure: Error {
        case configuration, identity, invalidResponse, unavailable, requestRejected(Int)
    }

    struct Nonce: Sendable {
        let raw: String
        var encoded: String { SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined() }
        static func make() throws -> Self {
            var bytes = [UInt8](repeating: 0, count: 32)
            let status = bytes.withUnsafeMutableBytes { memory -> OSStatus in
                guard let address = memory.baseAddress else { return errSecParam }
                return SecRandomCopyBytes(kSecRandomDefault, memory.count, address)
            }
            guard status == errSecSuccess else {
                throw Failure.identity
            }
            return Self(raw: bytes.map { String(format: "%02x", $0) }.joined())
        }
    }

    struct Session: Codable, Sendable {
        let accessToken: String
        let refreshToken: String
        let user: User
        struct User: Codable, Sendable { let id: UUID }
    }

    struct Message: Decodable, Identifiable, Sendable {
        let messageId: UUID
        let senderId: UUID
        let body: String
        let sentAt: String
        let threadId: UUID?
        var id: UUID { messageId }
    }

    struct Thread: Decodable, Identifiable, Sendable {
        let threadId: UUID
        let peerId: UUID
        let lastMessageAt: String
        var id: UUID { threadId }
    }

    private struct Challenge: Decodable {
        let challenge: UUID
        let recordName: String
        let appleAPIToken: String
    }
    private struct Binding: Decodable { let linked: Bool }
    private struct Confirmation: Decodable { let message: Message }

    private let endpoint = "https://xwhjzftrzikgqweowtus.supabase.co"
    private let publishableKey: String
    private let http: URLSession

    init(publishableKey: String) throws {
        guard publishableKey.hasPrefix("sb_publishable_") else { throw Failure.configuration }
        self.publishableKey = publishableKey
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        self.http = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// The caller sets request.nonce = nonce.encoded before the system sheet.
    func signIn(appleIdentityToken: Data, nonce: Nonce) async throws -> Session {
        guard let jwt = String(data: appleIdentityToken, encoding: .utf8), !jwt.isEmpty else { throw Failure.identity }
        let result: Session = try await request("/auth/v1/token?grant_type=id_token",
            body: ["provider": "apple", "id_token": jwt, "nonce": nonce.raw])
        guard !result.accessToken.isEmpty, !result.refreshToken.isEmpty else { throw Failure.identity }
        return result
    }

    func refresh(session: Session) async throws -> Session {
        let result: Session = try await request("/auth/v1/token?grant_type=refresh_token",
            body: ["refresh_token": session.refreshToken])
        guard result.user.id == session.user.id else { throw Failure.identity }
        return result
    }

    func bindCloudKit(session: Session) async throws {
        let challenge: Challenge = try await gateway(["action": "challenge"], session: session)
        guard challenge.recordName == "kchat-" + challenge.challenge.uuidString.lowercased() else {
            throw Failure.invalidResponse
        }
        let container = CKContainer(identifier: "iCloud.fr.yaroconsulting.kutana")
        let db = container.publicCloudDatabase
        let proof = CKRecord(recordType: "ChatIdentityProof",
                             recordID: .init(recordName: challenge.recordName))
        proof["proofVersion"] = NSNumber(value: 1)
        let saved = try await db.save(proof)
        guard saved.recordID == proof.recordID else { throw Failure.invalidResponse }
        let result: Binding
        do {
            guard !challenge.appleAPIToken.isEmpty else { throw Failure.configuration }
            let webAuthToken: String = try await withCheckedThrowingContinuation { continuation in
                let operation = CKFetchWebAuthTokenOperation(apiToken: challenge.appleAPIToken)
                operation.fetchWebAuthTokenResultBlock = { continuation.resume(with: $0) }
                operation.qualityOfService = .userInitiated
                container.privateCloudDatabase.add(operation)
            }
            result = try await gateway(["action": "bind", "challenge": challenge.challenge.uuidString,
                                        "webAuthToken": webAuthToken], session: session)
        } catch {
            _ = try? await db.deleteRecord(withID: saved.recordID)
            throw error
        }
        _ = try? await db.deleteRecord(withID: saved.recordID)
        guard result.linked else { throw Failure.identity }
    }

    func sendFromListing(_ listing: UUID, id: UUID, body: String, session: Session) async throws -> Message {
        let result: Confirmation = try await gateway(["action": "send_listing", "listing": listing.uuidString,
                                                        "operation": id.uuidString, "message": body],
                                                       session: session)
        guard result.message.id == id, result.message.senderId == session.user.id,
              result.message.threadId != nil else { throw Failure.invalidResponse }
        return result.message
    }

    func send(thread: UUID, id: UUID, body: String, session: Session) async throws -> Message {
        let rows: [Message] = try await request("/rest/v1/rpc/kutana_chat_send",
            body: ["p_thread_id": thread.uuidString, "p_message_id": id.uuidString, "p_body": body],
            bearer: session.accessToken)
        guard rows.count == 1, let row = rows.first, row.id == id,
              row.senderId == session.user.id else { throw Failure.invalidResponse }
        return row
    }

    func inbox(session: Session) async throws -> [Thread] {
        try await request("/rest/v1/rpc/kutana_chat_threads", body: [:], bearer: session.accessToken)
    }

    func messages(thread: UUID, session: Session) async throws -> [Message] {
        try await request("/rest/v1/rpc/kutana_chat_messages",
            body: ["p_thread_id": thread.uuidString], bearer: session.accessToken)
    }

    private func gateway<T: Decodable>(_ body: [String: String], session: Session) async throws -> T {
        try await request("/functions/v1/kutana-chat-gateway", body: body, bearer: session.accessToken)
    }

    private func request<T: Decodable>(_ path: String, body: [String: String],
                                      bearer: String? = nil) async throws -> T {
        guard let url = URL(string: endpoint + path) else { throw Failure.configuration }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, reply) = try await http.data(for: request)
        guard let reply = reply as? HTTPURLResponse, reply.url == url else { throw Failure.unavailable }
        guard 200..<300 ~= reply.statusCode else { throw Failure.requestRejected(reply.statusCode) }
        guard data.count <= 2_000_000 else { throw Failure.invalidResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }
}
