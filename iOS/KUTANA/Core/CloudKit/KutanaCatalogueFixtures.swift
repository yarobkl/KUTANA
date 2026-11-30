#if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
import Foundation

/// These are fictional examples, never compiled into a device build.
enum KutanaCatalogueFixtures {
    static let jobs: [JobRecord] = [
        job(1, "Chargé de clientèle", "Atelier Horizon", "Brazzaville", "CDI"),
        job(2, "Assistant logistique", "Kintélé Services", "Pointe-Noire", "CDD"),
        job(3, "Assistant communication", "Studio Mboté", "Brazzaville", "Stage")
    ]
    static let listings: [ListingRecord] = [
        listing(11, "Réfrigérateur 250 L d’occasion", "Électroménager", "Brazzaville", 85000),
        listing(12, "Bureau en bois", "Meubles", "Pointe-Noire", 45000),
        listing(13, "Clavier sans fil", "Informatique", "Brazzaville", 22000)
    ]

    static let extraCategories = [listing(14, "Manette de recette", "Jeux et consoles", "Brazzaville", 1000),
                                  listing(15, "Objet divers de recette", "Autres", "Brazzaville", 1000)]

    private static func fixtureID(_ index: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, index))
    }

    private static func job(_ index: UInt8, _ title: String, _ company: String, _ city: String, _ contract: String) -> JobRecord {
        JobRecord(id: fixtureID(index), author_id: fixtureID(90), title: title, company: company, city: city,
                  contract_type: contract, description: "Offre fictive créée pour vérifier la lisibilité des fiches KUTANA.",
                  status: "published", created_at: .now)
    }

    private static func listing(_ index: UInt8, _ title: String, _ category: String, _ city: String, _ price: Int64) -> ListingRecord {
        ListingRecord(id: fixtureID(index), seller_id: fixtureID(91), category: category, title: title,
                      description: "Bon état. À récupérer sur place, secteur Moungali. Mise en marche possible au retrait. Exemple fictif.",
                      city: city, price_xaf: price, status: "published", created_at: .now)
    }
}
#endif
