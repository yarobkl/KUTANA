#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import Foundation
import SwiftUI
import UIKit

@MainActor
final class KutanaNativeShareInbox: ObservableObject {
    static let shared = KutanaNativeShareInbox()

    struct Invitation: Identifiable {
        let metadata: CKShare.Metadata
        var id: CKRecord.ID { metadata.share.recordID }
        var isApplication: Bool { metadata.hierarchicalRootRecordID?.zoneID.zoneName.hasPrefix("cv-") == true }
    }

    @Published private(set) var invitations: [Invitation] = []

    func receive(_ metadata: CKShare.Metadata) {
        guard metadata.containerIdentifier == KutanaCloudCatalogue.identifier,
              metadata.share.publicPermission == .none,
              metadata.participantRole == .privateUser, metadata.participantPermission == .readOnly,
              let zone = metadata.hierarchicalRootRecordID?.zoneID.zoneName,
              zone.hasPrefix("cv-") || zone.hasPrefix("conversation-"),
              !invitations.contains(where: { $0.id == metadata.share.recordID }) else { return }
        if invitations.count >= 10 { invitations.removeFirst() }
        invitations.append(Invitation(metadata: metadata))
    }

    func remove(_ id: CKRecord.ID) { invitations.removeAll { $0.id == id } }

    func clear() { invitations.removeAll() }
}

@MainActor
final class KutanaNativeShareAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        KutanaRemotePush.shared.accepted(deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        KutanaRemotePush.shared.registrationFailed()
    }

    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let metadata = options.cloudKitShareMetadata { KutanaNativeShareInbox.shared.receive(metadata) }
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = KutanaNativeShareSceneDelegate.self
        return config
    }
}

@MainActor
final class KutanaNativeShareSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let metadata = options.cloudKitShareMetadata { KutanaNativeShareInbox.shared.receive(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        KutanaNativeShareInbox.shared.receive(metadata)
    }
}
#endif
