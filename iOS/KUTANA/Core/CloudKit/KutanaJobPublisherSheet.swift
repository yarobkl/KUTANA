#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import SwiftUI

struct KutanaJobPublisherSheet: View {
    let auth: KutanaPublicationAuth
    let refresh: @MainActor () async -> Void
    let send: @MainActor (KutanaCloudPublication.Review, String?) async throws -> Void
    let check: @MainActor (UUID, String?) async throws -> KutanaCloudPublication.Verification

    init(auth: KutanaPublicationAuth, refresh: @escaping @MainActor () async -> Void,
         send: @escaping @MainActor (KutanaCloudPublication.Review, String?) async throws -> Void = { review, scope in
             let container = CKContainer(identifier: KutanaCloudCatalogue.identifier)
             try await KutanaCloudPublication.live(container: container).publish(review, confirmed: true, scope: scope)
         },
         check: @escaping @MainActor (UUID, String?) async throws -> KutanaCloudPublication.Verification = { id, scope in
             let container = CKContainer(identifier: KutanaCloudCatalogue.identifier)
             return try await KutanaCloudPublication.live(container: container).check(id, kind: .job, scope: scope)
         }) {
        self.auth = auth
        self.refresh = refresh
        self.send = send
        self.check = check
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
    @State private var status = KutanaPublicationFormStatus.editing
    @State private var reference: UUID?
    @State private var scope: String?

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
                        KutanaPublishPill(title: reference == nil ? "Publier mon annonce" : "Réessayer cette publication",
                                          id: "kutana-post-job", action: publish)
                    case .sending, .checking, .published:
                        KutanaPublicationIndicator(confirmed: status == .published, checking: status == .checking,
                                                   title: "Offre publiée", id: "kutana-job-published")
                    case .pending:
                        KutanaPublicationPendingNotice(check: verify)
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
                    Button(status == .published ? "Retour aux offres" : "Fermer") {
                        if status == .published, let reference, let scope, scope == auth.scope() {
                            KutanaCloudPublication.acknowledge(reference, kind: .job, scope: scope)
                        }
                        dismiss()
                    }
                        .disabled(status.busy)
                }
            }
            .interactiveDismissDisabled(status.busy)
            .kutanaPublicationFeedback(confirmed: status == .published, kind: .job, reference: reference, scope: scope, title: "Offre publiée")
            .task(id: auth.scope()) {
                guard status == .editing, let current = auth.scope(),
                      let pending = KutanaCloudPublication.pending(kind: .job, scope: current) else { return }
                reference = pending.id
                scope = current
                status = .pending
            }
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
            let current = auth.scope()
            if let current, let pending = KutanaCloudPublication.pending(kind: .job, scope: current),
               reference != pending.id {
                reference = pending.id
                scope = current
                status = .pending
                return
            }
            guard scope == nil || scope == current else { errorText = "Reconnecte le même compte pour reprendre."; return }
            let item = KutanaCloudPublication.Review(.job(draft), id: reference ?? UUID())
            let isRetry = reference != nil
            reference = item.id
            scope = current
            status = .sending
            Task { @MainActor in
                do {
                    try await send(item, current)
                    guard auth.ready(), auth.scope() == current else { dismiss(); return }
                    complete()
                } catch {
                    let result = KutanaPublicationFormStatus.after(error, retrying: isRetry)
                    errorText = result.message
                    status = result.status
                    if result.clearReference { reference = nil; scope = nil }
                }
            }
        } catch { errorText = error.localizedDescription }
    }

    @MainActor private func verify() {
        guard status == .pending, let reference, auth.ready(), scope == auth.scope() else {
            errorText = "Reconnecte le même compte pour vérifier l’offre."
            return
        }
        let current = scope
        errorText = nil
        status = .checking
        Task { @MainActor in
            do {
                let result = try await check(reference, current)
                guard auth.ready(), auth.scope() == current else { status = .pending; return }
                switch result {
                case .published: complete()
                case .missing:
                    errorText = "Offre introuvable pour l’instant. Tu peux reprendre avec le même brouillon, sans créer de doublon."
                    status = .editing
                case .unresolved: status = .pending
                }
            } catch {
                errorText = "Vérification indisponible. Réessaie quand iCloud est accessible."
                status = .pending
            }
        }
    }

    @MainActor private func complete() {
        status = .published
        Task { @MainActor in await refresh() }
    }
}
#endif
