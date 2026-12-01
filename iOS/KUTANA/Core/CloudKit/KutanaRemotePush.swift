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
    private let pendingDetachKey = "kutana.apns.detach-pending.v1"
    private struct Request {
        let id = UUID()
        let task: Task<Bool, Never>
    }
    private var registration: Request?
    private var removal: Request?
    private var detachPending: Bool {
        get { UserDefaults.standard.bool(forKey: pendingDetachKey) }
        set { UserDefaults.standard.set(newValue, forKey: pendingDetachKey) }
    }

    func accepted(_ data: Data) {
        let next = hex(data)
        if deviceToken != next { uploaded = nil }
        deviceToken = next
    }

    func registrationFailed() { lastRegistrationRequest = .distantPast }

    func sync(identity: KutanaDirectChatSession, profile: String,
              stillCurrent: () -> Bool) async {
        #if !targetEnvironment(simulator)
        guard stillCurrent() else { return }
        await retryDetach(using: identity.transport)
        guard !Task.isCancelled, stillCurrent(), !detachPending,
              case .success(let install?) = installation() else { return }
        let epoch = revision
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard !Task.isCancelled, epoch == revision, stillCurrent() else { return }
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            if uploaded != "disabled" {
                markForDetach()
                await retryDetach(using: identity.transport)
                if !detachPending { uploaded = "disabled" }
            }
            return
        }
        if Date().timeIntervalSince(lastRegistrationRequest) > 1800 || deviceToken == nil {
            if Date().timeIntervalSince(lastRegistrationRequest) > 20 {
                lastRegistrationRequest = .now
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        guard let deviceToken, let session = identity.session, registration == nil else { return }
        let prefs = UserDefaults.standard
        let messages = prefs.object(forKey: "kutana.alerts.messages.v1") as? Bool ?? true
        let applications = prefs.object(forKey: "kutana.alerts.applications.v1") as? Bool ?? true
        let state = "\(profile)|\(deviceToken)|\(messages)|\(applications)"
        guard uploaded != state || Date().timeIntervalSince(uploadedAt) > 43_200 else { return }
        let transport = identity.transport
        // Keep the request independent of view cancellation. Detach must wait
        // for its outcome before removing this installation server-side.
        let request = Request(task: Task {
            do {
                try await transport.registerPushDevice(installation: install, token: deviceToken,
                    messages: messages, applications: applications, session: session)
                return true
            } catch { return false }
        })
        registration = request
        let confirmed = await request.task.value
        if registration?.id == request.id { registration = nil }
        guard confirmed, !detachPending, revision == epoch, stillCurrent(),
              self.deviceToken == deviceToken else { return }
        uploaded = state
        uploadedAt = .now
        #endif
    }

    /// Synchronously fences an in-flight registration and persists the cleanup
    /// request before an Apple or iCloud account can change locally.
    func markForDetach() {
        #if !targetEnvironment(simulator)
        revision += 1
        uploaded = nil
        detachPending = true
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { notices in
            let identifiers = notices.filter {
                ["KUTANA_MESSAGE_V1", "KUTANA_APPLICATION_V1"].contains($0.request.content.categoryIdentifier)
            }.map { $0.request.identifier }
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
        #endif
    }

    func retryDetach(using transport: KutanaSupabaseChatTransport) async {
        #if !targetEnvironment(simulator)
        guard detachPending else { return }
        if let removal {
            _ = await removal.task.value
            return
        }
        let epoch = revision
        let earlier = registration?.task
        let request = Request(task: Task {
            if let earlier { _ = await earlier.value }
            switch installation(create: false) {
            case .success(nil): return true // No installation to revoke.
            case .success(let install?):
                do { try await transport.removePushDevice(installation: install); return true }
                catch { return false }
            case .failure: return false // Retry later if the keychain is inaccessible.
            }
        })
        removal = request
        let confirmed = await request.task.value
        if removal?.id == request.id { removal = nil }
        if confirmed && revision == epoch { detachPending = false }
        #endif
    }

    private enum InstallationFailure: Error { case keychain }
    private func installation(create: Bool = true) -> Result<String?, InstallationFailure> {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "fr.yaroconsulting.kutana.apns",
            kSecAttrAccount as String: "installation.v1"]
        var result: CFTypeRef?
        var read = query
        read[kSecReturnData as String] = true
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecSuccess, let saved = result as? Data, saved.count == 32 { return .success(hex(saved)) }
        guard status == errSecItemNotFound else { return .failure(.keychain) }
        guard create else { return .success(nil) }
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { return .failure(.keychain) }
        let data = Data(random)
        var create = query
        create[kSecValueData as String] = data
        create[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(create as CFDictionary, nil)
        if added == errSecDuplicateItem { return installation() }
        return added == errSecSuccess ? .success(hex(data)) : .failure(.keychain)
    }

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
#endif
