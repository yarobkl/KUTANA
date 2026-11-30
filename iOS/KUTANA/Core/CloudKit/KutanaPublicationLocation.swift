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
    var scope: () -> String? = { nil }
    var simulateLogin: (() -> Void)? = nil

    @ViewBuilder func controls(cancel: @escaping () -> Void) -> some View {
        if let simulateLogin {
            Button("Continuer avec Apple (test)", action: simulateLogin)
                .accessibilityIdentifier("kutana-guest-login-fixture")
        } else {
            SignInWithAppleButton(.signIn, onRequest: { _ in }, onCompletion: complete)
                .frame(height: 44)
        }
        Button("Continuer le brouillon", action: cancel)
            .accessibilityIdentifier("kutana-cancel-publication-login")
    }
}
#endif

#if DEBUG || KUTANA_NATIVE_CANDIDATE
enum KutanaPublicationFormStatus: Equatable {
    case editing, sending, checking, published, pending

    var busy: Bool { self == .sending || self == .checking }

    static func after(_ error: Error, retrying: Bool) -> (status: Self, message: String?, clearReference: Bool) {
        switch error as? KutanaCloudPublication.Rejection {
        case .some(.iCloudUnavailable):
            return (retrying ? .pending : .editing, "Connecte-toi à iCloud pour publier.", !retrying)
        case .some(.localPreparationFailed):
            return (.editing, "Les photos n’ont pas pu être préparées. Vérifie les images puis réessaie.", !retrying)
        case .some(.serverRefused):
            return (.editing, "iCloud a refusé la publication. Vérifie ton compte et réessaie.", true)
        case .some(.notConfirmed):
            return (retrying ? .pending : .editing, "Reconnecte-toi avec Apple pour publier.", !retrying)
        case .some(.pendingDraftMismatch):
            return (.editing, "Reprends exactement le brouillon précédent avec le même compte. Rien de nouveau n’a été envoyé.", false)
        default:
            return (.pending, nil, false)
        }
    }
}

struct KutanaPublicationPendingNotice: View {
    let check: () -> Void
    var body: some View {
        Text("En attente de confirmation. Vérifie l’état avant de renvoyer ton brouillon.")
            .accessibilityIdentifier("kutana-publication-pending")
        Button("Vérifier la publication", action: check)
            .accessibilityIdentifier("kutana-check-publication")
    }
}

/// The same full-width publish affordance in the Vente and Emploi forms.
struct KutanaPublishPill: View {
    let title: String
    let id: String
    let action: @MainActor () -> Void

    var body: some View {
        Button { action() } label: {
            Text(title)
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Capsule())
        }
        .buttonStyle(PublishPillStyle())
        .accessibilityIdentifier(id)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private struct PublishPillStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        private let gold = Color(red: 235.0 / 255, green: 196.0 / 255, blue: 142.0 / 255)
        private let ink = Color(red: 34.0 / 255, green: 27.0 / 255, blue: 22.0 / 255)

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(ink)
                .background(gold, in: Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.87 : 1) : 0.56)
        }
    }
}

/// A single status row occupies the publish button's place until there is an
/// authoritative result. The moving arc has a constant length, not a percent.
struct KutanaPublicationIndicator: View {
    let confirmed: Bool
    let checking: Bool
    let title: String
    let id: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let stroke = StrokeStyle(lineWidth: 2, lineCap: .round)
    private var caption: String { confirmed ? title : (checking ? "Vérification…" : "Publication…") }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().strokeBorder(.secondary.opacity(0.20), lineWidth: 2)
                if !confirmed && !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                        Circle()
                            .trim(from: 0, to: 0.28)
                            .stroke(Color.secondary, style: stroke)
                            .rotationEffect(.degrees(
                                tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360 - 90
                            ))
                    }
                }
                Circle()
                    .trim(from: 0, to: confirmed ? 1 : (reduceMotion ? 0.28 : 0))
                    .stroke(confirmed ? Color.green : Color.secondary, style: stroke)
                    .rotationEffect(.degrees(-90))
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.green)
                    .opacity(confirmed ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12).delay(0.18), value: confirmed)
            }
            .padding(1)
            .frame(width: 23, height: 23)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: confirmed)
            .accessibilityHidden(true)
            Text(caption).fontWeight(confirmed ? .semibold : .regular)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56)
        .accessibilityElement(children: .ignore)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .accessibilityLabel(caption)
        .accessibilityIdentifier(confirmed ? id : (checking ? "kutana-publication-checking" : "kutana-publication-sending"))
    }
}

extension View {
    /// Attach to the stable form, not the conditional indicator, so revisiting
    /// the row or scrolling it back onscreen cannot produce another pulse.
    @MainActor func kutanaPublicationFeedback(
        confirmed: Bool, kind: KutanaCloudPublication.Kind, reference: UUID?, scope: String?, title: String
    ) -> some View {
        self.sensoryFeedback(.impact(weight: .light, intensity: 0.65), trigger: confirmed) { wasConfirmed, isConfirmed in
            guard KutanaCloudPublication.shouldSignalSuccess(from: wasConfirmed, to: isConfirmed) else { return false }
            guard let scope else { return true } // Local simulator fixture, never a production submission.
            guard let reference else { return false }
            return KutanaCloudPublication.claimSuccessFeedback(reference, kind: kind, scope: scope)
        }
        .onChange(of: confirmed) { wasConfirmed, isConfirmed in
            guard KutanaCloudPublication.shouldSignalSuccess(from: wasConfirmed, to: isConfirmed) else { return }
            AccessibilityNotification.Announcement(title).post()
        }
    }
}
#endif
