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
    let useSyntheticPDF: Bool
    let isCurrentAppleSession: @MainActor (String) -> Bool
    private let transfer: KutanaPrivateApplicationTransfer?

    init(jobID: UUID, jobTitle: String, recruiterLabel: String, expectedProfileKey: String,
         useSyntheticPDF: Bool = false, isCurrentAppleSession: @escaping @MainActor (String) -> Bool) {
        self.jobID = jobID
        self.jobTitle = jobTitle
        self.recruiterLabel = recruiterLabel
        self.expectedProfileKey = expectedProfileKey
        #if targetEnvironment(simulator)
        self.useSyntheticPDF = useSyntheticPDF
        self.transfer = useSyntheticPDF ? nil : .sender
        #else
        self.useSyntheticPDF = false
        self.transfer = .sender
        #endif
        self.isCurrentAppleSession = isCurrentAppleSession
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var confirmation = false
    @State private var busy = false
    @State private var savingCV = false
    @State private var localPDF: KutanaApplicationPDF?
    @State private var review: KutanaPrivateApplicationTransfer.Review?
    @State private var checkingRecruiter = false
    @State private var canRetryRecruiter = false
    @State private var invitation: KutanaPrivateApplicationTransfer.PendingInvitation?
    @State private var offerReview: SharePreview?
    @State private var message: String?
    @State private var task: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var confirmationUnavailable = false
    @State private var closedForAccount = false
    @State private var pendingCheck: KutanaPrivateApplicationTransfer.Verification?
    @State private var syntheticReady = false

    private var sendFixture: Bool {
        #if targetEnvironment(simulator)
        useSyntheticPDF && ProcessInfo.processInfo.arguments.contains("-kutanaApplicationSendUITest")
        #else
        false
        #endif
    }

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
                    if let localPDF {
                        // Only show the measured page count; not a filename or PDF
                        // content in the app switcher or screen capture.
                        let status = "\(localPDF.pageCount) \(localPDF.pageCount == 1 ? "page" : "pages") · PDF vérifié sur cet iPhone"
                        Label(status, systemImage: "doc.text")
                            .privacySensitive()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(status)
                            .accessibilityIdentifier("kutana-application-local-pdf")
                    }

                    if !closedForAccount && invitation == nil {
                        if !confirmationUnavailable {
                            if localPDF != nil {
                                Button("Remplacer le CV", action: selectFile)
                                    .disabled(busy)
                                    .accessibilityIdentifier("kutana-application-import-cv")
                            }

                            if localPDF != nil && canRetryRecruiter {
                                Button("Revérifier le recruteur", action: retryRecruiter)
                                    .disabled(busy)
                                    .accessibilityIdentifier("kutana-application-retry-recruiter")
                            }
                        }
                        Text("8 Mo et 15 pages maximum. Le fichier n’est pas publié dans l’offre.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if invitation != nil, !closedForAccount {
                    Section("Invitation privée") {
                        Text("Le CV a été enregistré dans un partage privé. KUTANA ne confirme ni l’envoi de l’invitation ni sa réception.")
                        Text("Choisis le canal du recruteur indiqué. Seul son compte iCloud autorisé peut ouvrir l’invitation.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if savingCV { Section { KutanaApplicationSendIndicator(state: .savingCV) } }
                else if busy { Section { ProgressView(checkingRecruiter ? "Vérification du recruteur…" : "Traitement en cours…") } }
                if let message {
                    Section {
                        Text(message).foregroundStyle(.secondary)
                            .accessibilityIdentifier("kutana-application-status")
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let invitation, !closedForAccount {
                    applicationFooter {
                        KutanaPrimaryActionButton("Partager l’invitation privée", symbol: "square.and.arrow.up") {
                            beginSharing(invitation)
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("kutana-application-share")
                    }
                } else if !closedForAccount, localPDF == nil, invitation == nil, !confirmationUnavailable {
                    applicationFooter {
                        KutanaPrimaryActionButton("Choisir un CV", symbol: "doc.badge.plus", action: selectFile)
                            .disabled(busy)
                            .accessibilityIdentifier("kutana-application-import-cv")
                    }
                } else if !closedForAccount, localPDF != nil, invitation == nil, !confirmationUnavailable,
                   review != nil || syntheticReady || busy {
                    applicationFooter {
                        KutanaPrimaryActionButton("Envoyer ma candidature", symbol: "paperplane.fill") {
                            confirmation = true
                        }
                        .disabled(busy || (review == nil && !syntheticReady))
                        .accessibilityIdentifier("kutana-application-confirm")
                    }
                } else if pendingCheck != nil && !closedForAccount {
                    Button("Vérifier l’enregistrement", action: checkSavedCV)
                        .disabled(busy)
                        .accessibilityIdentifier("kutana-application-recheck-save")
                        .padding()
                }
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
            Button("Préparer l’envoi privé") { saveConfirmed() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Après la préparation du CV privé, choisis comment transmettre l’invitation au recruteur.")
        }
        .sheet(item: $offerReview) { item in ActivitySheet(url: item.url) }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in invalidateAccount() }
        .onChange(of: scenePhase) { _, phase in
            if !hasCurrentAppleSession {
                invalidateAccount()
            } else if phase == .active {
                restorePendingVerification()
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
            if !hasCurrentAppleSession { invalidateAccount() } else { restorePendingVerification() }
        }
        .onDisappear { clearAll() }
    }

    @MainActor private var hasCurrentAppleSession: Bool {
        !expectedProfileKey.isEmpty && !closedForAccount && isCurrentAppleSession(expectedProfileKey)
    }

    private func applicationFooter<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.bar)
    }

    @MainActor private func selectFile() {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy else { return }
        #if targetEnvironment(simulator)
        if useSyntheticPDF {
            // Exercise the same bounded file-coordination/PDF validation path
            // without a personal document or a real recipient.
            do {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 144, height: 144))
                try renderer.writePDF(to: url) { context in
                    context.beginPage()
                    context.cgContext.setFillColor(UIColor.black.cgColor)
                    context.cgContext.fill(CGRect(x: 12, y: 12, width: 80, height: 8))
                }
                handleFile(.success([url]), deleteSyntheticFile: true)
            } catch {
                message = Self.documentMessage(error)
            }
            return
        }
        #endif
        importing = true
    }

    @MainActor private func handleFile(_ result: Result<[URL], any Error>) {
        handleFile(result, deleteSyntheticFile: false)
    }

    @MainActor private func handleFile(_ result: Result<[URL], any Error>, deleteSyntheticFile: Bool) {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy, !confirmationUnavailable, invitation == nil else { return }
        let url: URL
        switch result {
        case .failure(let error):
            let cocoa = error as NSError
            if cocoa.domain != NSCocoaErrorDomain || cocoa.code != CocoaError.Code.userCancelled.rawValue {
                message = Self.documentMessage(error)
            }
            return
        case .success(let selected):
            guard selected.count == 1, let file = selected.first else { return }
            url = file
        }
        localPDF = nil
        review = nil
        syntheticReady = false
        canRetryRecruiter = false
        busy = true
        message = nil
        let token = generation
        task = Task { @MainActor in
            defer { if generation == token { busy = false; checkingRecruiter = false; task = nil } }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    defer { if deleteSyntheticFile { try? FileManager.default.removeItem(at: url) } }
                    return try Self.readPDF(url)
                }
                let pdf = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard generation == token, hasCurrentAppleSession else { return }
                localPDF = pdf
                await verifyRecruiter(pdf, token: token)
            } catch is CancellationError {
                // Lifecycle/account cancellation should not leave stale state behind.
            } catch {
                if generation == token && hasCurrentAppleSession {
                    message = Self.documentMessage(error)
                }
            }
        }
    }

    @MainActor private func retryRecruiter() {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy, canRetryRecruiter, let localPDF else { return }
        busy = true
        message = nil
        let token = generation
        task = Task { @MainActor in
            defer { if generation == token { busy = false; checkingRecruiter = false; task = nil } }
            await verifyRecruiter(localPDF, token: token)
        }
    }

    @MainActor private func verifyRecruiter(_ pdf: KutanaApplicationPDF, token: UUID) async {
        checkingRecruiter = true
        do {
            #if targetEnvironment(simulator)
            if useSyntheticPDF {
                if sendFixture { syntheticReady = true; return }
                let fixtureIdentity = CKRecord.ID(recordName: "synthetic-application-account")
                try KutanaPrivateApplicationTransfer.validateAccountAndRecipient(applicant: fixtureIdentity, recruiter: fixtureIdentity)
                return
            }
            #endif
            guard let transfer else { return }
            let approved = try await transfer.review(jobID: jobID, pdf: pdf)
            try Task.checkCancellation()
            guard generation == token, hasCurrentAppleSession, approved.jobID == jobID else { return }
            canRetryRecruiter = false
            review = approved
        } catch {
            guard !Task.isCancelled, generation == token, hasCurrentAppleSession else { return }
            let explanation = Self.recruiterMessage(error)
            message = explanation.text
            canRetryRecruiter = explanation.canRetry
        }
    }

    @MainActor private func saveConfirmed() {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        #if targetEnvironment(simulator)
        if sendFixture && syntheticReady {
            syntheticReady = false
            localPDF = nil
            message = "Simulation : aucun CV n’a été envoyé."
            return
        }
        #endif
        guard !busy, !confirmationUnavailable, let transfer, let review, review.jobID == jobID else { return }
        busy = true
        savingCV = true
        message = nil
        let token = generation
        task = Task { @MainActor in
            defer {
                if generation == token { busy = false; savingCV = false; task = nil }
            }
            do {
                let receipt = try await transfer.prepareInvitation(for: review, confirmed: true)
                try Task.checkCancellation()
                guard generation == token, hasCurrentAppleSession, receipt.jobID == jobID else { return }
                invitation = receipt
                self.review = nil
                localPDF = nil
                // Success only means CloudKit saved the private document. Let the
                // applicant choose the channel; do not claim delivery here.
                if let url = try? await transfer.privateSharingURL(for: receipt),
                   generation == token, hasCurrentAppleSession {
                    offerReview = SharePreview(url: url)
                }
            } catch KutanaPrivateApplicationTransfer.Rejection.saveUnconfirmed {
                guard generation == token, hasCurrentAppleSession else { return }
                // A write might already have succeeded. Check only this exact attempt.
                confirmationUnavailable = true
                pendingCheck = review.verification
                self.review = nil
                localPDF = nil
                message = "iCloud n’a pas confirmé l’enregistrement. Aucun envoi n’a eu lieu. Vérifie l’enregistrement avant de réessayer."
            } catch is CancellationError {
                // Never promote cancellation to a confirmation.
            } catch {
                guard generation == token, hasCurrentAppleSession else { return }
                // The record write had not begun. Keep the same review and PDF
                // for an explicit retry; the attempt identifier is unchanged.
                if (error as? KutanaPrivateApplicationTransfer.Rejection) == .recipientChanged {
                    self.review = nil
                    canRetryRecruiter = true
                    message = "Le recruteur de cette offre a changé. Vérifie-le à nouveau avant d’envoyer ton CV."
                } else {
                    message = "Le partage privé iCloud n’a pas pu être préparé. Ton PDF reste sélectionné ; tu peux réessayer. Aucun CV n’a été envoyé."
                }
            }
        }
    }

    @MainActor private func restorePendingVerification() {
        guard hasCurrentAppleSession, !busy, localPDF == nil, review == nil, invitation == nil, let transfer else { return }
        busy = true
        let token = generation
        task = Task { @MainActor in
            defer { if generation == token { busy = false; task = nil } }
            do {
                let restored = try await transfer.pendingVerification(jobID: jobID)
                guard !Task.isCancelled, generation == token, hasCurrentAppleSession else { return }
                pendingCheck = restored
                confirmationUnavailable = restored != nil
                if restored != nil {
                    message = "Un CV a déjà été préparé pour cette offre. Vérifie son enregistrement avant de continuer."
                }
            } catch {
                guard !Task.isCancelled, generation == token, hasCurrentAppleSession else { return }
                // Failed lookup never clears the on-disk marker or permits another identifier.
                confirmationUnavailable = pendingCheck != nil
                if (error as? KutanaPrivateApplicationTransfer.Rejection) == .recipientChanged {
                    confirmationUnavailable = true
                    message = "Le recruteur a changé. L’ancienne invitation ne sera pas partagée."
                }
            }
        }
    }

    @MainActor private func checkSavedCV() {
        guard hasCurrentAppleSession, !busy, let transfer, let pendingCheck else { return }
        busy = true
        let token = generation
        task = Task { @MainActor in
            defer { if generation == token { busy = false; task = nil } }
            do {
                let receipt = try await transfer.verifyExistingInvitation(pendingCheck)
                guard generation == token, hasCurrentAppleSession else { return }
                self.pendingCheck = nil
                confirmationUnavailable = false
                invitation = receipt
                message = nil
            } catch KutanaPrivateApplicationTransfer.Rejection.attemptNotFound {
                guard generation == token, hasCurrentAppleSession else { return }
                self.pendingCheck = nil
                confirmationUnavailable = false
                message = "Le CV n’est pas encore enregistré. Resélectionne le même PDF pour reprendre cette tentative."
            } catch {
                guard generation == token, hasCurrentAppleSession else { return }
                message = "L’enregistrement reste non confirmé. Aucun envoi n’a eu lieu."
            }
        }
    }

    @MainActor private func beginSharing(_ invitation: KutanaPrivateApplicationTransfer.PendingInvitation) {
        guard hasCurrentAppleSession else { invalidateAccount(); return }
        guard !busy, let transfer, invitation.jobID == jobID else { return }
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
        savingCV = false
        importing = false
        confirmation = false
        checkingRecruiter = false
        syntheticReady = false
        canRetryRecruiter = false
        localPDF = nil
        review = nil
    }

    @MainActor private func clearAll() {
        clearDraft()
        invitation = nil
        pendingCheck = nil
        offerReview = nil
    }

    @MainActor private func invalidateAccount() {
        clearAll()
        closedForAccount = true
        message = "La session a changé. Ferme cette fiche puis reconnecte-toi pour reprendre."
    }

    nonisolated private static func documentMessage(_ error: any Error) -> String {
        switch error {
        case KutanaApplicationPDF.Rejection.tooLarge: "Le PDF dépasse 8 Mo."
        case KutanaApplicationPDF.Rejection.pageLimit: "Le PDF dépasse 15 pages."
        case KutanaApplicationPDF.Rejection.lockedPDF: "Choisis un PDF non protégé."
        case KutanaApplicationPDF.Rejection.empty, KutanaApplicationPDF.Rejection.invalidPDF: "Choisis un PDF lisible."
        default: "Fichiers n’a pas pu ouvrir le PDF. Télécharge-le d’abord sur ton iPhone, puis réessaie."
        }
    }

    nonisolated private static func recruiterMessage(_ error: any Error) -> (text: String, canRetry: Bool) {
        switch error {
        case KutanaPrivateApplicationTransfer.Rejection.pendingDifferentPDF:
            return ("Une tentative existe déjà pour cette offre. Resélectionne le même PDF ou rouvre la fiche pour la vérifier.", false)
        case KutanaPrivateApplicationTransfer.Rejection.priorAttemptRequiresCheck:
            return ("Une tentative existe déjà. Rouvre cette fiche pour vérifier son enregistrement.", false)
        case KutanaPrivateApplicationTransfer.Rejection.ownOffer:
            return ("C’est ton offre : tu ne peux pas y postuler. Aucun CV n’a été envoyé.", false)
        case KutanaPrivateApplicationTransfer.Rejection.accountUnavailable,
             KutanaPrivateApplicationTransfer.Rejection.wrongAccount:
            return ("Vérifie ta connexion à iCloud pour continuer. Aucun CV n’a été envoyé.", true)
        case KutanaCatalogueRecipient.Rejection.invalidTarget:
            return ("Cette offre n’est plus disponible. Aucun CV n’a été envoyé.", false)
        case KutanaCatalogueRecipient.Rejection.creatorUnavailable,
             KutanaPrivateApplicationTransfer.Rejection.invalidAccess:
            return ("Le recruteur n’est pas joignable pour cette offre. Aucun CV n’a été envoyé.", true)
        default:
            if let cloud = error as? CKError {
                switch cloud.code {
                case .unknownItem: return ("Cette offre n’est plus disponible. Aucun CV n’a été envoyé.", false)
                case .notAuthenticated: return ("Connecte-toi à iCloud pour continuer. Aucun CV n’a été envoyé.", true)
                default: break
                }
            }
            return ("Impossible de vérifier le recruteur pour le moment. Aucun CV n’a été envoyé.", true)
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

