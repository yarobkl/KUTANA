import Foundation

enum KutanaAlertPolicy {
    enum Topic: String, CaseIterable, Sendable {
        case messages, applications, sales
        var label: String {
            switch self {
            case .messages: "Messages privés"
            case .applications: "Candidatures"
            case .sales: "Confirmations de vente"
            }
        }
        var fallbackBody: String {
            switch self {
            case .messages: "Tu as un nouveau message."
            case .applications: "Une candidature a été mise à jour."
            case .sales: "Une vente a été mise à jour."
            }
        }
    }

    /// Only opaque, local navigation metadata. Never build a push from a
    /// message body, CV, job title, buyer identity or private report contents.
    struct Event: Sendable {
        var id: UUID
        var topic: Topic
    }

    struct Preview: Equatable, Sendable {
        let title: String
        let body: String
        let localPayload: [String: String]
    }

    static func preview(for event: Event, systemAllowsAlerts: Bool,
                        selectedTopics: Set<Topic>) -> Preview? {
        guard systemAllowsAlerts, selectedTopics.contains(event.topic) else { return nil }
        return Preview(title: "KUTANA", body: event.topic.fallbackBody,
                       localPayload: ["topic": event.topic.rawValue, "event": event.id.uuidString.lowercased()])
    }
}
