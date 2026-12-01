#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit
import Security
import UserNotifications

@MainActor
final class KutanaRemotePush: ObservableObject {
    static let shared = KutanaRemotePush()
    @Published private(set) var deviceToken: String?
    private var lastRegistrationRequest: Date = .distantPast
    private var uploaded: String?
    private var uploadedAt: Date = .distantPast
    private var revision = 0

    func accepted(_ data: Data) {
        let next = hex(data)
        if deviceToken != next { uploaded = nil }
        deviceToken = next
    }

    func registrationFailed() { lastRegistrationRequest = .distantPast }

    func sync(identity: KutanaDirectChatSession, profile: String,
              stillCurrent: () -> Bool) async {
        #if !targetEnvironment(simulator)
        guard stillCurrent(), let install = installation() else { return }
        let epoch = revision
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard !Task.isCancelled, epoch == revision, stillCurrent() else { return }
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            if uploaded != "disabled" {
                do {
                    try await identity.transport.removePushDevice(installation: install)
                    if epoch == revision { uploaded = "disabled" }
                } catch { }
            }
            return
        }
        if Date().timeIntervalSince(lastRegistrationRequest) > 1800 || deviceToken == nil {
            if Date().timeIntervalSince(lastRegistrationRequest) > 20 {
                lastRegistrationRequest = .now
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        guard let deviceToken, let session = identity.session else { return }
        let prefs = UserDefaults.standard
        let messages = prefs.object(forKey: "kutana.alerts.messages.v1") as? Bool ?? true
        let applications = prefs.object(forKey: "kutana.alerts.applications.v1") as? Bool ?? true
        let state = "\(profile)|\(deviceToken)|\(messages)|\(applications)"
        guard uploaded != state || Date().timeIntervalSince(uploadedAt) > 43_200 else { return }
        do {
            try await identity.transport.registerPushDevice(installation: install, token: deviceToken,
                messages: messages, applications: applications, session: session)
            guard !Task.isCancelled, revision == epoch, stillCurrent() else { return }
            uploaded = state
            uploadedAt = .now
        } catch { }
        #endif
    }

    func detach(using transport: KutanaSupabaseChatTransport) async {
        #if !targetEnvironment(simulator)
        revision += 1
        uploaded = nil
        guard let install = installation() else { return }
        try? await transport.removePushDevice(installation: install)
        #endif
    }

    private func installation() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "fr.yaroconsulting.kutana.apns",
            kSecAttrAccount as String: "installation.v1"]
        var result: CFTypeRef?
        var read = query
        read[kSecReturnData as String] = true
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecSuccess, let saved = result as? Data, saved.count == 32 { return hex(saved) }
        guard status == errSecItemNotFound else { return nil }
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { return nil }
        let data = Data(random)
        var create = query
        create[kSecValueData as String] = data
        create[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(create as CFDictionary, nil)
        if added == errSecDuplicateItem { return installation() }
        return added == errSecSuccess ? hex(data) : nil
    }

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
#endif
