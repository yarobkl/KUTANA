#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import SwiftUI

struct KutanaJobPublisherSheet: View {
    let isCurrentSession: @MainActor () -> Bool
    let refresh: @MainActor () async -> Void
    init(isCurrentSession: @escaping @MainActor () -> Bool, refresh: @escaping @MainActor () async -> Void) {
        self.isCurrentSession = isCurrentSession
        self.refresh = refresh
    }
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var company = ""
    @State private var city = ""
    @State private var contract = "CDD"
    @State private var details = ""
    @State private var errorText: String?
    @State private var isConfirming = false
    @State private var review: KutanaCloudPublication.Review?
    @State private var status = Status.editing
    private enum Status: Equatable { case editing, sending, published, uncertain }

    var body: some View {
        NavigationStack {
            Form {
                Section("Offre publique") {
                    TextField("Intitulé du poste", text: $title)
                    TextField("Entreprise", text: $company)
                    TextField("Ville", text: $city)
                    Picker("Contrat", selection: $contract) {
                        ForEach(["CDI", "CDD", "Stage", "Alternance", "Intérim", "Freelance", "Autre"], id: \.self) { Text($0) }
                    }
                    TextField("Description du poste", text: $details, axis: .vertical).lineLimit(4...8)
                }.disabled(status != .editing)
                Section {
                    switch status {
                    case .editing:
                        Button("Vérifier l’offre") { prepare() }
                    case .sending:
                        ProgressView("Publication dans CloudKit…")
                    case .published:
                        Label("Offre publiée", systemImage: "checkmark.circle")
                    case .uncertain:
                        Text("Publication non confirmée. Actualise les offres avant de réessayer.")
                    }
                    if let errorText { Text(errorText).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Publier une offre")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }.disabled(status == .sending)
                }
            }
            .interactiveDismissDisabled(status == .sending)
            .confirmationDialog("Rendre cette offre publique ?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Publier l’offre") { publish() }
                Button("Annuler", role: .cancel) { review = nil }
            } message: {
                Text("L’intitulé, l’entreprise, la ville, le contrat et la description seront visibles sans compte. Aucun CV n’est publié.")
            }
        }
    }

    @MainActor private func prepare() {
        do {
            guard isCurrentSession() else { return }
            let input = try JobDraftInput(title: title, company: company, city: city, contract: contract, description: details)
            review = KutanaCloudPublication.Review(.job(input))
            errorText = nil
            isConfirming = true
        } catch { errorText = error.localizedDescription }
    }

    @MainActor private func publish() {
        guard status == .editing, isCurrentSession(), let review else { return }
        status = .sending
        Task { @MainActor in
            do {
                let container = CKContainer(identifier: KutanaCloudCatalogue.identifier)
                try await KutanaCloudPublication.live(container: container).publish(review, confirmed: true)
                guard isCurrentSession() else { dismiss(); return }
                status = .published
                await refresh()
            } catch {
                status = .uncertain
            }
        }
    }
}
#endif
