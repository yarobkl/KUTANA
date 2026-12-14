import Foundation

// DTOs intentionally independent of SwiftUI and backend SDK.
enum ApplicationState: String, Codable, CaseIterable, Sendable {
    case submitted, viewed, shortlisted, interview, rejected, hired
    var frenchLabel: String {
        switch self {
        case .submitted: "Envoyée"
        case .viewed: "CV consulté"
        case .shortlisted: "Présélectionnée"
        case .interview: "Entretien proposé"
        case .rejected: "Non retenue"
        case .hired: "Recruté"
        }
    }
}

struct JobRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let author_id: UUID
    let title: String
    let company: String
    let city: String
    let contract_type: String
    let description: String
    let status: String
    let created_at: Date
}

struct JobRelay: Identifiable, Codable, Sendable {
    let reference: String
    let source_url: String
    let title: String
    let company: String
    let city: String
    let contract_type: String
    let closes_on: String

    var id: String { reference }
    var officialURL: URL? {
        guard let components = URLComponents(string: source_url),
              components.scheme == "https", components.host == "www.acpe.cg",
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil,
              components.path.range(of: #"^/(public/)?details-offre-emplois/[0-9]+$"#, options: .regularExpression) != nil
        else { return nil }
        return components.url
    }
    var readableDeadline: String {
        let parts = closes_on.split(separator: "-")
        return parts.count == 3 ? "\(parts[2])/\(parts[1])/\(parts[0])" : closes_on
    }
}

struct ListingImageLink: Codable, Sendable {
    let storage_path: String
}

struct ListingRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let seller_id: UUID
    let category: String
    let title: String
    let description: String
    let city: String
    let price_xaf: Int64
    let status: String
    let created_at: Date
    var listing_images: [ListingImageLink]? = nil
    var expires_at: Date? = nil
    var photo_count: Int? = nil
}


struct ListingImageRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let listing_id: UUID
    let storage_path: String
    let sort_order: Int
}


struct ApplicationCVRecord: Codable, Sendable {
    let application_id: UUID
    let storage_path: String
    let file_name: String
}

struct ApplicationRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let job_id: UUID
    let candidate_id: UUID
    let status: ApplicationState
    let created_at: Date
}

struct ConversationRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let participant_a: UUID
    let participant_b: UUID
    let created_at: Date
}

struct MessageRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let conversation_id: UUID
    let sender_id: UUID
    let body: String
    let created_at: Date
}

struct KutanaNotification: Identifiable, Codable, Sendable {
    let id: UUID
    let kind: String
    let title: String
    let body: String
    let reference_id: UUID
    let created_at: Date
    let read_at: Date?
}

struct JobFavorite: Codable, Sendable { let job_id: UUID }
struct JobAlert: Identifiable, Codable, Sendable {
    let id: UUID
    let keyword: String
    let city: String
}
struct NotificationPreference: Codable, Sendable {
    let messages_enabled: Bool
    let jobs_enabled: Bool
}

struct ApplicationJobInfo: Codable, Sendable {
    let title: String
    let company: String
}


/// Recruiter-facing application; candidate contact details are not exposed.
struct RecruiterApplication: Identifiable, Codable, Sendable {
    let id: UUID
    let job_id: UUID
    let candidate_id: UUID
    let status: ApplicationState
    let created_at: Date
    let job_title: String
    let company: String
    let candidate_name: String
}

struct ApplicationWithJob: Identifiable, Codable, Sendable {
    let id: UUID
    let job_id: UUID
    let status: ApplicationState
    let created_at: Date
    let jobs: ApplicationJobInfo?
}

enum KutanaFormat {
    static func xaf(_ amount: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        formatter.locale = Locale(identifier: "fr_FR")
        return "\(formatter.string(from: NSNumber(value: amount)) ?? String(amount)) FCFA"
    }
}
