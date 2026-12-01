#if !DEBUG || !targetEnvironment(simulator)
#error("KUTANA fixture app is Simulator Debug only")
#endif
import SwiftUI

@main
struct FixtureApp: App {
    var body: some Scene {
        WindowGroup { DirectChatFixtureView() }
    }
}

struct DirectChatFixtureView: View {
    private let client = FixtureClient(port: FixtureConfiguration.port)
    @State private var session: FixtureClient.Session?
    @State private var role = ""
    @State private var inbox: [FixtureClient.Thread] = []
    @State private var thread: FixtureClient.Thread?
    @State private var alert: String?
    @State private var notificationsAllowed = false
    @State private var busy = false
    @State private var note: String?
    @State private var failed = false
    @State private var draft: FixtureClient.Choice?
    @State private var pending: UUID?
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Recette locale. Comptes, annonces, messages et notifications fictifs.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if session == nil {
                    Section("Identités synthétiques") {
                        loginButton("Acheteur fictif", role: "buyer")
                        loginButton("Vendeur fictif", role: "seller")
                        loginButton("Tiers fictif", role: "outsider")
                    }
                } else if let thread, let session {
                    chat(thread, session: session)
                } else if let session {
                    inboxView(session)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let note, alert == nil {
                    Text(note).foregroundStyle(failed ? Color.red : Color.primary)
                        .accessibilityIdentifier("fixture.note")
                        .padding(10).frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                }
                if let alert, let session, thread == nil {
                    Button("Nouvelle activité privée") { resume(alert, session: session) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("fixture.alert")
                        .padding(10).frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let thread, let session {
                    composer(thread, session: session)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                }
            }
            .navigationTitle("Messagerie · Recette")
            .toolbar {
                if thread != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Boîte de réception") {
                            guard let session, pending == nil else { return }
                            run {
                                inbox = try await client.inbox(session).threads
                                thread = nil
                                draft = nil
                                confirm = false
                                note = nil
                            }
                        }
                    }
                }
            }
            .disabled(busy)

        }
    }

    @ViewBuilder private func loginButton(_ title: String, role newRole: String) -> some View {
        Button(title) {
            run {
                let fresh = try await client.login(newRole)
                let loaded = try await client.inbox(fresh)
                session = fresh
                role = newRole
                inbox = loaded.threads
                note = nil
            }
        }
    }

    @ViewBuilder private func inboxView(_ session: FixtureClient.Session) -> some View {
        Section("Notifications de recette") {
            Button(notificationsAllowed ? "Désactiver les notifications fictives" : "Activer les notifications fictives") {
                run {
                    notificationsAllowed = try await client.permission(!notificationsAllowed, session: session).allowed
                    if !notificationsAllowed { alert = nil }
                }
            }
            if notificationsAllowed {
                Button("Rechercher une notification fictive") {
                    run {
                        alert = try await client.notification(session).thread
                        note = alert == nil ? "Aucune notification fictive." : nil
                    }
                }
            }
        }
        Section("Boîte de réception") {
            if inbox.isEmpty { Text("Aucune conversation.") }
            ForEach(inbox) { item in
                Button(item.card.title) { resume(item.id, session: session) }
            }
            Button("Actualiser les conversations") {
                run { inbox = try await client.inbox(session).threads }
            }
        }
        if role == "buyer" {
            Section("Démarrer un fil de recette") {
                Button("Contacter le vendeur fictif") {
                    begin("sale", FixtureConfiguration.sale, session: session)
                }
                Button("Ouvrir ma candidature fictive") {
                    begin("application", FixtureConfiguration.application, session: session)
                }
            }
        }
        Section {
            Button("Changer d’identité de recette") {
                run {
                    _ = try? await client.revoke(session)
                    self.session = nil
                    role = ""
                    inbox = []
                    alert = nil
                    notificationsAllowed = false
                    thread = nil
                    draft = nil
                    pending = nil
                    note = nil
                }
            }
        }
    }

    @ViewBuilder private func chat(_ thread: FixtureClient.Thread, session: FixtureClient.Session) -> some View {
        Section {
            Text(thread.card.title).font(.headline)
            if thread.card.kind == "sale" { Text(thread.card.status == "available" ? "Annonce disponible" : "État indisponible") }
            if thread.card.confirmed == true { Text("Candidature reçue") }
            if thread.card.pdf_displayed == true { Text("CV consulté") }
            if thread.card.interested == true { Text("Le recruteur est intéressé") }
        }
        Section("Messages") {
            ForEach(thread.timeline) { event in
                if event.kind == "message" {
                    VStack(alignment: .leading) {
                        Text(event.side == thread.own_side ? "Moi" : "Autre participant")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(FixtureClient.Choice.text(for: event.opaque_packet))
                    }
                }
            }
            Button("Actualiser le fil") { resume(thread.id, session: session) }
        }
    }

    @ViewBuilder private func composer(_ thread: FixtureClient.Thread, session: FixtureClient.Session) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let draft {
                Text(draft.text).accessibilityIdentifier("fixture.draft")
                if confirm {
                    Text("Envoyer ce message de recette ?").font(.footnote)
                    Button("Confirmer l’envoi fictif") {
                        confirm = false
                        submit(thread, draft, session: session)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("fixture.send.confirm")
                    Button("Annuler") { confirm = false }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("fixture.send.cancel")
                } else {
                    Button(pending == nil ? "Envoyer" : "Réessayer le même envoi") { confirm = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("fixture.send.prepare")
                    if pending == nil {
                        Button("Effacer le brouillon", role: .destructive) { self.draft = nil }
                            .buttonStyle(.bordered)
                    }
                }
            } else {
                let choice: FixtureClient.Choice = if thread.card.kind == "sale" {
                    thread.own_side == "first" ? .availability : .available
                } else {
                    thread.own_side == "first" ? .followUp : .reviewing
                }
                Button(choice.label) { draft = choice; note = nil }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("fixture.draft.shortcut")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func begin(_ kind: String, _ id: String, session: FixtureClient.Session) {
        run {
            thread = try await client.open(kind: kind, context: id, session: session)
            note = nil
        }
    }
    private func resume(_ id: String, session: FixtureClient.Session) {
        run {
            thread = try await client.thread(id, session: session)
            if alert == id { alert = nil }
            note = nil
        }
    }
    private func submit(_ thread: FixtureClient.Thread, _ choice: FixtureClient.Choice, session: FixtureClient.Session) {
        let operation = pending ?? UUID()
        pending = operation
        run {
            _ = try await client.send(thread.id, operation: operation, choice: choice, session: session)
            draft = nil
            pending = nil
            note = "Message enregistré par le courtier de recette."
            self.thread = (try? await client.thread(thread.id, session: session)) ?? thread
        }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failed = false
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch {
                failed = true
                note = pending == nil ? "Recette indisponible. Réessaie." : "Envoi non confirmé. Tu peux reprendre le même envoi."
            }
        }
    }
}
