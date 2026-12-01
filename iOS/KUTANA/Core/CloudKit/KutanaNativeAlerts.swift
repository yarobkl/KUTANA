#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UserNotifications

@MainActor
final class KutanaNativeAlertActions: ObservableObject {
    static let shared = KutanaNativeAlertActions()
    static let messageCategory = "KUTANA_MESSAGE_V1"
    static let applicationCategory = "KUTANA_APPLICATION_V1"
    static let replyAction = "KUTANA_REPLY_V1"
    static let openAction = "KUTANA_OPEN_V1"

    struct Intent: Equatable, Sendable {
        let nonce: UUID
        let event: UUID
        let draft: String
    }

    @Published private(set) var pending: Intent?
    private var seen: [String] = []

    func receive(event: UUID, request: String, draft: String) {
        guard !seen.contains(request) else { return }
        seen.append(request)
        if seen.count > 32 { seen.removeFirst() }
        pending = .init(nonce: UUID(), event: event, draft: draft)
    }

    func clear(_ intent: Intent? = nil) {
        if let intent, intent != pending { return }
        pending = nil
    }

    static func registerCategories() {
        let center = UNUserNotificationCenter.current()
        let reply = UNTextInputNotificationAction(identifier: replyAction, title: "Répondre",
            options: [.foreground, .authenticationRequired],
            textInputButtonTitle: "Continuer", textInputPlaceholder: "Ton message")
        let open = UNNotificationAction(identifier: openAction, title: "Consulter",
            options: [.foreground, .authenticationRequired])
        let ours: Set<UNNotificationCategory> = [
            .init(identifier: messageCategory, actions: [reply, open], intentIdentifiers: [], options: []),
            .init(identifier: applicationCategory, actions: [open], intentIdentifiers: [], options: [])
        ]
        center.getNotificationCategories { current in
            center.setNotificationCategories(current.filter {
                !Set([ "KUTANA_MESSAGE_V1", "KUTANA_APPLICATION_V1" ]).contains($0.identifier)
            }.union(ours))
        }
    }
}

struct KutanaAlertEvent: Decodable, Identifiable, Sendable {
    let id: UUID
    let kind: String
    let createdAt: String
    let read: Bool
    var title: String { kind == "message" ? "Nouveau message" : "Nouvelle candidature rapide" }
    var symbol: String { kind == "message" ? "bubble.left.fill" : "briefcase.fill" }
}
struct KutanaAlertFeed: Decodable, Sendable {
    let unreadCount: Int
    let events: [KutanaAlertEvent]
}
struct KutanaAlertDestination: Decodable, Sendable {
    struct Candidate: Decodable, Sendable {
        let givenName: String
        let familyName: String
        let phone: String
    }
    let kind: String
    let destination: UUID
    let title: String?
    let candidate: Candidate?
}

struct KutanaNativeAlertInbox: View {
    let events: [KutanaAlertEvent]
    let loading: Bool
    let failed: Bool
    let open: (UUID) -> Void
    let refresh: () async -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if failed { Text("Les notifications ne sont pas disponibles.").foregroundStyle(.secondary) }
                if loading && events.isEmpty { ProgressView("Chargement…") }
                if !loading && !failed && events.isEmpty {
                    ContentUnavailableView("Aucune notification", systemImage: "bell")
                }
                ForEach(events) { event in
                    Button { open(event.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: event.symbol).foregroundStyle(Color.accentColor)
                                .frame(width: 28).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(event.title).fontWeight(event.read ? .regular : .semibold)
                                if let date = ISO8601DateFormatter.kutanaAlertDate(event.createdAt) {
                                    Text(date, style: .relative).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            if !event.read {
                                Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityLabel("Non lue")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kutana-alert-\(event.id.uuidString)")
                }
            }
            .navigationTitle("Notifications")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .refreshable { await refresh() }
        }
    }
}

private extension ISO8601DateFormatter {
    static func kutanaAlertDate(_ value: String) -> Date? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: value) { return date }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: value)
    }
}
#endif
