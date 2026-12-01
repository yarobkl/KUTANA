import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Standalone CloudQA client, never add this to the public distribution target.
struct DeviceRecipeClient {
    let origin: URL
    private let expectedHost: String

    struct Challenge: Decodable { let challenge: String }
    struct Session: Decodable { let session: String }
    struct Receipt: Decodable { let id: String }
    struct Message: Decodable { let id: String; let mine: Bool; let text: String }
    struct Messages: Decodable { let messages: [Message] }
    private struct Empty: Encodable {}
    private struct Link: Encodable { let challenge: String; let apple_token: String; let cloud_token: String }
    private struct Draft: Encodable { let operation: String; let choice: String; let confirmed: Bool }

    enum Choice: String { case availability, available, followUp, reviewing }
    enum ServiceError: Error { case invalidConfiguration, rejected, unavailable }

    init(origin: URL, expectedHost: String) throws {
        guard let parts = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == expectedHost, expectedHost.contains("."),
              parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.path.isEmpty || parts.path == "/" else {
            throw ServiceError.invalidConfiguration
        }
        self.origin = origin
        self.expectedHost = expectedHost
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func challenge() async throws -> Challenge {
        try await fetch(["v1", "link", "challenge"], body: try JSONEncoder().encode(Empty()))
    }
    func link(challenge: Challenge, appleToken: String, cloudToken: String) async throws -> Session {
        try await fetch(["v1", "link", "complete"],
                        body: try JSONEncoder().encode(Link(challenge: challenge.challenge,
                                                            apple_token: appleToken, cloud_token: cloudToken)))
    }
    func messages(session: Session) async throws -> Messages {
        try await fetch(["v1", "recipe", "messages"], session: session)
    }
    func send(_ choice: Choice, operation: UUID, session: Session) async throws -> Receipt {
        try await fetch(["v1", "recipe", "messages"], session: session,
                        body: try JSONEncoder().encode(Draft(operation: operation.uuidString.lowercased(),
                                                             choice: choice.rawValue, confirmed: true)))
    }
    func revoke(_ session: Session) async throws {
        struct Revoked: Decodable { let revoked: Bool }
        let result: Revoked = try await fetch(["v1", "session", "revoke"], session: session,
                                              body: try JSONEncoder().encode(Empty()))
        guard result.revoked else { throw ServiceError.rejected }
    }

    private func fetch<Value: Decodable>(_ path: [String], session: Session? = nil, body: Data? = nil) async throws -> Value {
        let url = path.reduce(origin) { $0.appendingPathComponent($1, isDirectory: false) }
        guard url.scheme == "https", url.host == expectedHost else { throw ServiceError.invalidConfiguration }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        let transport = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { transport.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let session { request.setValue("Bearer " + session.session, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw ServiceError.unavailable }
        guard [200, 201].contains(http.statusCode) else {
            if http.statusCode >= 500 { throw ServiceError.unavailable }
            throw ServiceError.rejected
        }
        guard data.count <= 131_072 else { throw ServiceError.unavailable }
        return try JSONDecoder().decode(Value.self, from: data)
    }
}
