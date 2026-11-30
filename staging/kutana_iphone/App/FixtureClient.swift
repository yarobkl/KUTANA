#if !DEBUG || !targetEnvironment(simulator)
#error("KUTANA fixture client is Simulator Debug only")
#endif
import Foundation

struct FixtureClient {
    let port: Int
    struct Session: Decodable {
        let session: String
        let fixture_device: String
    }
    struct Inbox: Decodable { let threads: [Thread] }
    struct Alert: Decodable { let thread: String? }
    struct Permission: Decodable { let allowed: Bool }
    struct Revocation: Decodable { let revoked: Bool }
    struct Thread: Decodable, Identifiable {
        let id: String
        let card: Card
        let timeline: [Event]
        let own_side: String
    }
    struct Card: Decodable {
        let kind: String
        let title: String
        let status: String?
        let confirmed: Bool?
        let pdf_displayed: Bool?
        let interested: Bool?
    }
    struct Event: Decodable, Identifiable {
        let id: String
        let kind: String
        let side: String?
        let opaque_packet: String?
    }
    enum Choice: String, CaseIterable, Identifiable {
        case availability, available, followUp, reviewing
        var id: String { rawValue }
        var text: String {
            switch self {
            case .availability: "Bonjour, cet article est-il toujours disponible ?"
            case .available: "Bonjour, oui, l’article est toujours disponible."
            case .followUp: "Bonjour, avez-vous pu examiner ma candidature ?"
            case .reviewing: "Bonjour, votre candidature est en cours d’examen."
            }
        }
        var label: String {
            switch self {
            case .availability: "Article disponible ?"
            case .available: "Confirmer la disponibilité"
            case .followUp: "Relancer ma candidature"
            case .reviewing: "Confirmer l’examen"
            }
        }
        var wire: String {
            Data(rawValue.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        static func text(for wire: String?) -> String {
            allCases.first(where: { $0.wire == wire })?.text ?? "Message de recette indisponible."
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func login(_ role: String) async throws -> Session {
        try await fetch("/fixture/simulator/login", body: ["role": role])
    }
    func inbox(_ session: Session) async throws -> Inbox {
        try await fetch("/v1/inbox", session: session)
    }
    func open(kind: String, context: String, session: Session) async throws -> Thread {
        try await fetch("/v1/threads", session: session, body: ["kind": kind, "context": context])
    }
    func thread(_ id: String, session: Session) async throws -> Thread {
        try await fetch("/v1/threads/" + identifier(id), session: session)
    }
    func send(_ id: String, operation: UUID, choice: Choice, session: Session) async throws -> Event {
        try await fetch("/v1/threads/" + identifier(id) + "/messages", session: session,
                        body: ["operation": operation.uuidString.lowercased(), "opaque_packet": choice.wire, "confirmed": true])
    }
    func permission(_ allowed: Bool, session: Session) async throws -> Permission {
        try await fetch("/v1/devices", session: session, body: ["fixture_device": session.fixture_device, "allowed": allowed])
    }
    func notification(_ session: Session) async throws -> Alert {
        try await fetch("/fixture/simulator/notification", session: session)
    }
    func revoke(_ session: Session) async throws -> Revocation {
        try await fetch("/v1/session/revoke", session: session, body: [:])
    }
    private func identifier(_ value: String) throws -> String {
        guard let id = UUID(uuidString: value) else { throw URLError(.badURL) }
        return id.uuidString.lowercased()
    }
    private func fetch<Value: Decodable>(_ path: String, session: Session? = nil,
                                         body: [String: any Sendable]? = nil) async throws -> Value {
        guard (1...65_535).contains(port), path.hasPrefix("/"),
              let url = URL(string: "http://127.0.0.1:\(port)" + path),
              url.host == "127.0.0.1", url.query == nil, url.fragment == nil else { throw URLError(.badURL) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        let transport = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { transport.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        if let session { request.setValue("Bearer " + session.session, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url,
              (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Value.self, from: data)
    }
}
