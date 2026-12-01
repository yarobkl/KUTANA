#if DEBUG || KUTANA_NATIVE_CANDIDATE
import AuthenticationServices
import Combine
import SwiftUI

struct KutanaReportSheet: View {
    struct Live {
        let session: KutanaNativeAppleSession
        @MainActor func scope(for state: KutanaNativeAppleSession.State) -> String? {
            state == .signedIn ? session.profileKey : nil
        }
        let submit: @MainActor (KutanaModerationReport.Draft, String) async throws -> Void
    }

    let subject: KutanaModerationReport.Subject
    var live: Live? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var reason: KutanaModerationReport.Reason?
    @State private var details = ""
    @State private var review: KutanaModerationReport.Draft?
    @State private var sessionScope: String?
    @State private var reviewScope: String?
    @State private var invalid = false
    @State private var sending = false
    @State private var attempted = false
    @State private var received = false
    @State private var submissionError: String?
    @State private var activeAttempt: UUID?
    @State private var task: Task<Void, Never>?

    private var options: [KutanaModerationReport.Reason] {
        KutanaModerationReport.Reason.allCases.filter { value in
            subject == .appProblem ? (value == .technical || value == .other) : value != .technical
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if received {
                    Label("Signalement enregistré", systemImage: "checkmark.circle.fill")
                        .accessibilityIdentifier("kutana-report-received")
                } else if let live, sessionScope == nil {
                    Section {
                        Text("Connecte-toi avec Apple pour envoyer un signalement.")
                        SignInWithAppleButton(.signIn, onRequest: { _ in }, onCompletion: live.session.consume)
                            .frame(height: 44)
                    }
                } else if let review {
                    Section("Vérification") {
                        Text(review.reason.label).font(.headline)
                        if !review.details.isEmpty { Text(review.details) }
                    }
                    if live != nil {
                        if let submissionError { Text(submissionError).foregroundStyle(.secondary) }
                        Button(sending ? "Envoi en cours…" : (attempted ? "Réessayer l’envoi" : "Envoyer le signalement")) {
                            send(review)
                        }
                        .disabled(sending)
                        .accessibilityIdentifier("kutana-report-submit")
                    } else {
                        Text("Aperçu de développement. Aucun signalement n’a été envoyé.")
                            .accessibilityIdentifier("kutana-report-not-sent")
                    }
                    if !attempted { Button("Modifier") { self.review = nil } }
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
                    if invalid { Text("Vérifie le motif et la longueur du texte.").foregroundStyle(.red) }
                    Button("Vérifier le signalement") {
                        guard let reason else { return }
                        do {
                            review = try KutanaModerationReport.Draft(subject: subject, reason: reason, details: details)
                            reviewScope = sessionScope
                            invalid = false
                        } catch { invalid = true }
                    }
                    .disabled(reason == nil)
                    .accessibilityIdentifier("kutana-report-review")
                }
            }
            .navigationTitle(subject == .appProblem ? "Aide" : "Signaler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() }.disabled(sending) } }
        }
        .interactiveDismissDisabled(sending)
        .onDisappear { task?.cancel() }
        .onReceive(live?.session.$state.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { state in
            let previous = sessionScope
            let current = live?.scope(for: state)
            sessionScope = current
            guard let previous, previous != current else { return }
            task?.cancel()
            activeAttempt = nil
            sending = false; attempted = false; received = false
            review = nil; reviewScope = nil; reason = nil; details = ""; submissionError = nil
        }
    }

    @MainActor private func send(_ draft: KutanaModerationReport.Draft) {
        guard !sending, let live, let scope = reviewScope, live.scope(for: live.session.state) == scope else { return }
        sending = true
        attempted = true
        submissionError = nil
        let attempt = UUID()
        activeAttempt = attempt
        task = Task {
            defer { if activeAttempt == attempt { sending = false; activeAttempt = nil } }
            do {
                try await live.submit(draft, scope)
                guard !Task.isCancelled, activeAttempt == attempt, live.scope(for: live.session.state) == scope else { return }
                received = true
                review = nil
                details = ""
            } catch {
                guard !Task.isCancelled, activeAttempt == attempt, live.scope(for: live.session.state) == scope else { return }
                submissionError = "Envoi non confirmé. Tu peux réessayer sans renvoyer un doublon."
            }
        }
    }
}
#endif
