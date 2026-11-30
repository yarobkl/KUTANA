import Foundation

/// Immutable, local-only publication input. Ownership and the draft status are
/// assigned by an authenticated KUTANA-only PostgreSQL function, not by iOS.
enum DraftValidationError: LocalizedError {
    case title, company, city, description, category, contract, price, location
    case missingPublicationTitle, missingPublicationDescription, publicationTooLarge

    var errorDescription: String? {
        switch self {
        case .title: "Le titre doit contenir entre 5 et 160 caractères."
        case .company: "Indiquez le nom de l'entreprise."
        case .city: "Indiquez une ville au Congo."
        case .description: "La description doit contenir entre 30 et 12 000 caractères pour un emploi, ou entre 10 et 12 000 pour une annonce."
        case .category: "Choisissez une catégorie."
        case .contract: "Choisissez un type de contrat."
        case .location: "Choisis un pays et une ville."
        case .missingPublicationTitle: "Ajoute un titre."
        case .missingPublicationDescription: "Ajoute une description."
        case .publicationTooLarge: "Cette publication est trop volumineuse pour être enregistrée."
        case .price: "Indiquez un prix valide en FCFA."
        }
    }
}

struct JobDraftInput: Encodable, Sendable {
    let p_title: String
    let p_company: String
    let p_city: String
    let p_contract_type: String
    let p_description: String

    init(title: String, company: String, city: String, contract: String, description: String, publicLocation: PublicationPlace? = nil, workRhythm: String = "") throws {
        let title = Self.clean(title)
        let company = Self.clean(company)
        let city = Self.clean(city)
        let contract = Self.clean(contract)
        let description = Self.clean(description)
        if let publicLocation {
            try publicLocation.validate()
            try publicLocation.validateText(title: title, description: description, extra: company + workRhythm)
        } else {
            guard (5...160).contains(title.count) else { throw DraftValidationError.title }
            guard (30...12000).contains(description.count) else { throw DraftValidationError.description }
        }
        guard (2...160).contains(company.count) else { throw DraftValidationError.company }
        guard (2...120).contains(city.count) else { throw DraftValidationError.city }
        guard ["CDI", "CDD", "Stage", "Alternance", "Intérim", "Freelance", "Autre"].contains(contract) else {
            throw DraftValidationError.contract
        }
        p_title = title; p_company = company; p_city = city
        p_contract_type = contract; p_description = publicLocation?.addingContext(to: description, rhythm: workRhythm) ?? description
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ListingDraftInput: Encodable, Sendable {
    let p_category: String
    let p_title: String
    let p_description: String
    let p_city: String
    let p_price_xaf: Int64

    init(category: String, title: String, description: String, city: String, price: String, publicLocation: PublicationPlace? = nil) throws {
        let category = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let city = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ListingCategories.all.contains(category) else {
            throw DraftValidationError.category
        }
        if let publicLocation {
            try publicLocation.validate()
            try publicLocation.validateText(title: title, description: description, extra: "")
        } else {
            guard (3...160).contains(title.count) else { throw DraftValidationError.title }
            guard (10...12000).contains(description.count) else { throw DraftValidationError.description }
        }
        guard (2...120).contains(city.count) else { throw DraftValidationError.city }
        let digits = price.replacingOccurrences(of: " ", with: "")
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let amount = Int64(digits), (0...100_000_000_000).contains(amount) else {
            throw DraftValidationError.price
        }
        p_category = category; p_title = title; p_description = publicLocation?.addingContext(to: description) ?? description
        p_city = city; p_price_xaf = amount
    }
}


// Reuse deployed CloudKit fields; legacy betas can still display the offer.
// The byte ceiling protects storage, not the length of an ordinary description.
struct PublicationPlace: Sendable {
    let country: String
    let city: String
    let district: String

    func validate() throws {
        guard !country.isEmpty, !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw DraftValidationError.location }
    }

    func validateText(title: String, description: String, extra: String) throws {
        guard !title.isEmpty else { throw DraftValidationError.missingPublicationTitle }
        guard !description.isEmpty else { throw DraftValidationError.missingPublicationDescription }
        guard title.utf8.count + description.utf8.count + extra.utf8.count + district.utf8.count < 512_000
        else { throw DraftValidationError.publicationTooLarge }
    }

    func addingContext(to description: String, rhythm: String = "") -> String {
        let district = district.trimmingCharacters(in: .whitespacesAndNewlines)
        let rhythm = rhythm.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = [city, district, country].filter { !$0.isEmpty }.joined(separator: ", ")
        return ([description, "Lieu : " + location] + (rhythm.isEmpty ? [] : ["Rythme : " + rhythm]))
            .joined(separator: "\n\n")
    }
}

enum ListingCategories {
    // Keep stored values already in the catalog. In particular, the visible
    // « Autre » tab still retrieves the existing CloudKit « Autres » records.
    static let all = [
        "Électroménager", "Véhicules", "Meubles", "Informatique", "Mode",
        "Téléphones", "TV, audio et photo", "Maison", "Bricolage et jardin",
        "Sport et loisirs", "Livres et fournitures scolaires", "Jeux et consoles",
        "Bébé et enfants", "Beauté et soins", "Matériel professionnel",
        "Pièces et accessoires auto", "Accessoires pour animaux", "Autres"
    ]

    static func title(_ key: String) -> String { key == "Autres" ? "Autre" : key }
}
