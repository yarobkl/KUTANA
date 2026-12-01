import SwiftUI
import UserNotifications

final class KutanaNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = KutanaNotificationPresenter()

    #if KUTANA_NATIVE_CANDIDATE
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        let info = request.content.userInfo
        let category = request.content.categoryIdentifier
        let action = response.actionIdentifier
        let isMessage = category == "KUTANA_MESSAGE_V1"
        guard isMessage || category == "KUTANA_APPLICATION_V1",
              action == UNNotificationDefaultActionIdentifier || action == "KUTANA_OPEN_V1" ||
                (isMessage && action == "KUTANA_REPLY_V1"),
              let raw = info["kutana_event_id"] as? String, let event = UUID(uuidString: raw) else {
            completionHandler()
            return
        }
        let rawDraft = action == "KUTANA_REPLY_V1" ? (response as? UNTextInputNotificationResponse)?.userText ?? "" : ""
        let draft = String(rawDraft.prefix(4000))
        let identifier = request.identifier + "|" + action
        Task { @MainActor in
            KutanaNativeAlertActions.shared.receive(event: event, request: identifier, draft: draft)
            // Confirm the local handoff to iOS; do not hold its callback for network navigation.
            completionHandler()
        }
    }
    #endif

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@main
struct KUTANAApp: App {
    #if KUTANA_NATIVE_CANDIDATE
    @UIApplicationDelegateAdaptor(KutanaNativeShareAppDelegate.self) private var shareDelegate
    #endif
    #if !KUTANA_CLOUD_QA && !KUTANA_NATIVE_CANDIDATE
    @StateObject private var identity = KutanaSessionStore()
    @Environment(\.scenePhase) private var scenePhase
    #endif
    init() {
        UNUserNotificationCenter.current().delegate = KutanaNotificationPresenter.shared
        #if KUTANA_NATIVE_CANDIDATE
        KutanaNativeAlertActions.registerCategories()
        #endif
    }
    var body: some Scene {
        WindowGroup {
            #if KUTANA_NATIVE_CANDIDATE
            KutanaNativeLaunch()
            #elseif KUTANA_CLOUD_QA
            KutanaCloudPreview()
            #elseif DEBUG
            if ProcessInfo.processInfo.arguments.contains("-kutanaNativePrototype") {
                KutanaCloudPreview()
            } else {
                currentApp
            }
            #else
            currentApp
            #endif
        }
    }

    #if !KUTANA_CLOUD_QA && !KUTANA_NATIVE_CANDIDATE
    private var currentApp: some View {
        WelcomeFlow()
            .environmentObject(identity)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await identity.restore() } }
            }
    }
    #endif
}
