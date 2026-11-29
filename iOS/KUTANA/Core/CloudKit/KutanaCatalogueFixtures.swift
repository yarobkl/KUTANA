#if KUTANA_CLOUD_QA && targetEnvironment(simulator)
import Foundation

/// These are fictional examples, never compiled into a device build.
enum KutanaCatalogueFixtures {
    static let jobs: [JobRecord] = [
        job("Chargé de clientèle", "Atelier Horizon", "Brazzaville", "CDI"),
        job("Assistant logistique", "Kintélé Services", "Pointe-Noire", "CDD"),
        job("Assistant communication", "Studio Mboté", "Brazzaville", "Stage")
    ]
    static let listings: [ListingRecord] = [
        listing("Vélo de ville", "Véhicules", "Brazzaville", 85000),
        listing("Bureau en bois", "Meubles", "Pointe-Noire", 45000),
        listing("Clavier sans fil", "Informatique", "Brazzaville", 22000)
    ]

    private static func job(_ title: String, _ company: String, _ city: String, _ contract: String) -> JobRecord {
        JobRecord(id: UUID(), author_id: UUID(), title: title, company: company, city: city,
                  contract_type: contract, description: "Offre fictive créée pour vérifier la lisibilité des fiches KUTANA.",
                  status: "published", created_at: .now)
    }

    private static func listing(_ title: String, _ category: String, _ city: String, _ price: Int64) -> ListingRecord {
        ListingRecord(id: UUID(), seller_id: UUID(), category: category, title: title,
                      description: "Annonce fictive créée pour vérifier la présentation sur iPhone.",
                      city: city, price_xaf: price, status: "published", created_at: .now)
    }
}
#endif
