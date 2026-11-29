#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit
import UserNotifications

struct KutanaAlertPreferences: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("kutana.alerts.messages.v1") private var messages = true
    @AppStorage("kutana.alerts.applications.v1") private var applications = true
    @AppStorage("kutana.alerts.sales.v1") private var sales = true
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
#endif
