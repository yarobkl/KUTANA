#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import SwiftUI

struct KutanaQuickApplication: View {
    let jobID: UUID
    let title: String
    let profile: String
    let transport: KutanaSupabaseChatTransport?
    let isCurrent: @MainActor () -> Bool
    var fixture = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var names: [String] = []
    @State private var phone = ""
    @State private var status: String?
    @State private var busy = false
    @State private var sent = false
    @State private var acknowledgedNewSend = false
    @State private var work: Task<Void, Never>?
    @State private var generation = UUID()

    var body: some View {
        NavigationStack {
            Form {
                Section("Offre sélectionnée") { Text(title).font(.headline) }
                if names.count == 2, !sent {
                    Section {
                        Text(names.joined(separator: " ")).privacySensitive()
                        TextField("Numéro de téléphone", text: $phone)
                            .textContentType(.telephoneNumber)
                            .keyboardType(.phonePad)
                            .privacySensitive()
                            .accessibilityIdentifier("kutana-quick-phone")
                    } header: { Text("Ton profil") } footer: {
                        Text("Ton nom, ton prénom et ton numéro sont transmis uniquement au recruteur de cette offre. Aucun CV n’est demandé.")
                    }
                } else if !sent, isCurrent() {
                    Text("Renseigne ton nom et ton prénom dans Compte → Modifier mon profil, puis reviens ici.")
                }
                if acknowledgedNewSend {
                    KutanaApplicationSendIndicator(state: .confirmed)
                }
                if let status {
                    Text(status).accessibilityIdentifier("kutana-quick-status")
                }
            }
            .navigationTitle("Candidature rapide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if busy {
                    KutanaApplicationSendIndicator(state: .sending)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(.bar)
                } else if names.count == 2, !sent {
                    KutanaPrimaryActionButton("Envoyer ma candidature", symbol: "paperplane.fill", action: submit)
                    .disabled(Self.normalizedPhone(phone) == nil || busy || !isCurrent())
                    .accessibilityIdentifier("kutana-quick-send")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.bar)
                }
            }
        }
        .onAppear { loadProfile() }
        .onDisappear { invalidate() }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            invalidate()
            dismiss()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { invalidate() }
            else if phase == .active { loadProfile() }
        }
        .sensoryFeedback(.success, trigger: acknowledgedNewSend, condition: { _, current in current && !fixture })
        .interactiveDismissDisabled(busy)
    }

    @MainActor private func loadProfile() {
        guard isCurrent(), names.isEmpty, !sent else { return }
        if fixture { names = ["Camille", "Exemple"]; return }
        if let local = try? KutanaLocalAvatar.system().loadProfile(for: profile),
           !local.givenName.isEmpty, !local.familyName.isEmpty {
            names = [local.givenName, local.familyName]
        }
    }

    private static func normalizedPhone(_ input: String) -> String? {
        guard input.utf8.count <= 64 else { return nil }
        let number = input.filter { !" -().\u{00a0}\u{202f}".contains($0) }
        let digits = number.hasPrefix("+") ? number.dropFirst() : number[...]
        guard (8...15).contains(digits.utf8.count), digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return number
    }

    @MainActor private func submit() {
        guard !busy, !sent, isCurrent(), names.count == 2, let normalized = Self.normalizedPhone(phone) else { return }
        if fixture { sent = true; status = "Simulation : aucune candidature envoyée."; phone = ""; return }
        guard let transport else { return }
        let given = names[0], family = names[1], epoch = generation
        busy = true
        status = nil
        work = Task { @MainActor in
            defer { if generation == epoch { busy = false; work = nil } }
            do {
                let session = try await transport.signInSilently()
                guard generation == epoch, isCurrent(), !Task.isCancelled else { return }
                let result = try await transport.quickApply(job: jobID, given: given, family: family,
                                                            phone: normalized, session: session)
                guard generation == epoch, isCurrent(), !Task.isCancelled else { return }
                sent = true
                phone = ""
                if !result.alreadySubmitted {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.72)) {
                        acknowledgedNewSend = true
                    }
                }
                status = result.alreadySubmitted ? "Tu as déjà envoyé une candidature rapide pour cette offre."
                                                 : "Candidature rapide envoyée."
            } catch KutanaSupabaseChatTransport.Failure.requestRejected(404) {
                if generation == epoch, isCurrent() { status = "Impossible de postuler à cette offre." }
            } catch {
                if generation == epoch, isCurrent() { status = "Envoi non confirmé. Tu peux réessayer sans créer de doublon." }
            }
        }
    }

    @MainActor private func invalidate() {
        generation = UUID()
        work?.cancel()
        work = nil
        if busy { status = "Envoi non confirmé." }
        busy = false
        phone = ""
        names = []
    }
}

struct KutanaQuickApplicationsInbox: View {
    typealias Transport = KutanaSupabaseChatTransport
    let jobID: UUID
    let transport: Transport
    let isCurrent: @MainActor () -> Bool

    @State private var receivedPage = false
    @State private var entries: [Transport.QuickApplicant] = []
    @State private var loading = false
    @State private var more = true
    @State private var failure = false
    @State private var generation = UUID()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let canRead = isCurrent()
        let feedback = KutanaQuickInboxFeedback(canRead: canRead, receivedPage: receivedPage,
                                                loading: loading, failed: failure, count: entries.count)
        List {
            if feedback == .empty { Text("Aucune candidature rapide.") }
            ForEach(Array((canRead ? entries : []).enumerated()), id: \.offset) { _, person in
                VStack(alignment: .leading, spacing: 6) {
                    Text(person.givenName + " " + person.familyName).font(.headline)
                    Text(person.phone).textSelection(.enabled)
                }
                .privacySensitive()
            }
            if feedback == .loading { ProgressView("Chargement des candidatures…") }
            if feedback == .failed || feedback == .unavailable {
                Text("Les candidatures ne sont pas disponibles pour le moment.")
            }
            if canRead && (more || failure) {
                Button(entries.isEmpty ? "Actualiser" : "Charger la suite") { Task { await load() } }
                    .disabled(loading)
            }
        }
        .navigationTitle("Candidatures rapides")
        .task(id: scenePhase) { if scenePhase == .active { await load() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { clear() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in clear() }
        .onDisappear { clear() }
    }

    @MainActor private func load() async {
        guard !loading, isCurrent() else { return }
        let epoch = generation
        loading = true
        defer { if generation == epoch { loading = false } }
        do {
            let session = try await transport.signInSilently()
            guard generation == epoch, isCurrent(), !Task.isCancelled else { return }
            let rows = try await transport.quickApplications(job: jobID, before: entries.last?.receivedAt, session: session)
            guard generation == epoch, isCurrent(), !Task.isCancelled else { return }
            failure = false
            receivedPage = true
            entries.append(contentsOf: rows)
            more = rows.count == 30
        } catch { if generation == epoch, isCurrent() { failure = true } }
    }

    @MainActor private func clear() {
        generation = UUID()
        entries = []
        receivedPage = false
        loading = false
        more = true
        failure = false
    }
}
#endif
