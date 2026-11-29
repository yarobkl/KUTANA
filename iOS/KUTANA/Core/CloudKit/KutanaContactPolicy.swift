import Foundation

enum KutanaContactPolicy {
    enum Target: Equatable, Sendable {
        case listing(id: UUID, seller: UUID)
        case followUp(job: UUID, application: UUID, recruiter: UUID)

        var defaultText: String {
            switch self {
            case .listing: "Bonjour, l’article est-il toujours disponible ?"
            case .followUp: "Bonjour, je me permets de revenir vers vous au sujet de ma candidature. Avez-vous des nouvelles ? Merci."
            }
        }
    }

    /// Pass only the current authenticated member ID and a listing read from
    /// the authoritative catalogue. A guest can still browse.
    static func forListing(_ listing: ListingRecord, member: UUID?, now: Date = .now) -> Target? {
        guard let member, member != listing.seller_id,
              listing.status == "published", listing.expires_at.map({ $0 > now }) ?? true else { return nil }
        return .listing(id: listing.id, seller: listing.seller_id)
    }

    /// The application proof must come from the current applicant's private
    /// store, not from a URL, a public record or a UI flag.
    static func forJob(_ job: JobRecord, member: UUID?, privateApplication: ApplicationRecord?) -> Target? {
        guard let member, member != job.author_id, let proof = privateApplication,
              proof.job_id == job.id, proof.candidate_id == member else { return nil }
        return .followUp(job: job.id, application: proof.id, recruiter: job.author_id)
    }
}
