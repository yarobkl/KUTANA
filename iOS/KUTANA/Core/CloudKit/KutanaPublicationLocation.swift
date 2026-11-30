#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI
import AuthenticationServices

struct KutanaPublicationLocation: View {
    @Binding var country: String
    @Binding var city: String
    @Binding var district: String

    struct Country { let code: String; let name: String; init(_ code: String, _ name: String) { self.code = code; self.name = name } }

    static let countries: [Country] = [
        Country("AO", "Angola"), Country("BI", "Burundi"), Country("CM", "Cameroun"),
        Country("CF", "Centrafrique"), Country("CG", "Congo-Brazzaville"), Country("CD", "Congo-Kinshasa (RDC)"),
        Country("GA", "Gabon"), Country("GQ", "Guinée équatoriale"), Country("RW", "Rwanda"),
        Country("ST", "São Tomé-et-Príncipe"), Country("TD", "Tchad")
    ]

    static func name(for code: String) -> String {
        countries.first(where: { $0.code == code })?.name ?? ""
    }

    private static let cities: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "KutanaCentralAfricaCities", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return index
    }()

    var body: some View {
        Section {
            NavigationLink {
                CountryList(country: $country, city: $city, district: $district)
            } label: {
                LabeledContent("Pays", value: country.isEmpty ? "Choisir" : Self.name(for: country))
            }
            .accessibilityIdentifier("kutana-publication-country")
            NavigationLink {
                CityList(cities: Self.cities[country] ?? [], city: $city)
            } label: {
                LabeledContent("Ville", value: city.isEmpty ? "Choisir" : city)
            }
            .disabled(country.isEmpty)
            .accessibilityLabel("Ville")
            .accessibilityValue(city.isEmpty ? "Choisir" : city)
            .accessibilityIdentifier("kutana-publication-city")
            TextField("Quartier (facultatif)", text: $district)
                .accessibilityIdentifier("kutana-publication-district")
        } header: {
            Text("Lieu")
        }
    }

    private struct CountryList: View {
        @Binding var country: String
        @Binding var city: String
        @Binding var district: String
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            List(KutanaPublicationLocation.countries, id: \.code) { entry in
                Button(entry.name) {
                    if entry.code != country { country = entry.code; city = ""; district = "" }
                    dismiss()
                }
                .accessibilityIdentifier("kutana-country-" + entry.code)
            }
            .navigationTitle("Choisir un pays")
        }
    }

    private struct CityList: View {
        let cities: [String]
        @Binding var city: String
        @State private var query = ""
        @State private var other = ""
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            List {
                ForEach(cities.filter { query.isEmpty || $0.localizedStandardContains(query) }, id: \.self) { value in
                    Button(value) { select(value) }
                }
                Section {
                    TextField("Autre localité", text: $other)
                    Button("Utiliser cette localité") { select(other.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        .disabled(other.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Link("Villes : GeoNames, CC BY 4.0 (liste adaptée)", destination: URL(string: "https://www.geonames.org/export/")!)
                }
            }
            .searchable(text: $query, prompt: "Rechercher une ville")
            .navigationTitle("Choisir une ville")
        }

        private func select(_ name: String) { city = name; dismiss() }
    }
}
/// The authorization button lives in the form, not in a competing sheet.
@MainActor
struct KutanaPublicationAuth {
    let ready: () -> Bool
    let complete: (Result<ASAuthorization, any Error>) -> Void
    var simulateLogin: (() -> Void)? = nil

    @ViewBuilder func controls(cancel: @escaping () -> Void) -> some View {
        if let simulateLogin {
            Button("Continuer avec Apple (test)", action: simulateLogin)
                .accessibilityIdentifier("kutana-guest-login-fixture")
        } else {
            SignInWithAppleButton(.signIn, onRequest: { $0.requestedScopes = [.fullName] }, onCompletion: complete)
                .frame(height: 44)
        }
        Button("Continuer le brouillon", action: cancel)
            .accessibilityIdentifier("kutana-cancel-publication-login")
    }
}
#endif
