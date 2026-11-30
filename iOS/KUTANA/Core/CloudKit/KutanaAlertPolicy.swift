import Foundation

enum KutanaAlertPolicy {
    enum Topic: String, CaseIterable, Sendable {
        case messages, applications, sales, publications, interactions
        var label: String {
            switch self {
            case .messages: "Messages privés"
            case .applications: "Candidatures"
            case .sales: "Confirmations de vente"
            case .publications: "Activité de mes publications"
            case .interactions: "Réactions et commentaires"
            }
        }
        var fallbackBody: String {
            switch self {
            case .messages: "Tu as un nouveau message."
            case .applications: "Une candidature a été mise à jour."
            case .sales: "Une vente a été mise à jour."
            case .publications: "Une de tes publications a de l’activité."
            case .interactions: "Il y a du nouveau sur une publication que tu suis."
            }
        }
    }

    /// A verified in-app opening is distinct from a forwarded or downloaded CV.
    /// No model case exists for anonymous viewing of a private profile.
    enum Activity: CaseIterable, Sendable {
        case privateMessage, applicationReceived, applicationStatus, applicationCVOpened
        case saleUpdated, publicationUpdated, publicationDigest, reactionReceived, commentReceived

        var topic: Topic {
            switch self {
            case .privateMessage: .messages
            case .applicationReceived, .applicationStatus, .applicationCVOpened: .applications
            case .saleUpdated: .sales
            case .publicationUpdated, .publicationDigest: .publications
            case .reactionReceived, .commentReceived: .interactions
            }
        }
    }

    static func shouldOfferFirstLoginPermission(sessionJustAuthorized: Bool, permissionUndecided: Bool,
                                               previouslyDismissed: Bool) -> Bool {
        sessionJustAuthorized && permissionUndecided && !previouslyDismissed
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
