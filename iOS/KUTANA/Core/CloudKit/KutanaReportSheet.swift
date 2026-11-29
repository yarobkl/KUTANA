#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI

struct KutanaReportSheet: View {
    let subject: KutanaModerationReport.Subject
    @Environment(\.dismiss) private var dismiss
    @State private var reason: KutanaModerationReport.Reason?
    @State private var details = ""
    @State private var review: KutanaModerationReport.Draft?
    @State private var error = false

    private var options: [KutanaModerationReport.Reason] {
        KutanaModerationReport.Reason.allCases.filter { value in
            subject == .appProblem ? (value == .technical || value == .other) : value != .technical
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let review {
                    Section("Aperçu") {
                        Text(review.reason.label).font(.headline)
                        if !review.details.isEmpty { Text(review.details) }
                    }
                    Section {
                        Text("Aperçu de développement. Aucun signalement n’a été envoyé.")
                            .accessibilityIdentifier("kutana-report-not-sent")
                    }
                    Button("Modifier") { self.review = nil }
                } else {
                    Section("Motif") {
                        Picker("Sélectionner", selection: $reason) {
                            Text("Choisir un motif").tag(KutanaModerationReport.Reason?.none)
                            ForEach(options, id: \.self) { value in
                                Text(value.label).tag(KutanaModerationReport.Reason?.some(value))
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("kutana-report-reason")
                    }
                    Section("Détails") {
                        TextField("Décris le problème", text: $details, axis: .vertical)
                            .lineLimit(3...6)
                            .accessibilityIdentifier("kutana-report-details")
                        Text("Ajoute uniquement des informations utiles. N’inclus pas de mot de passe, d’adresse privée ni de conversation complète.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if error { Text("Vérifie le motif et la longueur du texte.").foregroundStyle(.red) }
                    Button("Vérifier le signalement") {
                        guard let reason else { return }
                        do {
                            review = try KutanaModerationReport.Draft(subject: subject, reason: reason, details: details)
                            error = false
                        } catch { self.error = true }
                    }
                    .disabled(reason == nil)
                    .accessibilityIdentifier("kutana-report-review")
                }
            }
            .navigationTitle(subject == .appProblem ? "Aide" : "Signaler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
    }
}
#endif
