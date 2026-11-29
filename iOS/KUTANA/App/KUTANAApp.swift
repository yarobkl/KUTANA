import SwiftUI
import UserNotifications

final class KutanaNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = KutanaNotificationPresenter()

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
    init() { UNUserNotificationCenter.current().delegate = KutanaNotificationPresenter.shared }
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
