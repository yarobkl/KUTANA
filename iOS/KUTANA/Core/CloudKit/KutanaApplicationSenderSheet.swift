import CloudKit
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens for the selected immutable offer, after Apple sign-in.
/// The caller must compare the supplied profile key with the *live* Apple session.
struct KutanaApplicationSenderSheet: View {
    let jobID: UUID
    let jobTitle: String
    let recruiterLabel: String
    let expectedProfileKey: String
    let isCurrentAppleSession: @MainActor (String) -> Bool
    private let transfer = KutanaPrivateApplicationTransfer()

    init(jobID: UUID, jobTitle: String, recruiterLabel: String, expectedProfileKey: String,
         isCurrentAppleSession: @escaping @MainActor (String) -> Bool) {
        self.jobID = jobID
        self.jobTitle = jobTitle
        self.recruiterLabel = recruiterLabel
        self.expectedProfileKey = expectedProfileKey
        self.isCurrentAppleSession = isCurrentAppleSession
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var confirmation = false
    @State private var busy = false
    @State private var review: KutanaPrivateApplicationTransfer.Review?
    @State private var invitation: KutanaPrivateApplicationTransfer.PendingInvitation?
    @State private var offerReview: SharePreview?
    @State private var message: String?
    @State private var task: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var confirmationUnavailable = false
    @State private var closedForAccount = false

    private struct SharePreview: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Offre sélectionnée") {
                    Text(jobTitle).font(.headline)
                    Text(recruiterLabel).foregroundStyle(.secondary)
                }

                Section("CV au format PDF") {
                    if let review {
                        // Only show the measured page count; not a filename or PDF
                        // content in the app switcher or screen capture.
                        Label("\(review.pageCount) page(s) · PDF vérifié", systemImage: "doc.text")
                            .privacySensitive()
                    }

                    if !closedForAccount && invitation == nil {
                        if !confirmationUnavailable {
                            Button(review == nil ? "Choisir un CV" : "Remplacer le CV") {
                                guard hasCurrentAppleSession else { invalidateAccount(); return }
                                importing = true
                            }
                            .disabled(busy)
                            .accessibilityIdentifier("kutana-application-import-cv")

                            if review != nil {
                                Button("Confirmer la candidature") { confirmation = true }
                                    .disabled(busy)
                                    .accessibilityIdentifier("kutana-application-confirm")
                            }
                        }
                        Text("8 Mo et 15 pages maximum. Le fichier n’est pas publié dans l’offre.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if let invitation, !closedForAccount {
                    Section("Invitation privée") {
                        Text("Le CV a été enregistré dans un partage privé. KUTANA ne confirme ni l’envoi de l’invitation ni sa réception.")
                        Button("Partager l’invitation privée") { beginSharing(invitation) }
                            .disabled(busy)
                            .accessibilityIdentifier("kutana-application-share")
                        Text("Choisis le canal du recruteur indiqué. Seul son compte iCloud autorisé peut ouvrir l’invitation.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if busy { Section { ProgressView("Vérification en cours…") } }
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
            }
            .navigationTitle("Postuler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { clearAll(); dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf],
                      allowsMultipleSelection: false, onCompletion: handleFile)
        .confirmationDialog("Confirmer ce CV pour cette offre ?", isPresented: $confirmation, titleVisibility: .visible) {
            Button("Enregistrer le CV privé") { saveConfirmed() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Après l’enregistrement, partage l’invitation avec le recruteur. Rien ne sera envoyé automatiquement.")
        }
        .sheet(item: $offerReview) { item in ActivitySheet(url: item.url) }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in invalidateAccount() }
        .onChange(of: scenePhase) { _, phase in
            if !hasCurrentAppleSession {
                invalidateAccount()
            } else if phase == .background {
                // Avoid leaving draft/review bytes in a backgrounded view.
                // If a save was in flight its outcome must not be guessed.
                if busy && review != nil { confirmationUnavailable = true }
                clearDraft()
                if confirmationUnavailable {
                    message = "Enregistrement non confirmé. Ne le relance pas depuis cette fiche."
                }
            }
        }
        .onAppear {
            if !hasCurrentAppleSession { invalidateAccount() }
        }
        .onDisappear { clearAll() }
    }

    @MainActor private var hasCurrentAppleSession: Bool {
        !expectedProfileKey.isEmpty && !closedForAccount && isCurrentAppleSession(expectedProfileKey)
    }

    @MainActor private func handleFile(_ result: Result<[URL], any Error>) {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy, !confirmationUnavailable, invitation == nil,
              case .success(let selected) = result, selected.count == 1,
              let url = selected.first else { return }
        review = nil
        busy = true
        message = nil
        let token = generation
        task = Task { @MainActor in
            defer { if generation == token { busy = false; task = nil } }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try Self.readPDF(url)
                }
                let pdf = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                guard generation == token, hasCurrentAppleSession else { return }
                let approved = try await transfer.review(jobID: jobID, pdf: pdf)
                try Task.checkCancellation()
                guard generation == token, hasCurrentAppleSession,
                      approved.jobID == jobID else { return }
                review = approved
            } catch is CancellationError {
                // Lifecycle/account cancellation should not leave stale state behind.
            } catch {
                if generation == token && hasCurrentAppleSession {
                    message = Self.reviewMessage(error)
                }
            }
        }
    }

    @MainActor private func saveConfirmed() {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy, !confirmationUnavailable, let review, review.jobID == jobID else { return }
        busy = true
        message = nil
        let token = generation
        task = Task { @MainActor in
            defer {
                if generation == token { busy = false; task = nil; self.review = nil }
            }
            do {
                let receipt = try await transfer.prepareInvitation(for: review, confirmed: true)
                try Task.checkCancellation()
                guard generation == token, hasCurrentAppleSession, receipt.jobID == jobID else { return }
                invitation = receipt
            } catch {
                if generation == token && hasCurrentAppleSession {
                    // CloudKit might have saved even if the response was ambiguous.
                    confirmationUnavailable = true
                    message = "Enregistrement non confirmé. Aucune invitation n’a été envoyée. Ne le relance pas depuis cette fiche."
                }
            }
        }
    }

    @MainActor private func beginSharing(_ invitation: KutanaPrivateApplicationTransfer.PendingInvitation) {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy, invitation.jobID == jobID else { return }
        busy = true
        message = nil
        let token = generation
        task = Task { @MainActor in
            defer { if generation == token { busy = false; task = nil } }
            do {
                let url = try await transfer.privateSharingURL(for: invitation)
                try Task.checkCancellation()
                guard generation == token, hasCurrentAppleSession else { return }
                offerReview = SharePreview(url: url)
            } catch {
                if generation == token && hasCurrentAppleSession {
                    message = "Le partage privé est indisponible. Aucune invitation n’a été envoyée."
                }
            }
        }
    }

    @MainActor private func clearDraft() {
        generation = UUID()
        task?.cancel()
        task = nil
        busy = false
        importing = false
        confirmation = false
        review = nil
    }

    @MainActor private func clearAll() {
        clearDraft()
        invitation = nil
        offerReview = nil
    }

    @MainActor private func invalidateAccount() {
        clearAll()
        closedForAccount = true
        message = "La session a changé. Ferme cette fiche puis reconnecte-toi pour reprendre."
    }

    nonisolated private static func reviewMessage(_ error: any Error) -> String {
        switch error {
        case KutanaApplicationPDF.Rejection.tooLarge: "Le PDF dépasse 8 Mo."
        case KutanaApplicationPDF.Rejection.pageLimit: "Le PDF dépasse 15 pages."
        case KutanaApplicationPDF.Rejection.lockedPDF: "Choisis un PDF non protégé."
        case KutanaApplicationPDF.Rejection.empty, KutanaApplicationPDF.Rejection.invalidPDF: "Choisis un PDF lisible."
        default: "Impossible de vérifier ce PDF ou le recruteur de cette offre. Réessaie sans envoyer le document ailleurs."
        }
    }

    /// File-provider downloads are coordinated and read in bounded chunks, never
    /// through Data(contentsOf:) on an arbitrary potentially oversized URL.
    nonisolated private static func readPDF(_ url: URL) throws -> KutanaApplicationPDF {
        guard url.isFileURL else { throw KutanaApplicationPDF.Rejection.invalidPDF }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var ioError: NSError?
        var result: Result<KutanaApplicationPDF, any Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &ioError) { coordinated in
            result = Result {
                try Task.checkCancellation()
                let properties = try coordinated.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink != true else {
                    throw KutanaApplicationPDF.Rejection.invalidPDF
                }
                if let size = properties.fileSize, size > KutanaApplicationPDF.maximumBytes {
                    throw KutanaApplicationPDF.Rejection.tooLarge
                }
                let handle = try FileHandle(forReadingFrom: coordinated)
                defer { try? handle.close() }
                var bytes = Data()
                let limit = KutanaApplicationPDF.maximumBytes + 1
                while bytes.count < limit {
                    try Task.checkCancellation()
                    guard let chunk = try handle.read(upToCount: min(65_536, limit - bytes.count)),
                          !chunk.isEmpty else { break }
                    bytes.append(chunk)
                }
                return try KutanaApplicationPDF(bytes: bytes)
            }
        }
        if let ioError { throw ioError }
        guard let result else { throw KutanaApplicationPDF.Rejection.invalidPDF }
        return try result.get()
    }

    private struct ActivitySheet: UIViewControllerRepresentable {
        let url: URL

        func makeUIViewController(context: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            // Hide generic clipboard and built-in public posting actions. Other installed
            // activities are outside KUTANA; forwarding does not widen the named ACL.
            controller.excludedActivityTypes = [.copyToPasteboard, .openInIBooks, .postToFacebook,
                                                .postToTwitter, .postToWeibo, .postToTencentWeibo]
            return controller
        }

        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
}
