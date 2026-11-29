import Foundation

/// Proposed featured-placement rules. This type neither marks anything as
/// promoted nor writes placements. Inputs must come from verified authority.
enum KutanaFeaturedRotation {
    enum Reason: String, Equatable, Sendable { case recognition, discovery, relevance }

    struct Candidate: Sendable {
        let listing: UUID
        let seller: UUID
        let isLive: Bool
        let expiresAt: Date
        let recognizedSeller: Bool
        let eligibleForDiscovery: Bool
        /// A relevance rank supplied by the listing catalogue/category.
        let relevanceRank: Int
    }

    struct Placement: Sendable {
        let listing: UUID
        let seller: UUID
        let reason: Reason
        let startsAt: Date
        let endsAt: Date
    }

    struct Policy: Sendable {
        var durationHours = 48
        var sellerCooldownDays = 7
        var recognitionSlots = 2
        var discoverySlots = 2
        var relevanceSlots = 1
    }

    static func select(_ source: [Candidate], history: [Placement], now: Date,
                       policy: Policy = .init()) -> [Placement] {
        let live = Dictionary(grouping: source, by: \.listing).values.compactMap { group -> Candidate? in
            guard group.count == 1, let record = group.first, record.isLive, record.expiresAt > now else { return nil }
            return record
        }
        let liveByID = Dictionary(uniqueKeysWithValues: live.map { ($0.listing, $0) })
        let duration = Double(policy.durationHours) * 3600
        let cooldown = Double(policy.sellerCooldownDays) * 86400
        var usedSellers = Set<UUID>()
        var selection: [Placement] = []
        let quota: [Reason: Int] = [.recognition: policy.recognitionSlots, .discovery: policy.discoverySlots,
                                    .relevance: policy.relevanceSlots]
        let existing = history.filter { $0.startsAt <= now && $0.endsAt > now }
            .sorted { a, b in
                a.startsAt == b.startsAt ? a.listing.uuidString < b.listing.uuidString : a.startsAt < b.startsAt
            }
        for placement in existing {
            guard let listing = liveByID[placement.listing], listing.seller == placement.seller,
                  (placement.reason == .recognition) == listing.recognizedSeller,
                  selection.filter({ $0.reason == placement.reason }).count < quota[placement.reason, default: 0]
            else { continue }
            if placement.reason == .discovery && !listing.eligibleForDiscovery { continue }
            let end = min(placement.endsAt, listing.expiresAt, placement.startsAt.addingTimeInterval(duration))
            guard end > now, usedSellers.insert(placement.seller).inserted else { continue }
            selection.append(Placement(listing: placement.listing, seller: placement.seller, reason: placement.reason,
                                       startsAt: placement.startsAt, endsAt: end))
        }
        let ranked = live.sorted { a, b in
            a.relevanceRank == b.relevanceRank ? a.listing.uuidString < b.listing.uuidString : a.relevanceRank < b.relevanceRank
        }
        func add(_ reason: Reason, where eligible: (Candidate) -> Bool) {
            var remaining = quota[reason, default: 0] - selection.filter { $0.reason == reason }.count
            for item in ranked where remaining > 0 && eligible(item) {
                guard !usedSellers.contains(item.seller),
                      !history.contains(where: {
                          $0.seller == item.seller && $0.startsAt <= now
                              && $0.endsAt > now.addingTimeInterval(-cooldown)
                      }) else { continue }
                usedSellers.insert(item.seller)
                selection.append(Placement(listing: item.listing, seller: item.seller, reason: reason,
                                           startsAt: now, endsAt: min(item.expiresAt, now.addingTimeInterval(duration))))
                remaining -= 1
            }
        }
        add(.discovery) { $0.eligibleForDiscovery && !$0.recognizedSeller }
        add(.recognition) { $0.recognizedSeller }
        // An empty discovery slot is not silently converted into a second boost.
        add(.relevance) { !$0.recognizedSeller }
        return selection
    }
}
