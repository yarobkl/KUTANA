#if KUTANA_DIRECT_CHAT_STAGING
import Foundation

/// Recette hors ligne. Cette classe ne reçoit aucun compte, événement ou CV
/// de production et n'a ni réseau ni stockage permanent.
actor KutanaDirectChatStaging {
    enum Failure: Error, Equatable {
        case disabled, unauthenticated, forbidden, unavailable, invalidMessage, conflict, invalidPhone
    }

    struct Session: Hashable, Sendable {
        let token: UUID
        let account: UUID // Bound by the trusted fixture directory, not accepted from a request.
        let expiresAt: Date
    }

    enum SaleState: String, Sendable { case available, unavailable }

    struct Listing: Sendable {
        let id: UUID
        let creator: UUID // Modelled as read-only, verified CloudKit system metadata.
        let title: String
        let status: SaleState
    }

    struct Application: Sendable {
        let id: UUID
        let jobID: UUID
        let jobTitle: String
        let applicant: UUID
        let verifiedRecruiter: UUID
        let verifiedPrivateDocument: UUID
        let receivedAndConfirmed: Bool
    }

    struct Fixture: Sendable {
        let sessions: [Session]
        let listings: [Listing]
        let applications: [Application]
    }

    enum Context: Hashable, Sendable {
        case sale(listing: UUID, buyer: UUID)
        case application(id: UUID)
    }

    enum TimelineKind: Equatable, Sendable {
        case message(String)
        case cvDisplayed
        case recruiterInterested
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let id: UUID
        let actor: UUID
        let kind: TimelineKind
    }

    struct Card: Sendable {
        let publicationID: UUID
        let title: String
        let saleStatus: SaleState?
        let applicationConfirmed: Bool
        let pdfDisplayed: Bool
        let interested: Bool
    }

    struct Snapshot: Sendable {
        let id: UUID
        let card: Card
        let entries: [Entry]
    }

    // Only opaque navigation and generic UI copy go in a push payload;
    // recipient/device resolution and actual delivery are outside this model.
    struct PushHint: Encodable, Equatable, Sendable {
        let activity = "Activité privée KUTANA"
        let threadID: UUID
    }

    struct PDFPaint: Equatable, Sendable {
        let applicationID: UUID
        let documentID: UUID
        let pageIndex: Int
        let renderedVisiblePage: Bool
        let foreground: Bool
    }

    private struct Thread {
        let id: UUID
        let context: Context
        let first: UUID
        let second: UUID
        var entries: [Entry] = []
        var messageIndex: [MessageKey: Entry] = [:]
    }

    private struct MessageKey: Hashable {
        let sender: UUID
        let operation: UUID
    }

    private struct ApplicationState {
        var firstPDFDisplayed = false
        var interested = false
        var sharedPhone: String?
    }

    private let fixture: Fixture?
    private var revoked: Set<UUID> = []
    private var threads: [UUID: Thread] = [:]
    private var byContext: [Context: UUID] = [:]
    private var appState: [UUID: ApplicationState] = [:]
    private var outbox: [UUID: [PushHint]] = [:]

    init(fixture: Fixture? = nil) { self.fixture = fixture }

    func revokeFixtureSession(_ token: UUID) { revoked.insert(token) }

    func openSale(listingID: UUID, token: UUID, now: Date) throws -> UUID {
        let buyer = try authenticatedUser(for: token, now: now)
        guard let listing = fixture?.listings.first(where: { $0.id == listingID }), listing.status == .available else {
            throw Failure.unavailable
        }
        guard buyer != listing.creator else { throw Failure.forbidden }
        return open(.sale(listing: listingID, buyer: buyer), first: buyer, second: listing.creator)
    }

    func openApplication(applicationID: UUID, token: UUID, now: Date) throws -> UUID {
        let user = try authenticatedUser(for: token, now: now)
        let application = try route(applicationID, viewer: user)
        return open(.application(id: application.id), first: application.applicant, second: application.verifiedRecruiter)
    }

    func inbox(token: UUID, now: Date) throws -> [Snapshot] {
        let user = try authenticatedUser(for: token, now: now)
        return try threads.values.filter { $0.first == user || $0.second == user }.map(snapshot)
    }

    func thread(_ id: UUID, token: UUID, now: Date) throws -> Snapshot {
        let user = try authenticatedUser(for: token, now: now)
        return try snapshot(requireThread(id, viewer: user))
    }

    /// The caller's confirmation is a UI gate, not a way to acquire another
    /// identity. Identical retries return the existing receipt and enqueue no push.
    func send(threadID: UUID, token: UUID, operation: UUID, text: String, userConfirmed: Bool, now: Date) throws -> Entry {
        let user = try authenticatedUser(for: token, now: now)
        guard userConfirmed else { throw Failure.forbidden }
        var thread = try requireThread(threadID, viewer: user)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.utf8.count <= 4_096 else { throw Failure.invalidMessage }
        let key = MessageKey(sender: user, operation: operation)
        if let receipt = thread.messageIndex[key] {
            guard receipt.kind == .message(body) else { throw Failure.conflict }
            return receipt
        }
        let entry = Entry(id: UUID(), actor: user, kind: .message(body))
        thread.entries.append(entry)
        thread.messageIndex[key] = entry
        threads[threadID] = thread
        notify(threadID, to: thread.first == user ? thread.second : thread.first)
        return entry
    }

    /// Downloading/loading a document doesn't tell the candidate it was opened.
    @discardableResult
    func downloadedPDF(applicationID: UUID, token: UUID, now: Date) throws -> Bool {
        let user = try authenticatedUser(for: token, now: now)
        _ = try route(applicationID, recruiter: user)
        return false
    }

    @discardableResult
    func firstPDFPaint(_ paint: PDFPaint, token: UUID, now: Date) throws -> Bool {
        let recruiter = try authenticatedUser(for: token, now: now)
        let application = try route(paint.applicationID, recruiter: recruiter)
        guard paint.documentID == application.verifiedPrivateDocument else { throw Failure.forbidden }
        guard paint.pageIndex >= 0, paint.renderedVisiblePage, paint.foreground else { return false }
        let context = Context.application(id: application.id)
        let thread = open(context, first: application.applicant, second: recruiter)
        var state = appState[application.id, default: .init()]
        guard !state.firstPDFDisplayed else { return false }
        state.firstPDFDisplayed = true
        appState[application.id] = state
        append(.cvDisplayed, by: recruiter, to: thread, alert: application.applicant)
        return true
    }

    @discardableResult
    func markInterested(applicationID: UUID, token: UUID, userConfirmed: Bool, now: Date) throws -> Bool {
        let recruiter = try authenticatedUser(for: token, now: now)
        guard userConfirmed else { throw Failure.forbidden }
        let application = try route(applicationID, recruiter: recruiter)
        let thread = open(.application(id: application.id), first: application.applicant, second: recruiter)
        var state = appState[application.id, default: .init()]
        guard !state.interested else { return false }
        state.interested = true // Independent of viewing and never employment.
        appState[application.id] = state
        append(.recruiterInterested, by: recruiter, to: thread, alert: application.applicant)
        return true
    }

    /// No CV access. A candidate separately chooses or withdraws a number
    /// scoped to one application; proposals without explicit consent do nothing.
    func shareOptionalPhone(_ value: String?, applicationID: UUID, token: UUID, expresslyConsented: Bool, now: Date) throws {
        let user = try authenticatedUser(for: token, now: now)
        let application = try route(applicationID, viewer: user)
        guard user == application.applicant, expresslyConsented else { throw Failure.forbidden }
        var state = appState[applicationID, default: .init()]
        if let value {
            let separators: Set<Character> = [" ", "-", "(", ")"]
            let number = String(value.filter { !separators.contains($0) })
            let digits = number.utf8.dropFirst()
            guard number.first == "+", (8...15).contains(digits.count),
                  let first = digits.first, (49...57).contains(first),
                  digits.allSatisfy({ (48...57).contains($0) }) else { throw Failure.invalidPhone }
            state.sharedPhone = number
        } else {
            state.sharedPhone = nil
        }
        appState[applicationID] = state
    }

    /// Build a value for the OS confirmation/phone handoff. This prototype
    /// contains no UIApplication.open and does not execute or queue calls.
    func phoneComposerURL(applicationID: UUID, token: UUID, now: Date) throws -> URL? {
        let user = try authenticatedUser(for: token, now: now)
        _ = try route(applicationID, recruiter: user)
        guard let phone = appState[applicationID]?.sharedPhone else { return nil }
        return URL(string: "tel:" + phone)
    }

    func alertHints(token: UUID, now: Date) throws -> [PushHint] {
        let user = try authenticatedUser(for: token, now: now)
        return outbox[user, default: []]
    }

    private func authenticatedUser(for token: UUID, now: Date) throws -> UUID {
        guard let fixture else { throw Failure.disabled }
        let matched = fixture.sessions.filter { $0.token == token }
        guard matched.count == 1, let session = matched.first, session.expiresAt > now, !revoked.contains(token) else {
            throw Failure.unauthenticated
        }
        return session.account
    }

    private func route(_ id: UUID, viewer: UUID) throws -> Application {
        guard let application = fixture?.applications.first(where: { $0.id == id }),
              application.receivedAndConfirmed, application.applicant != application.verifiedRecruiter else {
            throw Failure.unavailable
        }
        guard viewer == application.applicant || viewer == application.verifiedRecruiter else { throw Failure.forbidden }
        return application
    }

    private func route(_ id: UUID, recruiter: UUID) throws -> Application {
        let application = try route(id, viewer: recruiter)
        guard recruiter == application.verifiedRecruiter else { throw Failure.forbidden }
        return application
    }

    private func open(_ context: Context, first: UUID, second: UUID) -> UUID {
        if let id = byContext[context] { return id }
        let id = UUID()
        byContext[context] = id
        threads[id] = .init(id: id, context: context, first: first, second: second)
        return id
    }

    private func requireThread(_ id: UUID, viewer: UUID) throws -> Thread {
        guard let thread = threads[id], thread.first == viewer || thread.second == viewer else { throw Failure.forbidden }
        return thread
    }

    private func snapshot(_ thread: Thread) throws -> Snapshot {
        let card: Card
        switch thread.context {
        case .sale(let listingID, _):
            guard let listing = fixture?.listings.first(where: { $0.id == listingID }) else { throw Failure.unavailable }
            card = .init(publicationID: listing.id, title: listing.title, saleStatus: listing.status,
                         applicationConfirmed: false, pdfDisplayed: false, interested: false)
        case .application(let id):
            let application = try route(id, viewer: thread.first)
            let state = appState[id, default: .init()]
            card = .init(publicationID: application.jobID, title: application.jobTitle, saleStatus: nil,
                         applicationConfirmed: true, pdfDisplayed: state.firstPDFDisplayed, interested: state.interested)
        }
        return Snapshot(id: thread.id, card: card, entries: thread.entries)
    }

    private func append(_ kind: TimelineKind, by actor: UUID, to threadID: UUID, alert: UUID) {
        guard var thread = threads[threadID] else { return }
        thread.entries.append(.init(id: UUID(), actor: actor, kind: kind))
        threads[threadID] = thread
        notify(threadID, to: alert)
    }

    private func notify(_ threadID: UUID, to user: UUID) {
        outbox[user, default: []].append(.init(threadID: threadID))
    }
}
#endif
