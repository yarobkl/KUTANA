import Foundation

/// Versioned, provisional ranking rules. Only a trusted store of verified
/// receipts may eventually supply these inputs. Never grant a badge from a
/// seller's own status, public profile fields or a client-made boolean.
enum KutanaRecognition {
    enum Badge: String, Hashable, Sendable {
        case topSeller, appreciatedSeller, responsiveEmployer, recommendedEmployer

        var title: String {
            switch self {
            case .topSeller: "Top vendeur"
            case .appreciatedSeller: "Vendeur apprécié"
            case .responsiveEmployer: "Employeur réactif"
            case .recommendedEmployer: "Recommandé par les candidats"
            }
        }
    }

    struct Policy: Sendable {
        var minimumSales = 10
        var minimumDistinctBuyers = 5
        var minimumReviewers = 5
        var minimumRating = 4.5
        var minimumMatureApplications = 10
        var minimumReplyShare = 0.80
        var activityWindowDays = 90
        var badgeReviewWindowDays = 180
        var replyDays = 7
    }

    /// Fast, opaque IDs from verified transactions; no buyer name or message.
    struct VerifiedSale: Sendable {
        let id: UUID
        let seller: UUID
        let buyer: UUID
        let confirmedAt: Date
    }

    struct VerifiedApplication: Sendable {
        let id: UUID
        let employer: UUID
        let candidate: UUID
        let submittedAt: Date
        let firstHumanReplyAt: Date?
    }

    /// One star rating per verified sale or application, never a free-floating review.
    struct Review: Sendable {
        let receiptID: UUID
        let reviewer: UUID
        let stars: Int
        let submittedAt: Date
    }

    struct SellerMetrics: Sendable {
        let approvedSales: Int
        let distinctBuyers: Int
        let distinctReviewers: Int
        let averageStars: Double?
        let badges: Set<Badge>
    }

    struct EmployerMetrics: Sendable {
        let measurableApplications: Int
        let replyShare: Double?
        let distinctReviewers: Int
        let averageStars: Double?
        let badges: Set<Badge>
    }

    private static let day: TimeInterval = 86_400

    static func seller(_ seller: UUID, trustedSales: [VerifiedSale], trustedReviews: [Review],
                       now: Date, policy: Policy = .init()) -> SellerMetrics {
        let cutoff = now.addingTimeInterval(-Double(policy.activityWindowDays) * day)
        let sales = unique(trustedSales, by: \.id).filter {
            $0.seller == seller && $0.buyer != seller && $0.confirmedAt <= now
        }
        let recent = sales.filter { $0.confirmedAt >= cutoff }
        let buyers = Set(recent.map(\.buyer)).count
        let receipts = Dictionary(uniqueKeysWithValues: sales.map { ($0.id, ($0.buyer, $0.confirmedAt)) })
        let rating = reviewMetrics(trustedReviews, receipts: receipts, now: now, policy: policy)
        var earned = Set<Badge>()
        if recent.count >= policy.minimumSales && buyers >= policy.minimumDistinctBuyers { earned.insert(.topSeller) }
        if rating.count >= policy.minimumReviewers, let average = rating.average, average >= policy.minimumRating {
            earned.insert(.appreciatedSeller)
        }
        return SellerMetrics(approvedSales: recent.count, distinctBuyers: buyers,
                             distinctReviewers: rating.count, averageStars: rating.average, badges: earned)
    }

    static func employer(_ employer: UUID, trustedApplications: [VerifiedApplication], trustedReviews: [Review],
                         now: Date, policy: Policy = .init()) -> EmployerMetrics {
        let cutoff = now.addingTimeInterval(-Double(policy.activityWindowDays) * day)
        let replyWindow = Double(policy.replyDays) * day
        let matureCutoff = now.addingTimeInterval(-replyWindow)
        let applications = unique(trustedApplications, by: \.id).filter {
            $0.employer == employer && $0.candidate != employer && $0.submittedAt <= now
        }
        let mature = applications.filter { $0.submittedAt >= cutoff && $0.submittedAt <= matureCutoff }
        let responded = mature.filter { application in
            guard let reply = application.firstHumanReplyAt,
                  reply >= application.submittedAt, reply <= now else { return false }
            return reply.timeIntervalSince(application.submittedAt) <= replyWindow
        }
        let share: Double? = mature.isEmpty ? nil : Double(responded.count) / Double(mature.count)
        let receipts = Dictionary(uniqueKeysWithValues: applications.map { ($0.id, ($0.candidate, $0.submittedAt)) })
        let rating = reviewMetrics(trustedReviews, receipts: receipts, now: now, policy: policy)
        var earned = Set<Badge>()
        if mature.count >= policy.minimumMatureApplications, let share, share >= policy.minimumReplyShare {
            earned.insert(.responsiveEmployer)
        }
        if rating.count >= policy.minimumReviewers, let average = rating.average, average >= policy.minimumRating {
            earned.insert(.recommendedEmployer)
        }
        return EmployerMetrics(measurableApplications: mature.count, replyShare: share,
                               distinctReviewers: rating.count, averageStars: rating.average, badges: earned)
    }

    private static func reviewMetrics(_ reviews: [Review], receipts: [UUID: (UUID, Date)],
                                      now: Date, policy: Policy) -> (count: Int, average: Double?) {
        let cutoff = now.addingTimeInterval(-Double(policy.badgeReviewWindowDays) * day)
        let valid = unique(reviews, by: \.receiptID).filter { review in
            guard let (person, event) = receipts[review.receiptID], person == review.reviewer else { return false }
            return (1...5).contains(review.stars) && review.submittedAt >= event
                && review.submittedAt >= cutoff && review.submittedAt <= now
        }
        // A pair trading repeatedly does not receive multiple votes in the badge average.
        let perPerson = Dictionary(grouping: valid, by: \.reviewer).values.compactMap { group in
            group.max { left, right in
                left.submittedAt == right.submittedAt
                    ? left.receiptID.uuidString < right.receiptID.uuidString
                    : left.submittedAt < right.submittedAt
            }
        }
        guard !perPerson.isEmpty else { return (0, nil) }
        return (perPerson.count, Double(perPerson.reduce(0) { $0 + $1.stars }) / Double(perPerson.count))
    }

    private static func unique<T>(_ items: [T], by key: KeyPath<T, UUID>) -> [T] {
        Dictionary(grouping: items, by: { $0[keyPath: key] }).values.compactMap { group in
            group.count == 1 ? group.first : nil
        }
    }
}
