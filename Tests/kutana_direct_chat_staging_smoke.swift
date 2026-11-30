#if KUTANA_DIRECT_CHAT_STAGING
import Foundation

@main
struct KutanaDirectChatStagingSmoke {
    @discardableResult
    private static func rejects(_ expected: KutanaDirectChatStaging.Failure, _ action: () async throws -> Void) async throws -> Bool {
        do { try await action() }
        catch let failure as KutanaDirectChatStaging.Failure {
            precondition(failure == expected, "Unexpected failure: \(failure)")
            return true
        }
        fatalError("Operation unexpectedly succeeded")
    }

    static func main() async throws {
        let clock = Date(timeIntervalSince1970: 100)
        let expires = clock.addingTimeInterval(60)
        let buyer = UUID(), seller = UUID(), outsider = UUID()
        let buyerToken = UUID(), sellerToken = UUID(), outsiderToken = UUID(), expiredToken = UUID()
        let listing = UUID(), job = UUID(), application = UUID(), document = UUID(), unconfirmed = UUID()
        let disabled = KutanaDirectChatStaging()
        try await rejects(.disabled) { _ = try await disabled.openSale(listingID: listing, token: buyerToken, now: clock) }

        let model = KutanaDirectChatStaging(fixture: .init(sessions: [
            .init(token: buyerToken, account: buyer, expiresAt: expires),
            .init(token: sellerToken, account: seller, expiresAt: expires),
            .init(token: outsiderToken, account: outsider, expiresAt: expires),
            .init(token: expiredToken, account: buyer, expiresAt: clock)
        ], listings: [
            .init(id: listing, creator: seller, title: "Lampe fictive", status: .available)
        ], applications: [
            .init(id: application, jobID: job, jobTitle: "Offre fictive", applicant: buyer, verifiedRecruiter: seller,
                  verifiedPrivateDocument: document, receivedAndConfirmed: true),
            .init(id: unconfirmed, jobID: job, jobTitle: "Offre fictive", applicant: buyer, verifiedRecruiter: seller,
                  verifiedPrivateDocument: UUID(), receivedAndConfirmed: false)
        ]))

        try await rejects(.unauthenticated) { _ = try await model.openSale(listingID: listing, token: expiredToken, now: clock) }
        try await rejects(.forbidden) { _ = try await model.openSale(listingID: listing, token: sellerToken, now: clock) }
        let sale = try await model.openSale(listingID: listing, token: buyerToken, now: clock)
        let reopened = try await model.openSale(listingID: listing, token: buyerToken, now: clock)
        precondition(reopened == sale)
        try await rejects(.forbidden) { _ = try await model.thread(sale, token: outsiderToken, now: clock) }
        let empty = try await model.thread(sale, token: sellerToken, now: clock)
        precondition(empty.card.publicationID == listing && empty.card.saleStatus == .available && empty.entries.isEmpty)
        let messageID = UUID()
        try await rejects(.forbidden) {
            _ = try await model.send(threadID: sale, token: buyerToken, operation: messageID, text: "Question fictive", userConfirmed: false, now: clock)
        }
        let alertBeforeSend = try await model.alertHints(token: sellerToken, now: clock)
        precondition(alertBeforeSend.isEmpty)
        let sent = try await model.send(threadID: sale, token: buyerToken, operation: messageID, text: "Question fictive", userConfirmed: true, now: clock)
        let retry = try await model.send(threadID: sale, token: buyerToken, operation: messageID, text: "Question fictive", userConfirmed: true, now: clock)
        precondition(sent == retry)
        try await rejects(.conflict) {
            _ = try await model.send(threadID: sale, token: buyerToken, operation: messageID, text: "Texte changé", userConfirmed: true, now: clock)
        }
        let recipientInbox = try await model.inbox(token: sellerToken, now: clock)
        precondition(recipientInbox.first?.entries == [sent])
        let sellerAlerts = try await model.alertHints(token: sellerToken, now: clock)
        precondition(sellerAlerts.count == 1)
        let pushJSON = String(decoding: try JSONEncoder().encode(sellerAlerts[0]), as: UTF8.self)
        precondition(!pushJSON.contains("Question") && !pushJSON.contains(buyer.uuidString) && !pushJSON.contains(seller.uuidString))
        let response = try await model.send(threadID: sale, token: sellerToken, operation: UUID(),
                                            text: "Réponse fictive", userConfirmed: true, now: clock)
        let buyerInbox = try await model.inbox(token: buyerToken, now: clock)
        precondition(buyerInbox.first?.entries == [sent, response])

        try await rejects(.unavailable) { _ = try await model.openApplication(applicationID: unconfirmed, token: buyerToken, now: clock) }
        try await rejects(.forbidden) { _ = try await model.openApplication(applicationID: application, token: outsiderToken, now: clock) }
        let applicationThread = try await model.openApplication(applicationID: application, token: buyerToken, now: clock)
        let preface = try await model.thread(applicationThread, token: sellerToken, now: clock)
        precondition(preface.card.applicationConfirmed && !preface.card.pdfDisplayed && !preface.card.interested)
        let downloaded = try await model.downloadedPDF(applicationID: application, token: sellerToken, now: clock)
        precondition(!downloaded)
        let offscreen = KutanaDirectChatStaging.PDFPaint(applicationID: application, documentID: document, pageIndex: 0,
                                                        renderedVisiblePage: false, foreground: true)
        let ignored = try await model.firstPDFPaint(offscreen, token: sellerToken, now: clock)
        precondition(!ignored)
        let background = KutanaDirectChatStaging.PDFPaint(applicationID: application, documentID: document, pageIndex: 0,
                                                          renderedVisiblePage: true, foreground: false)
        let ignoredInBackground = try await model.firstPDFPaint(background, token: sellerToken, now: clock)
        precondition(!ignoredInBackground)
        let realPaint = KutanaDirectChatStaging.PDFPaint(applicationID: application, documentID: document, pageIndex: 0,
                                                         renderedVisiblePage: true, foreground: true)
        try await rejects(.forbidden) { _ = try await model.firstPDFPaint(realPaint, token: buyerToken, now: clock) }
        try await rejects(.forbidden) { _ = try await model.firstPDFPaint(realPaint, token: outsiderToken, now: clock) }
        let interested = try await model.markInterested(applicationID: application, token: sellerToken, userConfirmed: true, now: clock)
        let afterInterest = try await model.thread(applicationThread, token: buyerToken, now: clock)
        precondition(interested && afterInterest.card.interested && !afterInterest.card.pdfDisplayed)
        let first = try await model.firstPDFPaint(realPaint, token: sellerToken, now: clock)
        let repeated = try await model.firstPDFPaint(realPaint, token: sellerToken, now: clock)
        let secondInterest = try await model.markInterested(applicationID: application, token: sellerToken, userConfirmed: true, now: clock)
        precondition(first && !repeated && !secondInterest)
        let applicantView = try await model.thread(applicationThread, token: buyerToken, now: clock)
        precondition(applicantView.entries.map(\.kind) == [.recruiterInterested, .cvDisplayed])
        let applicantAlerts = try await model.alertHints(token: buyerToken, now: clock)
        precondition(applicantAlerts.filter { $0.threadID == applicationThread }.count == 2)

        let unset = try await model.phoneComposerURL(applicationID: application, token: sellerToken, now: clock)
        precondition(unset == nil)
        try await rejects(.forbidden) {
            try await model.shareOptionalPhone("+1 (202) 555-0123", applicationID: application, token: buyerToken,
                                               expresslyConsented: false, now: clock)
        }
        try await rejects(.invalidPhone) {
            try await model.shareOptionalPhone("+12025550123;1234", applicationID: application, token: buyerToken,
                                               expresslyConsented: true, now: clock)
        }
        try await model.shareOptionalPhone("+1 (202) 555-0123", applicationID: application, token: buyerToken,
                                           expresslyConsented: true, now: clock)
        let dialValue = try await model.phoneComposerURL(applicationID: application, token: sellerToken, now: clock)
        precondition(dialValue?.absoluteString == "tel:+12025550123") // Never opened.
        try await rejects(.forbidden) { _ = try await model.phoneComposerURL(applicationID: application, token: outsiderToken, now: clock) }
        try await rejects(.forbidden) { _ = try await model.phoneComposerURL(applicationID: application, token: buyerToken, now: clock) }
        try await model.shareOptionalPhone(nil, applicationID: application, token: buyerToken, expresslyConsented: true, now: clock)
        let revokedNumber = try await model.phoneComposerURL(applicationID: application, token: sellerToken, now: clock)
        precondition(revokedNumber == nil)
        await model.revokeFixtureSession(sellerToken)
        try await rejects(.unauthenticated) { _ = try await model.inbox(token: sellerToken, now: clock) }
        print("KUTANA direct staging: A↔B, ACL, idempotency, actual-paint contract, interest, private phone; no network.")
    }
}
#endif
