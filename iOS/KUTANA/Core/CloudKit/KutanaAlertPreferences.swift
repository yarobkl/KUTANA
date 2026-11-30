#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit
import UserNotifications

struct KutanaAlertPreferences: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("kutana.alerts.messages.v1") private var messages = true
    @AppStorage("kutana.alerts.applications.v1") private var applications = true
    @AppStorage("kutana.alerts.sales.v1") private var sales = true
    @AppStorage("kutana.alerts.publications.v1") private var publications = true
    @AppStorage("kutana.alerts.interactions.v1") private var interactions = true
    @State private var authorization: UNAuthorizationStatus?
    @State private var changing = false

    var body: some View {
        List {
            Section {
                if authorization == .authorized || authorization == .provisional || authorization == .ephemeral {
                    Label("Autorisées sur cet iPhone", systemImage: "checkmark.circle")
                } else if authorization == .notDetermined {
                    Button {
                        Task { await ask() }
                    } label: {
                        Label("Autoriser les notifications", systemImage: "bell")
                    }
                    .disabled(changing)
                    .accessibilityIdentifier("kutana-enable-notifications")
                } else if authorization == .denied {
                    Text("Les notifications sont désactivées dans les réglages de l’iPhone.")
                    Button("Ouvrir les réglages iOS") {
                        guard let settings = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(settings)
                    }
                } else {
                    ProgressView("Vérification…")
                }
            } header: {
                Text("Autorisation iOS")
            } footer: {
                Text("Le contenu des messages, des candidatures et des ventes n’apparaît pas dans les alertes.")
            }
            Section("Mes alertes") {
                Toggle(KutanaAlertPolicy.Topic.messages.label, isOn: $messages)
                Toggle(KutanaAlertPolicy.Topic.applications.label, isOn: $applications)
                Toggle(KutanaAlertPolicy.Topic.sales.label, isOn: $sales)
                Toggle(KutanaAlertPolicy.Topic.publications.label, isOn: $publications)
                Toggle(KutanaAlertPolicy.Topic.interactions.label, isOn: $interactions)
            }
            Section {
                Text("Version de développement. Les notifications à distance ne sont pas encore connectées.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Notifications")
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    @MainActor private func refresh() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor private func ask() async {
        guard authorization == .notDetermined, !changing else { return }
        changing = true
        defer { changing = false }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refresh()
    }
}

/// The app never opens the system prompt without an affirmative first tap.
struct KutanaFirstLoginAlertChoice: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage("kutana.alerts.firstLoginDismissed.v1") private var dismissed = false
    @State private var permission: UNAuthorizationStatus?
    @State private var changing = false
    @State private var error = false

    var body: some View {
        if KutanaAlertPolicy.shouldOfferFirstLoginPermission(sessionJustAuthorized: true,
                                                           permissionUndecided: permission == .notDetermined,
                                                           previouslyDismissed: dismissed) {
            Section("Reste au courant") {
                Text("Choisis si KUTANA peut t’envoyer des alertes. Tu pourras modifier ton choix dans Compte → Notifications.")
                    .font(.subheadline)
                Button("Activer les notifications") { Task { await request() } }
                    .disabled(changing)
                    .accessibilityIdentifier("kutana-first-alert-enable")
                Button("Non merci") { dismissed = true }
                    .disabled(changing)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("kutana-first-alert-skip")
                if error {
                    Text("Impossible de demander l’autorisation pour le moment. Tu peux réessayer depuis Notifications.")
                        .font(.footnote)
                }
            }
            .onChange(of: phase) { _, next in
                if next == .active { Task { await refresh() } }
            }
        } else {
            // Attach the initial query even when no row needs to be drawn.
            Color.clear.frame(height: 0).listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .accessibilityHidden(true)
                .task { await refresh() }
        }
    }

    @MainActor private func refresh() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor private func request() async {
        guard !changing, permission == .notDetermined else { return }
        changing = true
        defer { changing = false }
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refresh()
        } catch {
            self.error = true
        }
    }
}
#endif
