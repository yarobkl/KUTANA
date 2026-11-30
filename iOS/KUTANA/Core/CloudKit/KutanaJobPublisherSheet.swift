#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import SwiftUI

struct KutanaJobPublisherSheet: View {
    let auth: KutanaPublicationAuth
    let refresh: @MainActor () async -> Void
    let send: @MainActor (KutanaCloudPublication.Review) async throws -> Void
    init(auth: KutanaPublicationAuth, refresh: @escaping @MainActor () async -> Void,
         send: @escaping @MainActor (KutanaCloudPublication.Review) async throws -> Void = { review in
        let container = CKContainer(identifier: KutanaCloudCatalogue.identifier)
        try await KutanaCloudPublication.live(container: container).publish(review, confirmed: true)
    }) {
        self.auth = auth
        self.refresh = refresh
        self.send = send
    }
    @Environment(\.dismiss) private var dismiss
    @State private var country = ""
    @State private var city = ""
    @State private var district = ""
    @State private var rhythm = ""
    @State private var title = ""
    @State private var company = ""
    @State private var contract = "CDD"
    @State private var details = ""
    @State private var errorText: String?
    @State private var askingLogin = false
    @State private var status = Status.editing
    private enum Status: Equatable { case editing, sending, published, uncertain }

    var body: some View {
        NavigationStack {
            Form {
                KutanaPublicationLocation(country: $country, city: $city, district: $district)
                    .disabled(status != .editing)
                Section("Offre publique") {
                    TextField("Intitulé du poste", text: $title).accessibilityIdentifier("kutana-job-title")
                    TextField("Entreprise", text: $company).accessibilityIdentifier("kutana-job-company")
                    Picker("Contrat", selection: $contract) {
                        ForEach(["CDI", "CDD", "Stage", "Alternance", "Intérim", "Freelance", "Autre"], id: \.self) { Text($0) }
                    }
                    TextField("Rythme de travail (facultatif)", text: $rhythm)
                        .accessibilityIdentifier("kutana-job-rhythm")
                    TextField("Description du poste", text: $details, axis: .vertical).lineLimit(3...8)
                        .accessibilityIdentifier("kutana-job-description")
                }.disabled(status != .editing)
                Section {
                    switch status {
                    case .editing:
                        Button("Publier mon annonce", action: publish)
                            .accessibilityIdentifier("kutana-post-job")
                    case .sending:
                        ProgressView("Publication…")
                    case .published:
                        Label("Offre publiée", systemImage: "checkmark.circle")
                            .accessibilityIdentifier("kutana-job-published")
                    case .uncertain:
                        Text("Publication non confirmée. Regarde dans Emploi avant de réessayer.")
                    }
                    if askingLogin && !auth.ready() {
                        auth.controls { askingLogin = false }
                    }
                    if let errorText { Text(errorText).foregroundStyle(.secondary) }
                } footer: {
                    Text(auth.ready() ? "Les informations saisies seront publiques. N’ajoute pas de données personnelles."
                         : "Prépare ton brouillon librement. La connexion Apple est nécessaire seulement pour publier.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Publier une offre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(status == .published ? "Retour aux offres" : "Fermer") { dismiss() }
                        .disabled(status == .sending)
                }
            }
            .interactiveDismissDisabled(status == .sending)
        }
    }

    @MainActor private func publish() {
        guard status == .editing else { return }
        do {
            let place = PublicationPlace(country: KutanaPublicationLocation.name(for: country), city: city, district: district)
            let draft = try JobDraftInput(title: title, company: company, city: city, contract: contract,
                                          description: details, publicLocation: place, workRhythm: rhythm)
            errorText = nil
            guard auth.ready() else { askingLogin = true; return }
            askingLogin = false
            status = .sending
            Task { @MainActor in
                do {
                    try await send(.init(.job(draft)))
                    guard auth.ready() else { dismiss(); return }
                    status = .published
                    await refresh()
                } catch KutanaCloudPublication.Rejection.iCloudUnavailable {
                    errorText = "Connecte-toi à iCloud pour publier."
                    status = .editing
                } catch {
                    status = .uncertain
                }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
#endif
