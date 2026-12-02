#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit
import AuthenticationServices
import CloudKit
import os

/// Development catalogue. No legacy backend, private data or demo records
/// are loaded. Publication and invitations remain disconnected from this UI.
struct KutanaCloudPreview: View {
    @StateObject private var appleSession = KutanaNativeAppleSession()
    @State private var jobs: [JobRecord] = []
    @State private var listings: [ListingRecord] = []
    @State private var status = "Vérification du compte iCloud…"
    @State private var jobLoaded = false
    @State private var marketLoaded = false
    @State private var jobFailureScope: KutanaCloudSearch?
    @State private var marketFailureScope: KutanaCloudSearch?
    @State private var hasVisitedJobs = false
    @State private var hasVisitedMarket = false
    @State private var hasVisitedFavorites = false
    @State private var jobSearch = ""
    @State private var marketSearch = ""
    @State private var showListingComposer = false
    @State private var fixtureSignedIn = false
    @State private var fixtureListingPendingID: UUID?
    @State private var fixtureJobPendingID: UUID?
    #if targetEnvironment(simulator)
    @State private var fixtureReceiptGate = 0
    #endif
    // Marketplace fixture timing is unchanged by the job receipt test gate.
    private static let publicationFixtureDelay: Duration = .seconds(10)
    private enum NativeDetailAction { case job(JobRecord), listing(ListingRecord) }
    #if KUTANA_NATIVE_CANDIDATE
    @StateObject private var threads = KutanaNativeThreadStore()
    @ObservedObject private var shareInbox = KutanaNativeShareInbox.shared
    @State private var privateSheet: NativePrivateSheet?
    @State private var chatDestination: ChatDestination?
    @ObservedObject private var alertActions = KutanaNativeAlertActions.shared
    @ObservedObject private var remotePush = KutanaRemotePush.shared
    @State private var alertFeed: KutanaAlertFeed?
    @State private var alertFeedLoading = false
    @State private var alertFeedFailed = false
    @State private var alertInboxVisible = false
    @State private var alertCandidate: AlertCandidate?
    @State private var pendingAlertPresentation: AlertPresentation?
    private enum AlertPresentation {
        case chat(ChatDestination)
        case candidate(AlertCandidate)
    }
    @State private var notificationRouteInProgress = false
    private struct AlertCandidate: Identifiable {
        let id: UUID
        let title: String
        let person: KutanaAlertDestination.Candidate
        let profile: String
    }
    private struct AlertWake: Equatable {
        let intent: KutanaNativeAlertActions.Intent?
        let profile: String?
        let active: Bool
    }
    private struct ChatDestination: Identifiable {
        let id = UUID()
        let listing: ListingRecord?
        let profile: String
        let session: KutanaDirectChatSession
        var target: UUID? = nil
        var targetTitle: String? = nil
        var draft = ""
    }
    private var chatLatencyFixture: Bool {
        #if targetEnvironment(simulator)
        return catalogue == nil && publishingTest &&
               ProcessInfo.processInfo.arguments.contains("-kutanaChatLatencyFixture")
        #else
        return false
        #endif
    }
    @State private var directChat: KutanaDirectChatSession?
    private struct EngagementKey: Hashable { let id: UUID; let kind: String }
    private struct EngagementLoad: Hashable { let key: EngagementKey; let profile: String? }
    @State private var engagementRows: [EngagementKey: KutanaSupabaseChatTransport.Engagement] = [:]
    @State private var favoriteWrites: Set<EngagementKey> = []
    @State private var favoriteRevisions: [EngagementKey: UUID] = [:]
    @State private var engagementError = false

    @MainActor private func loadEngagement(_ key: EngagementKey, profile: String?, countView: Bool) async {
        guard catalogue != nil, let apiKey = directChatKey,
              let transport = try? KutanaSupabaseChatTransport(publishableKey: apiKey) else { return }
        let revision = favoriteRevisions[key]
        let operation = countView && profile != nil ? "view" : "stats"
        let snapshot: KutanaSupabaseChatTransport.Engagement?
        if let profile, signedIn(as: profile), let session = try? await transport.signInSilently(),
           !Task.isCancelled, signedIn(as: profile) {
            snapshot = try? await transport.engagement(key.id, kind: key.kind, operation: operation, session: session)
        } else {
            snapshot = try? await transport.engagement(key.id, kind: key.kind, operation: "stats")
        }
        guard !Task.isCancelled, profile == appleSession.profileKey, let snapshot else { return }
        let previous = engagementRows[key]
        let useFavorites = revision == favoriteRevisions[key] && !favoriteWrites.contains(key)
        engagementRows[key] = .init(views: max(snapshot.views, previous?.views ?? 0),
                                    favorites: useFavorites ? snapshot.favorites : (previous?.favorites ?? snapshot.favorites),
                                    isFavorite: useFavorites ? snapshot.isFavorite : previous?.isFavorite)
    }

    @MainActor private func updateFavorite(_ key: EngagementKey, desired: Bool, profile: String,
                                           bookmarks: Binding<String>) async {
        guard let apiKey = directChatKey, let transport = try? KutanaSupabaseChatTransport(publishableKey: apiKey),
              signedIn(as: profile), !favoriteWrites.contains(key) else { return }
        favoriteWrites.insert(key)
        favoriteRevisions[key] = UUID()
        defer { favoriteWrites.remove(key) }
        do {
            let session = try await transport.signInSilently()
            guard signedIn(as: profile) else { return }
            let snapshot = try await transport.engagement(key.id, kind: key.kind, operation: "favorite",
                                                          favorite: desired, session: session)
            guard signedIn(as: profile) else { return }
            let views = max(snapshot.views, engagementRows[key]?.views ?? 0)
            engagementRows[key] = .init(views: views, favorites: snapshot.favorites, isFavorite: snapshot.isFavorite)
            setBookmark(id: key.id, active: desired, in: bookmarks)
        } catch {
            if signedIn(as: profile) { engagementError = true }
        }
    }

    private func engagementKey(_ id: UUID, _ action: NativeDetailAction?) -> EngagementKey? {
        switch action {
        case .job?: .init(id: id, kind: "job")
        case .listing?: .init(id: id, kind: "listing")
        case nil: nil
        }
    }

    @Environment(\.scenePhase) private var chatScenePhase
    @State private var jobPublisher: JobPublisher?
    private struct JobPublisher: Identifiable { let id: String }
    private struct ListingSellerKey: Hashable {
        let listing: UUID
        let profile: String
    }
    private enum ListingSellerState {
        case ownListing, verified, unverified(String)
    }
    @State private var sellerChecks: [ListingSellerKey: ListingSellerState] = [:]
    private static let sellerLog = Logger(subsystem: "fr.yaroconsulting.kutana", category: "listing-contact")
    @State private var privateError: String?
    private struct NativePrivateSheet: Identifiable {
        enum Content {
            case application(JobRecord, String)
            case quickApplication(JobRecord, String, Bool)
            case chat(UUID, CKRecord.ID)
            case receivedCV(KutanaNativeShareInbox.Invitation, String)
        }
        let id = UUID()
        let content: Content
    }
    #endif
    @State private var reportSheet: ReportItem?
    @State private var contactSheet: ContactItem?
    private struct ContactItem: Identifiable {
        let id = UUID()
        let target: KutanaContactPolicy.Target
    }
    private struct ReportItem: Identifiable {
        let id = UUID()
        let subject: KutanaModerationReport.Subject
    }
    #if KUTANA_NATIVE_CANDIDATE
    @MainActor private func submitModerationReport(_ draft: KutanaModerationReport.Draft, profile: String) async throws {
        guard signedIn(as: profile), let key = directChatKey else {
            throw KutanaSupabaseChatTransport.Failure.identity
        }
        let route = KutanaPrivateConversationRoute()
        let cloudAccount = try await route.currentAccount()
        let transport = try KutanaSupabaseChatTransport(publishableKey: key)
        let grant = try await transport.signInSilently()
        try Task.checkCancellation()
        guard try await route.currentAccount() == cloudAccount, signedIn(as: profile) else {
            throw KutanaSupabaseChatTransport.Failure.identity
        }
        try await transport.submitModerationReport(draft, session: grant)
        try Task.checkCancellation()
        guard try await route.currentAccount() == cloudAccount, signedIn(as: profile) else {
            throw KutanaSupabaseChatTransport.Failure.identity
        }
    }
    #endif

    @State private var contract: String?
    @State private var category: String?
    @State private var jobPath: [UUID] = []
    @State private var marketPath: [UUID] = []
    @State private var favoriteDetail: FavoriteDestination?
    private enum FavoriteDestination: Hashable {
        case job(JobRecord), listing(ListingRecord)

        private var key: String {
            switch self {
            case .job(let record): "job:" + record.id.uuidString
            case .listing(let record): "listing:" + record.id.uuidString
            }
        }
        static func == (left: Self, right: Self) -> Bool { left.key == right.key }
        func hash(into hasher: inout Hasher) { hasher.combine(key) }
    }
    @AppStorage("kutana.cloud.books.jobs.v1") private var savedJobs = ""
    @AppStorage("kutana.cloud.books.listings.v1") private var savedListings = ""
    @State private var jobCursor: CKQueryOperation.Cursor?
    @State private var marketCursor: CKQueryOperation.Cursor?
    @State private var jobLoading = false
    @State private var jobRevision = UUID()
    @State private var marketRevision = UUID()
    @State private var jobScope: KutanaCloudSearch?
    @State private var marketScope: KutanaCloudSearch?
    @State private var marketLoading = false
    @State private var jobPageError = false
    @State private var marketPageError = false
    @State private var savedJobRows: [JobRecord] = []
    @State private var savedListingRows: [ListingRecord] = []
    @State private var checkedFavoriteJobs: Set<String> = []
    @State private var checkedFavoriteListings: Set<String> = []
    @State private var bookmarkLoadError = false
    @State private var bookmarkLoading = false
    @State private var bookmarkRevision = UUID()
    @State private var tab: Tab
    @State private var tabFeedbackSequence: UInt = 0

    // Only the tab bar's selection binding triggers feedback. Deep links, sign-in
    // redirects, initial launch and repeated taps on the active tab stay silent.
    private var tabBarSelection: Binding<Tab> {
        Binding(get: { tab }, set: { next in
            guard next != tab else { return }
            tab = next
            tabFeedbackSequence &+= 1
        })
    }
    private static let liveCatalogue = KutanaCloudCatalogue()
    private let catalogue: KutanaCloudCatalogue?
    private let identity: KutanaCloudIdentity?
    private enum Tab: Hashable { case jobs, market, messages, favorites, account }

    init() {
        #if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-kutanaVisualQA") {
            catalogue = nil
            identity = nil
            if arguments.contains("-kutanaAccount") {
                _tab = State(initialValue: .account)
            } else if arguments.contains("-kutanaFavorites") {
                _tab = State(initialValue: .favorites)
            } else {
                _tab = State(initialValue: arguments.contains("-kutanaMarket") ? .market : .jobs)
            }
            return
        }
        #endif
        catalogue = Self.liveCatalogue
        identity = KutanaCloudIdentity()
        #if KUTANA_NATIVE_CANDIDATE
        _tab = State(initialValue: .market)
        #else
        _tab = State(initialValue: .jobs)
        #endif
    }

    private var publishingTest: Bool {
        #if targetEnvironment(simulator)
        return catalogue == nil && ProcessInfo.processInfo.arguments.contains("-kutanaPublicationUITest")
        #else
        return false
        #endif
    }

    private var publicationAuthorized: Bool {
        if publishingTest {
            return !ProcessInfo.processInfo.arguments.contains("-kutanaPublicationGuest") || fixtureSignedIn
        }
        return appleSession.state == .signedIn && appleSession.profileKey != nil
    }

    private var publicationAuth: KutanaPublicationAuth {
        if publishingTest {
            return KutanaPublicationAuth(ready: { publicationAuthorized }, complete: { _ in }, simulateLogin: {
                fixtureSignedIn = true
            })
        }
        return KutanaPublicationAuth(ready: { publicationAuthorized }, complete: appleSession.consume, scope: { appleSession.profileKey })
    }

    private var listingPublication: KutanaListingSubmission? {
        if publishingTest { return fixtureListingSubmission }
        #if KUTANA_NATIVE_CANDIDATE
        return KutanaListingSubmission(isTest: false, send: { draft in
            guard publicationAuthorized, let key = appleSession.profileKey else {
                throw KutanaCloudPublication.Rejection.notConfirmed
            }
            try await makeListingSubmission(profileKey: key, isTest: false).send(draft)
        }, check: { id in
            guard publicationAuthorized, let key = appleSession.profileKey else {
                throw KutanaCloudPublication.Rejection.notConfirmed
            }
            return try await makeListingSubmission(profileKey: key, isTest: false).check(id)
        })
        #elseif KUTANA_CLOUD_QA && !targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-kutanaDevelopmentPublication"),
           appleSession.state == .signedIn, let profileKey = appleSession.profileKey {
            return makeListingSubmission(profileKey: profileKey, isTest: true)
        }
        #endif
        return nil
    }

    private var fixtureListingSubmission: KutanaListingSubmission {
        let arguments = ProcessInfo.processInfo.arguments
        let photoIncident = arguments.contains("-kutanaPublicationPhotoIncident")
        let receiptGate = photoIncident && arguments.contains("-kutanaPublicationReceiptGate")
        let rejected = arguments.contains("-kutanaPublicationRejected")
        return KutanaListingSubmission(isTest: true, send: { snapshot in
            guard snapshot.input.p_city == "Brazzaville",
                  snapshot.input.p_description.contains("Moungali") else {
                throw KutanaCloudPublication.Rejection.localPreparationFailed
            }
            guard photoIncident else { return }
            guard snapshot.input.p_title == "TEST", snapshot.input.p_price_xaf == 2500,
                  snapshot.input.p_category == "Électroménager", snapshot.photos.count == 2,
                  snapshot.photos[0].jpeg != snapshot.photos[1].jpeg,
                  snapshot.input.p_description.hasPrefix("Ceci est un tst") else {
                throw KutanaCloudPublication.Rejection.localPreparationFailed
            }
            if receiptGate { try await waitForPublicationFixture(step: 1) }
            else { try await Task.sleep(for: Self.publicationFixtureDelay) }
            if rejected { throw KutanaCloudPublication.Rejection.serverRefused }
            fixtureListingPendingID = snapshot.id
            throw KutanaCloudPublication.Rejection.unexpectedSavedRecord
        }, check: { id in
            if receiptGate { try await waitForPublicationFixture(step: 2) }
            else { try await Task.sleep(for: Self.publicationFixtureDelay) }
            return photoIncident && id == fixtureListingPendingID ? .published : .unresolved
        })
    }

    private func makeListingSubmission(profileKey: String, isTest: Bool) -> KutanaListingSubmission {
        KutanaListingSubmission(isTest: isTest, send: { snapshot in
            guard appleSession.state == .signedIn, appleSession.profileKey == profileKey,
                  !isTest || snapshot.input.p_title.hasPrefix("[QA KUTANA]") else {
                throw KutanaCloudPublication.Rejection.notConfirmed
            }
            let container = CKContainer(identifier: KutanaCloudCatalogue.identifier)
            let review = KutanaCloudPublication.Review(.listing(snapshot.input, photos: snapshot.photos), id: snapshot.id)
            try await KutanaCloudPublication.live(container: container).publish(review, confirmed: true, scope: profileKey)
            Task { @MainActor in await loadListings() }
        }, check: { id in
            guard appleSession.state == .signedIn, appleSession.profileKey == profileKey else {
                throw KutanaCloudPublication.Rejection.notConfirmed
            }
            let container = CKContainer(identifier: KutanaCloudCatalogue.identifier)
            let result = try await KutanaCloudPublication.live(container: container).check(id, kind: .listing, scope: profileKey)
            if result == .published { Task { @MainActor in await loadListings() } }
            return result
        })
    }

    private var jobSearchScope: KutanaCloudSearch { .init(text: jobSearch, filter: contract) }
    private var marketSearchScope: KutanaCloudSearch { .init(text: marketSearch, filter: category) }

    private var jobReadFeedback: KutanaCatalogueReadFeedback {
        .init(hasMatchingSnapshot: jobLoaded && (catalogue == nil || jobScope == jobSearchScope),
              isRefreshing: jobLoading, currentScopeFailed: jobFailureScope == jobSearchScope)
    }

    private var marketReadFeedback: KutanaCatalogueReadFeedback {
        .init(hasMatchingSnapshot: marketLoaded && (catalogue == nil || marketScope == marketSearchScope),
              isRefreshing: marketLoading, currentScopeFailed: marketFailureScope == marketSearchScope)
    }

    private struct CatalogueWake: Equatable {
        let visited: Bool
        let scope: KutanaCloudSearch
    }

    private struct FavoritesWake: Equatable {
        let visited: Bool
        let jobs: String
        let listings: String
    }

    var body: some View {
        TabView(selection: tabBarSelection) {
            jobsTab.tabItem { Label("Emploi", systemImage: "briefcase") }.tag(Tab.jobs)
            marketTab.tabItem { Label("Annonces", systemImage: "tag") }.tag(Tab.market)
            #if KUTANA_NATIVE_CANDIDATE
            messagesTab.tabItem { Label("Messages", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.messages)
            #endif
            favoritesTab.tabItem { Label("Favoris", systemImage: "heart") }.tag(Tab.favorites)
            accountTab.tabItem { Label("Compte", systemImage: "person.crop.circle") }.tag(Tab.account)
        }
        .sensoryFeedback(.selection, trigger: tabFeedbackSequence)
        .tint(KutanaTheme.accent)
        .sheet(item: $reportSheet) { item in
            #if KUTANA_NATIVE_CANDIDATE
            KutanaReportSheet(subject: item.subject, live: catalogue == nil ? nil :
                .init(session: appleSession, submit: submitModerationReport))
            #else
            KutanaReportSheet(subject: item.subject)
            #endif
        }
        .sheet(item: $contactSheet) { item in KutanaContactSheet(target: item.target) }
        // Catalogue work belongs to the stable screen, not an ephemeral tab subtree.
        .task(id: CatalogueWake(visited: hasVisitedJobs, scope: jobSearchScope)) {
            guard hasVisitedJobs, needsLoad(ready: jobLoaded, loaded: jobScope, wanted: jobSearchScope) else { return }
            if jobSearchScope != .init() {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            }
            await loadJobs()
        }
        .task(id: CatalogueWake(visited: hasVisitedMarket, scope: marketSearchScope)) {
            guard hasVisitedMarket, needsLoad(ready: marketLoaded, loaded: marketScope, wanted: marketSearchScope) else { return }
            if marketSearchScope != .init() {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            }
            await loadListings()
        }
        .task(id: FavoritesWake(visited: hasVisitedFavorites, jobs: savedJobs, listings: savedListings)) {
            if hasVisitedFavorites { await reloadBookmarks() }
        }
        .task { await refreshIdentity() }
        .task { if identity != nil { await appleSession.restore() } }
        #if KUTANA_NATIVE_CANDIDATE
        .sheet(item: $privateSheet) { privateSheetView($0) }
        .fullScreenCover(item: $chatDestination, onDismiss: presentNativeAlert) { destination in
            KutanaDirectChatScreen(listing: destination.listing.map { .init(id: $0.id, title: $0.title, city: $0.city) },
                profileKey: destination.profile,
                isCurrentProfile: { chatLatencyFixture || signedIn(as: destination.profile) },
                identity: destination.session, offlineFixture: chatLatencyFixture, showChatProfiles: chatProfilesEnabled,
                notificationThread: destination.target, notificationTitle: destination.targetTitle,
                notificationDraft: destination.draft)
        }
        .sheet(isPresented: $alertInboxVisible, onDismiss: presentNativeAlert) {
            KutanaNativeAlertInbox(events: alertFeed?.events ?? [], loading: alertFeedLoading, failed: alertFeedFailed,
                open: { event in Task { await openNativeAlert(event) } },
                refresh: { await refreshNativeAlerts() })
            .task { await refreshNativeAlerts() }
        }
        .sheet(item: $alertCandidate, onDismiss: presentNativeAlert) { entry in
            NavigationStack {
                List {
                    if nativeAlertsFixture || (chatScenePhase == .active && signedIn(as: entry.profile)) {
                        Section("Offre d’emploi") { Text(entry.title) }
                        Section("Candidature rapide") {
                            Text(entry.person.givenName + " " + entry.person.familyName).font(.headline)
                            Text(entry.person.phone).textSelection(.enabled)
                        }
                        .privacySensitive()
                    } else {
                        ContentUnavailableView("Candidature indisponible", systemImage: "lock")
                    }
                }
                .navigationTitle("Candidature reçue")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { alertCandidate = nil } } }
            }
        }
        .task(id: AlertWake(intent: alertActions.pending, profile: appleSession.profileKey,
                           active: chatScenePhase == .active)) {
            guard chatScenePhase == .active, let intent = alertActions.pending,
                  let profile = appleSession.profileKey, signedIn(as: profile) else { return }
            for attempt in 0..<3 {
                guard !Task.isCancelled, signedIn(as: profile), chatScenePhase == .active else { return }
                if await openNativeAlert(intent.event, draft: intent.draft) {
                    if !Task.isCancelled { alertActions.clear(intent) }
                    return
                }
                if attempt < 2 {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
            if !Task.isCancelled, signedIn(as: profile) {
                privateError = "Ouverture non confirmée. Réessaie depuis les notifications."
            }
        }
        .task(id: chatScenePhase) {
            guard chatScenePhase == .active, nativeAlertsEnabled, let key = directChatKey,
                  let transport = try? KutanaSupabaseChatTransport(publishableKey: key) else { return }
            await remotePush.retryDetach(using: transport)
        }
        .task(id: chatScenePhase == .active ? appleSession.profileKey : nil) {
            guard chatScenePhase == .active, let profile = appleSession.profileKey,
                  signedIn(as: profile), let session = prepareDirectChat() else { return }
            while !Task.isCancelled, signedIn(as: profile), chatScenePhase == .active {
                await session.acknowledgeDelivery(profileKey: profile)
                await refreshNativeAlerts()
                await syncRemotePush()
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
            }
        }
        .onChange(of: remotePush.deviceToken) { _, _ in Task { await syncRemotePush() } }
        .task(id: appleSession.state) {
            if let key = appleSession.profileKey,
               let account = try? await KutanaPrivateConversationRoute().currentAccount(), signedIn(as: key) {
                threads.load(profileKey: key, account: account)
            }
        }
        .alert("Favori non confirmé", isPresented: $engagementError) {
            Button("OK", role: .cancel) {}
        } message: { Text("Réessaie dans un instant.") }
        .onChange(of: appleSession.profileKey) { old, next in
            if old != nil && next != nil && old != next {
                detachRemotePush()
                directChat?.clear(profileKey: old); directChat = nil; chatDestination = nil
            }
            alertFeed = nil; alertCandidate = nil; pendingAlertPresentation = nil; alertFeedFailed = false
            if old != nil { alertActions.clear(); alertInboxVisible = false }
            engagementRows.removeAll()
            favoriteRevisions.removeAll()
        }
        .onChange(of: appleSession.state) { old, new in
            if old == .signedIn && new != .signedIn {
                detachRemotePush()
                directChat?.clear(profileKey: nil); directChat = nil; chatDestination = nil
                shareInbox.clear(); threads.clearDisplay(); privateSheet = nil
                alertFeed = nil; alertCandidate = nil; pendingAlertPresentation = nil; alertActions.clear(); alertInboxVisible = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            detachRemotePush()
            directChat?.clear(profileKey: appleSession.profileKey); directChat = nil; chatDestination = nil
            threads.clearDisplay(); shareInbox.clear(); privateSheet = nil
            alertFeed = nil; alertCandidate = nil; pendingAlertPresentation = nil; alertActions.clear(); alertInboxVisible = false
        }
        .alert("Espace privé", isPresented: Binding(get: { privateError != nil }, set: { if !$0 { privateError = nil } })) {
            Button("Fermer", role: .cancel) { privateError = nil }
        } message: { Text(privateError ?? "") }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            appleSession.signOut()
        }
    }

    #if KUTANA_NATIVE_CANDIDATE
    private var showCatalogueAlertBell: Bool {
        nativeAlertsFixture || (nativeAlertsEnabled && appleSession.profileKey.map { signedIn(as: $0) } == true)
    }

    private var catalogueAlertBell: some View {
        Button { alertInboxVisible = true } label: {
            Image(systemName: "bell")
                .overlay(alignment: .topTrailing) {
                    if let count = alertFeed?.unreadCount, count > 0 {
                        Text(count > 99 ? "99+" : String(count)).font(.caption2.bold())
                            .padding(3).background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white).offset(x: 8, y: -7)
                    }
                }
        }
        .accessibilityLabel("Notifications")
        .accessibilityValue((alertFeed?.unreadCount ?? 0) > 0 ? "\(alertFeed?.unreadCount ?? 0) non lues" : "Aucune non lue")
        .accessibilityIdentifier("kutana-alert-inbox")
    }
    #endif

    private var jobContractFilter: some View {
        let options: [String] = ["CDI", "CDD", "Stage", "Alternance"] + jobs.map { $0.contract_type }
        return filterMenu("Type de contrat", selection: $contract, values: options)
    }

    #if KUTANA_NATIVE_CANDIDATE
    private var jobPublicationSheet: KutanaJobPublisherSheet {
        guard publishingTest else {
            return KutanaJobPublisherSheet(auth: publicationAuth, refresh: { await loadJobs() })
        }
        let delayed = ProcessInfo.processInfo.arguments.contains("-kutanaPublicationDelayed")
        return KutanaJobPublisherSheet(auth: publicationAuth, refresh: {}, send: { review, _ in
            try verifyJobFixture(review)
            if delayed {
                try await waitForPublicationFixture(step: 1)
                fixtureJobPendingID = review.id
                throw KutanaCloudPublication.Rejection.unexpectedSavedRecord
            }
        }, check: { id, _ in
            if delayed { try await waitForPublicationFixture(step: 2) }
            return delayed && id == fixtureJobPendingID ? .published : .unresolved
        })
    }

    // Simulator automation releases each mock response only after it has seen
    // the corresponding progress state. This never runs for real publications.
    @MainActor private func waitForPublicationFixture(step: Int) async throws {
        #if targetEnvironment(simulator)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(90))
        while fixtureReceiptGate < step && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        if fixtureReceiptGate >= step { return }
        #endif
        throw CocoaError(.fileReadUnknown)
    }

    private func verifyJobFixture(_ review: KutanaCloudPublication.Review) throws {
        guard case .job(let input) = review.draft, input.p_city == "Brazzaville",
              input.p_description.contains("Moungali"),
              input.p_description.contains("une semaine sur deux") else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
    #endif

    private var jobsTab: some View {
        NavigationStack(path: $jobPath) {
            List {
                if jobSearch.isEmpty {
                    catalogueControls(items: ["CDI", "CDD", "Stage", "Alternance"], selection: $contract,
                                      subtitle: "Offres au Congo", market: false)
                }
                #if !KUTANA_NATIVE_CANDIDATE
                Section { catalogueFilterRow("Type de contrat", control: jobContractFilter) }
                #endif
                let visible = jobs.filter {
                    $0.contract_type == (contract ?? $0.contract_type)
                        && KutanaCatalogueResults.matches(jobSearch, values: [$0.title, $0.company, $0.city, $0.contract_type])
                }
                let feedback = jobReadFeedback
                if (feedback == .ready || feedback == .stale) && !visible.isEmpty {
                    Section("Offres récentes") {
                        ForEach(visible) { job in
                            HStack(spacing: 6) {
                                NavigationLink(value: job.id) {
                                    jobCard(job)
                                }
                                .accessibilityIdentifier("kutana-job-\(job.id.uuidString)")
                                bookmarkControl(id: job.id, bookmarks: $savedJobs, title: job.title, kind: "job")
                            }
                        }
                    }
                } else {
                    catalogueStatus(feedback, hasMore: jobCursor != nil && jobScope == jobSearchScope, filtered: !jobSearch.isEmpty || contract != nil,
                                    emptyTitle: "Aucune offre pour le moment", icon: "briefcase",
                                    retry: { await loadJobs() })
                }
                if feedback == .stale && !visible.isEmpty {
                    staleCatalogue { await loadJobs() }
                }
                if jobCursor != nil && jobScope == jobSearchScope {
                    moreResults(isLoading: jobLoading, hasError: jobPageError) {
                        await loadJobs(more: true)
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let job = jobs.first(where: { $0.id == id }) {
                    detail(title: job.title, subtitle: job.company,
                           label: job.contract_type, city: job.city,
                           description: job.description, heading: "L’offre",
                           symbol: "briefcase.fill", id: id, bookmarks: $savedJobs, contact: fixtureContact(job: job), nativeAction: .job(job))
                } else {
                    ContentUnavailableView("Offre indisponible", systemImage: "briefcase")
                }
            }
            .navigationTitle("Emploi")
            #if KUTANA_NATIVE_CANDIDATE
            .toolbar(jobPath.isEmpty ? .hidden : .visible, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                KutanaCatalogueHeader(title: "Emploi", prompt: "Métier, entreprise ou ville",
                                      identifier: "jobs", query: $jobSearch) {
                    KutanaCatalogueActionRail(showsBell: showCatalogueAlertBell) {
                        jobContractFilter
                    } bell: {
                        catalogueAlertBell
                    } publish: {
                        Button {
                            jobPublisher = .init(id: UUID().uuidString)
                        } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Publier une offre")
                        .accessibilityIdentifier("kutana-open-job-publisher")
                    }
                }
            }
            #else
            .searchable(text: $jobSearch, prompt: "Métier, entreprise ou ville")
            #endif
            #if KUTANA_NATIVE_CANDIDATE
            .sheet(item: $jobPublisher) { _ in
                jobPublicationSheet
                #if targetEnvironment(simulator)
                    .overlay(alignment: .topTrailing) {
                        if publishingTest, ProcessInfo.processInfo.arguments.contains("-kutanaPublicationDelayed"),
                           fixtureReceiptGate < 2 {
                            Button("Réponse simulée") { fixtureReceiptGate += 1 }
                                .buttonStyle(.bordered)
                                .padding(.trailing, 8)
                                .padding(.top, 4)
                                .accessibilityIdentifier("kutana-qa-release-publication")
                        }
                    }
                #endif
            }
            #endif
            .refreshable { await loadJobs() }
            .onAppear { hasVisitedJobs = true }
        }
    }

    private var marketTab: some View {
        NavigationStack(path: $marketPath) {
            List {
                if marketSearch.isEmpty {
                    catalogueControls(items: ListingCategories.all, selection: $category,
                                      subtitle: "Acheter et vendre au Congo", market: true)
                }
                #if !KUTANA_NATIVE_CANDIDATE
                Section {
                    catalogueFilterRow("Catégorie", control: filterMenu("Catégorie", selection: $category,
                                       values: ListingCategories.all + listings.map(\.category)))
                }
                #endif
                let now = Date.now
                let visible = listings.filter {
                    ($0.expires_at.map { $0 > now } ?? (catalogue == nil)) &&
                    $0.category == (category ?? $0.category)
                        && KutanaCatalogueResults.matches(marketSearch, values: [$0.title, $0.category, $0.city])
                }
                let feedback = marketReadFeedback
                if (feedback == .ready || feedback == .stale) && !visible.isEmpty {
                    Section("Annonces récentes") {
                        ForEach(visible) { item in
                            HStack(spacing: 6) {
                                NavigationLink(value: item.id) {
                                    listingCard(item)
                                }
                                .accessibilityIdentifier("kutana-market-listing-\(item.id.uuidString)")
                                bookmarkControl(id: item.id, bookmarks: $savedListings, title: item.title, kind: "listing")
                            }
                        }
                    }
                } else {
                    catalogueStatus(feedback, hasMore: marketCursor != nil && marketScope == marketSearchScope, filtered: !marketSearch.isEmpty || category != nil,
                                    emptyTitle: "Aucune annonce pour le moment", icon: "tag",
                                    retry: { await loadListings() })
                }
                if feedback == .stale && !visible.isEmpty {
                    staleCatalogue { await loadListings() }
                }
                if marketCursor != nil && marketScope == marketSearchScope {
                    moreResults(isLoading: marketLoading, hasError: marketPageError) {
                        await loadListings(more: true)
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let item = listings.first(where: { $0.id == id }) {
                    detail(title: item.title, subtitle: price(item.price_xaf),
                           label: ListingCategories.title(item.category), city: item.city,
                           description: item.description, heading: "Description",
                           symbol: categorySymbol(item.category), id: id, bookmarks: $savedListings,
                           hasPhotos: item.photo_count.map { $0 > 0 } == true, contact: fixtureContact(listing: item), nativeAction: .listing(item))
                } else {
                    ContentUnavailableView("Annonce indisponible", systemImage: "tag")
                }
            }
            .navigationTitle("Annonces")
            #if KUTANA_NATIVE_CANDIDATE
            .toolbar(marketPath.isEmpty ? .hidden : .visible, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                KutanaCatalogueHeader(title: "Annonces", prompt: "Objet, catégorie ou ville",
                                      identifier: "market", query: $marketSearch) {
                    KutanaCatalogueActionRail(showsBell: showCatalogueAlertBell) {
                        filterMenu("Catégorie", selection: $category, values: ListingCategories.all + listings.map(\.category))
                    } bell: {
                        catalogueAlertBell
                    } publish: {
                        Button { showListingComposer = true } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Déposer une annonce")
                        .accessibilityIdentifier("kutana-create-listing")
                    }
                }
            }
            #else
            .searchable(text: $marketSearch, prompt: "Objet, catégorie ou ville")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showListingComposer = true } label: { Label("Déposer une annonce", systemImage: "plus") }
                        .accessibilityIdentifier("kutana-create-listing")
                }
            }
            #endif
            .sheet(isPresented: $showListingComposer) {
                #if KUTANA_NATIVE_CANDIDATE
                KutanaListingComposer(submission: listingPublication, auth: publicationAuth)
                #if targetEnvironment(simulator)
                    .overlay(alignment: .topTrailing) {
                        if publishingTest, ProcessInfo.processInfo.arguments.contains("-kutanaPublicationReceiptGate"), fixtureReceiptGate < 2 {
                            Button("Réponse simulée") { fixtureReceiptGate += 1 }
                                .buttonStyle(.bordered)
                                .padding(.trailing, 8)
                                .padding(.top, 4)
                                .accessibilityIdentifier("kutana-qa-release-listing-publication")
                        }
                    }
                #endif
                #else
                KutanaListingComposer(submission: listingPublication)
                #endif
            }
            .refreshable { await loadListings() }
            .onAppear { hasVisitedMarket = true }
        }
    }

    #if KUTANA_NATIVE_CANDIDATE
    private var messagesTab: some View {
        Group {
            if let key = appleSession.profileKey, signedIn(as: key) {
                if directChatEnabled, let identity = directChat {
                    KutanaDirectChatScreen(listing: nil, profileKey: key,
                        isCurrentProfile: { signedIn(as: key) }, identity: identity,
                        showChatProfiles: chatProfilesEnabled, embeddedInTab: true,
                        legacyThreadIDs: threads.threads.map(\.id),
                        openLegacyThread: { id in Task { await openPrivateInbox(threadID: id) } })
                    .id(key)
                } else {
                    NavigationStack {
                        Group {
                            if !directChatEnabled {
                                if threads.threads.isEmpty {
                                    ContentUnavailableView("Aucune conversation", systemImage: "bubble.left")
                                } else {
                                    List(threads.threads) { thread in
                                        Button("Conversation privée") {
                                            Task { await openPrivateInbox(threadID: thread.id) }
                                        }
                                    }
                                }
                            } else {
                                ProgressView("Ouverture des messages…")
                                    .task { _ = prepareDirectChat() }
                            }
                        }
                        .navigationTitle("Messages")
                    }
                }
            } else {
                NavigationStack {
                    VStack(spacing: 18) {
                        ContentUnavailableView("Tes conversations ici", systemImage: "bubble.left.and.bubble.right",
                            description: Text("Connecte-toi avec Apple pour retrouver tes messages privés."))
                        SignInWithAppleButton(.signIn, onRequest: { _ in }, onCompletion: appleSession.consume)
                            .frame(maxWidth: 300).frame(height: 44)
                    }
                    .padding()
                    .navigationTitle("Messages")
                }
            }
        }
        .accessibilityIdentifier("kutana-messages-tab-content")
    }
    #endif

    private var accountTab: some View {
        NavigationStack {
            List {
                #if targetEnvironment(simulator)
                if identity == nil,
                   let token = ProcessInfo.processInfo.environment["KUTANA_PROFILE_UI_TEST"],
                   let id = UUID(uuidString: token) {
                    Section {
                        KutanaProfileRow(profileKey: KutanaLocalAvatar.key(for: id.uuidString), store: {
                            let sample = try KutanaLocalAvatar.system()
                            return KutanaLocalAvatar(directory: sample.directory
                                .appendingPathComponent("SimulatorUITest", isDirectory: true))
                        }) { true }
                    }
                }
                #endif
                Section {
                    switch appleSession.state {
                    case .signedIn:
                        if let key = appleSession.profileKey {
                            KutanaProfileRow(profileKey: key) {
                                appleSession.state == .signedIn && appleSession.profileKey == key
                            }
                            .id(key)
                        }
                        #if KUTANA_NATIVE_CANDIDATE
                        if chatProfilesEnabled, let key = appleSession.profileKey, let apiKey = directChatKey,
                           let transport = try? KutanaSupabaseChatTransport(publishableKey: apiKey) {
                            NavigationLink {
                                KutanaChatProfileEditor(transport: transport, isCurrent: { signedIn(as: key) })
                            } label: { Label("Mon profil dans les discussions", systemImage: "person.crop.circle") }
                        }
                        #endif
                        Button("Déconnexion", role: .destructive) {
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            appleSession.signOut()
                        }
                        .accessibilityIdentifier("kutana-apple-sign-out")
                    case .signedOut, .temporarilyUnavailable:
                        SignInWithAppleButton(.signIn, onRequest: { _ in }, onCompletion: appleSession.consume)
                            .frame(height: 44)
                        if appleSession.state == .temporarilyUnavailable {
                            Text("Connexion Apple temporairement indisponible.").font(.footnote)
                        }
                    }
                } footer: {
                    Text("Les offres et les annonces peuvent être consultées sans connexion.")
                }
                Section("iCloud") { Text(status).foregroundStyle(.secondary) }
                #if KUTANA_NATIVE_CANDIDATE
                Section {
                    NavigationLink { myPublications(profile: myPublicationsProfile) } label: {
                        Label("Mes publications", systemImage: "square.stack")
                    }
                    .accessibilityIdentifier("kutana-my-publications")
                }
                let receivedApplications = shareInbox.invitations.filter(\.isApplication)
                if appleSession.state == .signedIn, !receivedApplications.isEmpty {
                    Section("Candidatures reçues") {
                        ForEach(receivedApplications) { invitation in
                            Button("Ouvrir une candidature reçue") {
                                Task { await openPrivateInbox(invitation) }
                            }
                        }
                    }
                }
                #endif

                Section {
                    Button { reportSheet = .init(subject: .appProblem) } label: {
                        Label("Aide", systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("kutana-account-help")
                    NavigationLink {
                        ScrollView {
                            KutanaWelcomeGuide().padding()
                                .frame(maxWidth: 540, alignment: .leading)
                        }
                        .navigationTitle("Guide KUTANA")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Guide KUTANA", systemImage: "book")
                    }
                    .accessibilityIdentifier("kutana-welcome-open-guide")
                }
            }
            .navigationTitle("Compte")
            .refreshable { await refreshIdentity() }
        }
        .id(appleSession.state == .signedIn ? appleSession.profileKey : nil)
    }

    #if KUTANA_NATIVE_CANDIDATE
    private var myPublicationsTest: Bool {
        #if targetEnvironment(simulator)
        return catalogue == nil && publishingTest &&
            ProcessInfo.processInfo.arguments.contains("-kutanaMyPublicationsUITest")
        #else
        return false
        #endif
    }

    private var myPublicationsProfile: String? {
        if myPublicationsTest { return "synthetic-publications-profile" }
        return appleSession.state == .signedIn ? appleSession.profileKey : nil
    }

    private func myPublicationsFixture() -> (jobs: [JobRecord], listings: [ListingRecord]) {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-kutanaMyPublicationsEmptyUITest") { return ([], []) }
        return (Array(KutanaCatalogueFixtures.jobs.prefix(1)), Array(KutanaCatalogueFixtures.listings.prefix(1)))
        #else
        return ([], [])
        #endif
    }

    private func myPublications(profile: String?) -> some View {
        let fixture: KutanaMyPublications.Fixture?
        if myPublicationsTest {
            let records = myPublicationsFixture()
            fixture = .init(jobs: records.jobs, listings: records.listings)
        } else {
            fixture = nil
        }
        return KutanaMyPublications(catalogue: catalogue,
                                    isCurrentSession: { profile != nil && myPublicationsProfile == profile },
                                    fixture: fixture,
                                    jobDetail: { job, owner in AnyView(myJobDetail(job, owner: owner, profile: profile)) },
                                    listingDetail: { listing, owner in AnyView(myListingDetail(listing, owner: owner, profile: profile)) })
    }

    private func myJobDetail(_ job: JobRecord, owner: CKRecord.ID, profile: String?) -> some View {
        detail(title: job.title, subtitle: job.company, label: job.contract_type, city: job.city,
               description: job.description, heading: "L’offre", symbol: "briefcase.fill",
               id: job.id, bookmarks: $savedJobs, nativeAction: .job(job), ownerScope: profile.map { (owner, $0) })
    }

    private func myListingDetail(_ listing: ListingRecord, owner: CKRecord.ID, profile: String?) -> some View {
        detail(title: listing.title, subtitle: price(listing.price_xaf), label: ListingCategories.title(listing.category),
               city: listing.city, description: listing.description, heading: "Description",
               symbol: categorySymbol(listing.category), id: listing.id, bookmarks: $savedListings,
               hasPhotos: (listing.photo_count ?? 0) > 0, nativeAction: .listing(listing), ownerScope: profile.map { (owner, $0) })
    }
    #endif

    private var favoriteJobs: [JobRecord] {
        let saved = bookmarkIDs(savedJobs)
        return KutanaCatalogueResults.merge(savedJobRows, with: jobs.filter {
            !checkedFavoriteJobs.contains($0.id.uuidString)
        }).filter { saved.contains($0.id.uuidString) }
    }

    private var favoriteListings: [ListingRecord] {
        let saved = bookmarkIDs(savedListings)
        let now = Date.now
        return KutanaCatalogueResults.merge(savedListingRows, with: listings.filter {
            !checkedFavoriteListings.contains($0.id.uuidString)
        }).filter { saved.contains($0.id.uuidString) && ($0.expires_at.map { $0 > now } ?? (catalogue == nil)) }
    }

    private var favoritesTab: some View {
        NavigationStack {
            List {
                let jobs = favoriteJobs, listings = favoriteListings
                let savedCount = bookmarkIDs(savedJobs).count + bookmarkIDs(savedListings).count
                if savedCount == 0 {
                    ContentUnavailableView("Aucun favori enregistré", systemImage: "heart",
                                           description: Text("Touche le cœur d’une annonce ou d’une offre pour la retrouver ici."))
                }
                if !listings.isEmpty {
                    Section("Annonces") {
                        ForEach(listings) { listing in
                            favoriteCard(id: listing.id, destination: .listing(listing),
                                         summary: "\(listing.title), \(price(listing.price_xaf)), \(listing.city), \(ListingCategories.title(listing.category))") {
                                listingCard(listing)
                            }
                        }
                    }
                }
                if !jobs.isEmpty {
                    Section("Offres d’emploi") {
                        ForEach(jobs) { job in
                            favoriteCard(id: job.id, destination: .job(job),
                                         summary: "\(job.title), \(job.company), \(job.city), \(job.contract_type)") {
                                jobCard(job)
                            }
                        }
                    }
                }
                favoriteAvailability(missing: savedCount - jobs.count - listings.count, total: savedCount)
            }
            .navigationTitle("Favoris")
            .navigationDestination(item: $favoriteDetail, destination: favoriteDestination)
            .refreshable { await reloadBookmarks() }
            .onAppear { hasVisitedFavorites = true }
        }
    }

    @ViewBuilder private func favoriteAvailability(missing: Int, total: Int) -> some View {
        if bookmarkLoadError {
            Label("Impossible de rafraîchir les favoris pour le moment.", systemImage: "arrow.clockwise")
                .font(.footnote).foregroundStyle(.secondary)
        } else if missing > 0 {
            let checked = checkedFavoriteJobs.isSuperset(of: bookmarkIDs(savedJobs))
                && checkedFavoriteListings.isSuperset(of: bookmarkIDs(savedListings))
            if bookmarkLoading || !checked {
                ProgressView("Chargement des favoris…")
            } else {
                Label(missing == total ? "Aucun de tes favoris n’est disponible pour le moment."
                                       : "Certains favoris ne sont plus disponibles.", systemImage: "heart.slash")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("kutana-favorite-unavailable")
            }
        }
    }

    private func favoriteCard<Card: View>(id: UUID, destination: FavoriteDestination, summary: String,
                                          @ViewBuilder card: () -> Card) -> some View {
        Button { favoriteDetail = destination } label: {
            HStack(spacing: 10) {
                card()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("kutana-favorite-item-\(id.uuidString)")
    }

    @ViewBuilder private func favoriteDestination(_ destination: FavoriteDestination) -> some View {
        switch destination {
        case .job(let job):
            detail(title: job.title, subtitle: job.company, label: job.contract_type, city: job.city,
                   description: job.description, heading: "L’offre", symbol: "briefcase.fill",
                   id: job.id, bookmarks: $savedJobs, contact: fixtureContact(job: job), nativeAction: .job(job))
        case .listing(let listing):
            detail(title: listing.title, subtitle: price(listing.price_xaf), label: ListingCategories.title(listing.category),
                   city: listing.city, description: listing.description, heading: "Description",
                   symbol: categorySymbol(listing.category), id: listing.id, bookmarks: $savedListings,
                   hasPhotos: (listing.photo_count ?? 0) > 0, contact: fixtureContact(listing: listing), nativeAction: .listing(listing))
        }
    }

    private func jobCard(_ job: JobRecord) -> some View {
        row(title: job.title, subtitle: job.company, city: job.city, label: job.contract_type, icon: "briefcase")
    }

    private func listingCard(_ listing: ListingRecord) -> some View {
        row(title: listing.title, subtitle: price(listing.price_xaf), city: listing.city,
            label: ListingCategories.title(listing.category), icon: categorySymbol(listing.category),
            isMarket: true, coverID: (listing.photo_count ?? 0) > 0 ? listing.id : nil)
    }

    private func bookmarkControl(id: UUID, bookmarks: Binding<String>, title: String, kind: String) -> some View {
        let active = isBookmarked(id: id, kind: kind, in: bookmarks)
        return Button { toggleBookmark(id: id, kind: kind, in: bookmarks) } label: {
            Image(systemName: active ? "heart.fill" : "heart")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.selection, trigger: active)
        .accessibilityLabel(active ? "Retirer \(title) des favoris" : "Enregistrer \(title) en favori")
        .accessibilityIdentifier("kutana-quick-favorite-\(id.uuidString)")
    }

    private func isBookmarked(id: UUID, kind: String, in bookmarks: Binding<String>) -> Bool {
        #if KUTANA_NATIVE_CANDIDATE
        if let active = engagementRows[.init(id: id, kind: kind)]?.isFavorite { return active }
        #endif
        return bookmarkIDs(bookmarks.wrappedValue).contains(id.uuidString)
    }

    private func toggleBookmark(id: UUID, kind: String, in bookmarks: Binding<String>) {
        let desired = !isBookmarked(id: id, kind: kind, in: bookmarks)
        #if KUTANA_NATIVE_CANDIDATE
        if catalogue != nil, directChatKey != nil, let profile = appleSession.profileKey, signedIn(as: profile) {
            let key = EngagementKey(id: id, kind: kind)
            Task { await updateFavorite(key, desired: desired, profile: profile, bookmarks: bookmarks) }
            return
        }
        #endif
        setBookmark(id: id, active: desired, in: bookmarks)
    }

    private func setBookmark(id: UUID, active: Bool, in bookmarks: Binding<String>) {
        let key = id.uuidString
        var current = bookmarkIDs(bookmarks.wrappedValue)
        if active { current.insert(key) } else { current.remove(key) }
        bookmarks.wrappedValue = current.sorted().joined(separator: ",")
    }

    private func catalogueControls(items: [String], selection: Binding<String?>,
                                   subtitle: String, market: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("K")
                    .font(.caption.weight(.black))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(KutanaTheme.copperGradient, in: RoundedRectangle(cornerRadius: 5))
                    .accessibilityHidden(true)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(items, id: \.self) { value in
                        let selected = selection.wrappedValue == value
                        Button {
                            selection.wrappedValue = selected ? nil : value
                        } label: {
                            if market {
                                Label(ListingCategories.title(value), systemImage: categorySymbol(value)).fixedSize()
                            } else {
                                Text(value).fixedSize()
                            }
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(selected ? Color.accentColor : Color.primary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("kutana-filter-\(value)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier(market ? "kutana-market-category-strip" : "kutana-job-category-strip")
        }
        .padding(.vertical, 7)
        .listRowBackground(Color.clear)
        .listRowInsets(.init(top: 6, leading: 0, bottom: 4, trailing: 0))
    }

    private func categorySymbol(_ category: String) -> String {
        switch category {
        case "Véhicules": "car.side"
        case "Meubles": "chair"
        case "Informatique": "laptopcomputer"
        case "Mode": "tshirt"
        case "Électroménager": "refrigerator"
        case "Téléphones": "iphone"
        case "TV, audio et photo": "tv"
        case "Maison": "house"
        case "Bricolage et jardin": "hammer"
        case "Sport et loisirs": "figure.run"
        case "Livres et fournitures scolaires": "book"
        case "Jeux et consoles": "gamecontroller"
        case "Bébé et enfants": "teddybear"
        case "Beauté et soins": "sparkles"
        case "Matériel professionnel": "briefcase"
        case "Pièces et accessoires auto": "wrench.and.screwdriver"
        case "Accessoires pour animaux": "pawprint"
        case "Autres": "ellipsis.circle"
        default: "tag"
        }
    }

    private func row(title: String, subtitle: String, city: String, label: String,
                     icon: String, isMarket: Bool = false, coverID: UUID? = nil) -> some View {
        HStack(alignment: .center, spacing: 13) {
            KutanaListingCover(catalogue: catalogue, id: coverID, icon: icon, market: isMarket)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(subtitle).font(isMarket ? .subheadline.weight(.semibold) : .subheadline)
                Text("\(city) · \(label)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    // No synthetic users or application proofs in device/Release builds.
    #if KUTANA_NATIVE_CANDIDATE
    private func sellerKey(for action: NativeDetailAction?) -> ListingSellerKey? {
        guard catalogue != nil, appleSession.state == .signedIn, let profile = appleSession.profileKey,
              case .listing(let listing)? = action else { return nil }
        return .init(listing: listing.id, profile: profile)
    }

    @MainActor private func sellerContext(_ key: ListingSellerKey) async throws -> (account: CKRecord.ID, creator: CKRecord.ID) {
        guard let catalogue, signedIn(as: key.profile) else { throw KutanaPrivateConversationRoute.Rejection.wrongAccount }
        let router = KutanaPrivateConversationRoute()
        let account = try await router.currentAccount()
        let creator = try await catalogue.verifiedContactRecipient(id: key.listing, subject: .listing)
        let current = try await router.currentAccount()
        try Task.checkCancellation()
        guard signedIn(as: key.profile), account == current else { throw KutanaPrivateConversationRoute.Rejection.wrongAccount }
        return (account, creator)
    }

    @MainActor private func verifyListingSeller(_ key: ListingSellerKey) async {
        sellerChecks[key] = nil
        do {
            let context = try await sellerContext(key)
            sellerChecks[key] = KutanaCatalogueRecipient.isCurrentAccount(context.creator, account: context.account)
                ? .ownListing : .verified
        } catch {
            guard !Task.isCancelled, signedIn(as: key.profile) else { return }
            sellerChecks[key] = .unverified(sellerIssue(error))
        }
    }

    private func sellerIssue(_ error: Error) -> String {
        if let rejection = error as? KutanaCatalogueRecipient.Rejection {
            switch rejection {
            case .invalidTarget:
                Self.sellerLog.notice("CloudKit listing no longer eligible for contact")
                return "Cette annonce n’est plus disponible."
            case .creatorUnavailable:
                Self.sellerLog.notice("CloudKit listing creator metadata unavailable")
                return "Le vendeur n’est pas joignable pour cette annonce."
            }
        }
        if let account = error as? KutanaPrivateConversationRoute.Rejection {
            switch account {
            case .unavailable, .wrongAccount:
                Self.sellerLog.notice("iCloud account unavailable or changed during seller verification")
                return "Connecte-toi au bon compte iCloud pour contacter le vendeur."
            default: break
            }
        }
        if let cloud = error as? CKError {
            Self.sellerLog.notice("CloudKit listing contact code: \(cloud.code.rawValue, privacy: .public)")
            if cloud.code == .unknownItem { return "Cette annonce n’est plus disponible." }
        } else {
            Self.sellerLog.notice("iCloud listing contact failed without a CloudKit error code")
        }
        return "Impossible de vérifier le vendeur pour le moment."
    }

    @ViewBuilder private func listingSellerContact(_ listing: ListingRecord) -> some View {
        let action = NativeDetailAction.listing(listing)
        if chatLatencyFixture {
            listingContactButton(action)
        } else if directChatEnabled, let key = sellerKey(for: action) {
            if case .some(.ownListing) = sellerChecks[key] {
                ownListingNotice
            } else {
                listingContactButton(action)
            }
        } else if let key = sellerKey(for: action) {
            switch sellerChecks[key] {
            case nil:
                ProgressView("Vérification du vendeur…")
            case .some(.ownListing):
                ownListingNotice
            case .some(.verified):
                listingContactButton(action)
            case .some(.unverified(let message)):
                Text(message).foregroundStyle(.secondary)
                Button("Revérifier le vendeur") { Task { await verifyListingSeller(key) } }
            }
        } else if fixtureOwnListing(listing) {
            ownListingNotice
        } else {
            listingContactButton(action)
        }
    }

    private var ownListingNotice: some View {
        Label("C’est ton annonce", systemImage: "person.crop.circle.badge.checkmark")
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("kutana-own-listing")
    }

    private func fixtureOwnListing(_ listing: ListingRecord) -> Bool {
        #if targetEnvironment(simulator)
        return catalogue == nil && publishingTest && ProcessInfo.processInfo.arguments.contains("-kutanaOwnListingFixture")
            && listing.id == KutanaCatalogueFixtures.listings.first?.id
        #else
        return false
        #endif
    }

    private func listingContactButton(_ action: NativeDetailAction) -> some View {
        KutanaPrimaryActionButton("Discuter avec le vendeur", symbol: "bubble.left.and.bubble.right.fill") {
            if (directChatEnabled || chatLatencyFixture), case .listing(let listing) = action {
                if let profile = appleSession.profileKey, signedIn(as: profile) {
                    if case .some(.ownListing) = sellerChecks[.init(listing: listing.id, profile: profile)] { return }
                    showDirectChat(listing: listing, profileKey: profile)
                    return
                } else if chatLatencyFixture {
                    showDirectChat(listing: listing, profileKey: "fixture")
                    return
                }
            }
            Task { await openPrivateContact(action) }
        }
        .accessibilityIdentifier("kutana-contact-listing-seller")
    }

    private var applicationPDFUITest: Bool {
        #if targetEnvironment(simulator)
        return catalogue == nil && publishingTest &&
            ProcessInfo.processInfo.arguments.contains("-kutanaApplicationPDFUITest")
        #else
        return false
        #endif
    }

    private static let applicationFixtureProfile = "kutana.synthetic.application-ui-profile"

    @MainActor private func openPrivateContact(_ action: NativeDetailAction) async {
        if applicationPDFUITest, case .job(let offer) = action {
            privateSheet = .init(content: .application(offer, Self.applicationFixtureProfile))
            return
        }
        guard appleSession.state == .signedIn, let key = appleSession.profileKey else {
            tab = .account
            return
        }
        switch action {
        case .job(let offer):
            privateSheet = .init(content: .application(offer, key))
        case .listing(let listing):
            let seller = ListingSellerKey(listing: listing.id, profile: key)
            if directChatEnabled {
                if case .some(.ownListing) = sellerChecks[seller] { return }
                // Opening a local composer grants no access. The server verifies
                // the listing and the sender before it permits any message.
                showDirectChat(listing: listing, profileKey: key)
                return
            }
            do {
                // A verified row is only a UI hint: revalidate before opening any conversation.
                let context = try await sellerContext(seller)
                if KutanaCatalogueRecipient.isCurrentAccount(context.creator, account: context.account) {
                    sellerChecks[seller] = .ownListing
                    return
                }
                threads.load(profileKey: key, account: context.account)
                guard let id = threads.open(peer: context.creator) else {
                    privateError = "Cette conversation privée n’a pas pu être enregistrée."
                    return
                }
                privateSheet = .init(content: .chat(id, context.account))
            } catch {
                guard !Task.isCancelled, signedIn(as: key) else { return }
                sellerChecks[seller] = .unverified(sellerIssue(error))
            }
        }
    }

    @MainActor private func openPrivateInbox(_ invitation: KutanaNativeShareInbox.Invitation? = nil, threadID: UUID? = nil) async {
        guard let key = appleSession.profileKey, signedIn(as: key) else { return }
        guard let account = try? await KutanaPrivateConversationRoute().currentAccount(), signedIn(as: key) else {
            privateError = "Connecte-toi à iCloud pour ouvrir cet espace privé."
            return
        }
        threads.load(profileKey: key, account: account)
        if let invitation {
            guard invitation.isApplication else { return }
            privateSheet = .init(content: .receivedCV(invitation, key))
        } else if let threadID, threads.threads.contains(where: { $0.id == threadID }) {
            privateSheet = .init(content: .chat(threadID, account))
        }
    }

    @MainActor private func signedIn(as key: String) -> Bool {
        appleSession.state == .signedIn && appleSession.profileKey == key
    }

    private var directChatEnabled: Bool {
        !publishingTest &&
        (Bundle.main.object(forInfoDictionaryKey: "KutanaDirectChatEnabled") as? Bool == true) &&
        directChatKey != nil
    }

    private var directChatKey: String? {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "KutanaSupabasePublishableKey") as? String,
              key.hasPrefix("sb_publishable_") else { return nil }
        return key
    }

    @MainActor private func prepareDirectChat() -> KutanaDirectChatSession? {
        guard directChatEnabled || chatLatencyFixture else { return nil }
        if let directChat { return directChat }
        guard let key = directChatKey ?? (chatLatencyFixture ? "sb_publishable_simulator_only" : nil),
              let transport = try? KutanaSupabaseChatTransport(publishableKey: key) else { return nil }
        let session = KutanaDirectChatSession(transport: transport)
        directChat = session
        return session
    }

    @MainActor private func showDirectChat(listing: ListingRecord?, profileKey: String) {
        guard chatLatencyFixture || signedIn(as: profileKey), let session = prepareDirectChat() else { return }
        chatDestination = .init(listing: listing, profile: profileKey, session: session)
    }
    private var nativeAlertsFixture: Bool {
        #if targetEnvironment(simulator)
        chatLatencyFixture && ProcessInfo.processInfo.arguments.contains("-kutanaNotificationRoutingFixture")
        #else
        false
        #endif
    }

    private static let alertMessageFixtureID = UUID(uuidString: "A101B880-D032-4B58-B536-998468881001")!
    private static let alertApplicationFixtureID = UUID(uuidString: "A101B880-D032-4B58-B536-998468881002")!

    private var nativeAlertsEnabled: Bool {
        directChatEnabled && Bundle.main.object(forInfoDictionaryKey: "KutanaNativeAlertsEnabled") as? Bool == true
    }

    @MainActor private func detachRemotePush() {
        guard nativeAlertsEnabled else { return }
        remotePush.markForDetach()
        let transport = directChat?.transport ?? directChatKey.flatMap {
            try? KutanaSupabaseChatTransport(publishableKey: $0)
        }
        if let transport { Task { await remotePush.retryDetach(using: transport) } }
    }

    @MainActor private func syncRemotePush() async {
        guard nativeAlertsEnabled, let key = appleSession.profileKey, signedIn(as: key),
              let identity = prepareDirectChat() else { return }
        await remotePush.sync(identity: identity, profile: key, stillCurrent: {
            signedIn(as: key) && directChat === identity && chatScenePhase == .active
        })
    }

    @MainActor private func refreshNativeAlerts() async {
        if nativeAlertsFixture {
            if alertFeed == nil {
                alertFeed = .init(unreadCount: 2, events: [
                    .init(id: Self.alertMessageFixtureID, kind: "message", createdAt: "2026-01-01T10:00:00Z", read: false),
                    .init(id: Self.alertApplicationFixtureID, kind: "quick_application", createdAt: "2026-01-01T09:00:00Z", read: false)
                ])
            }
            return
        }
        guard nativeAlertsEnabled, !alertFeedLoading, let key = appleSession.profileKey, signedIn(as: key),
              let identity = prepareDirectChat() else { return }
        alertFeedLoading = true
        defer { alertFeedLoading = false }
        do {
            await identity.restore(profileKey: key)
            guard !Task.isCancelled, signedIn(as: key), directChat === identity, let session = identity.session else { return }
            let feed = try await identity.transport.alerts(session: session)
            guard !Task.isCancelled, signedIn(as: key), directChat === identity,
                  identity.session?.id == session.id else { return }
            alertFeed = feed
            alertFeedFailed = false
        } catch {
            if signedIn(as: key) && directChat === identity && !Task.isCancelled { alertFeedFailed = true }
        }
    }

    @discardableResult @MainActor private func openNativeAlert(_ id: UUID, draft: String = "") async -> Bool {
        if nativeAlertsFixture {
            guard id == Self.alertMessageFixtureID || id == Self.alertApplicationFixtureID else { return true }
            if id == Self.alertMessageFixtureID, let identity = prepareDirectChat() {
                pendingAlertPresentation = .chat(.init(listing: nil, profile: "fixture", session: identity,
                    target: id, targetTitle: "Réfrigérateur · notification test", draft: draft))
            } else if id == Self.alertApplicationFixtureID {
                pendingAlertPresentation = .candidate(.init(id: id, title: "Assistant commercial · test",
                    person: .init(givenName: "Amina", familyName: "de test", phone: "+242000000000"), profile: "fixture"))
            }
            let rows = (alertFeed?.events ?? []).map { row in
                KutanaAlertEvent(id: row.id, kind: row.kind, createdAt: row.createdAt, read: row.read || row.id == id)
            }
            alertFeed = .init(unreadCount: rows.filter { !$0.read }.count, events: rows)
            if alertInboxVisible { alertInboxVisible = false } else { presentNativeAlert() }
            return true
        }
        guard nativeAlertsEnabled else { return true }
        guard !notificationRouteInProgress, let key = appleSession.profileKey,
              signedIn(as: key), let identity = prepareDirectChat() else { return false }
        notificationRouteInProgress = true
        defer { notificationRouteInProgress = false }
        await identity.restore(profileKey: key)
        guard !Task.isCancelled, signedIn(as: key), directChat === identity,
              let session = identity.session else { return false }
        do {
            let event = try await identity.transport.openAlert(id, session: session)
            guard !Task.isCancelled, signedIn(as: key), directChat === identity,
                  identity.session?.id == session.id, chatScenePhase == .active else { return false }
            if event.kind == "message" {
                pendingAlertPresentation = .chat(.init(listing: nil, profile: key, session: identity,
                    target: event.destination, targetTitle: event.title, draft: draft))
            } else if event.kind == "quick_application", let person = event.candidate {
                let title = event.title ?? jobs.first(where: { $0.id == event.destination })?.title ?? "Offre liée à cette candidature"
                pendingAlertPresentation = .candidate(.init(id: id, title: title, person: person, profile: key))
            }
            if alertInboxVisible { alertInboxVisible = false } else { presentNativeAlert() }
            await refreshNativeAlerts()
            return true
        } catch KutanaSupabaseChatTransport.Failure.requestRejected(401) {
            identity.invalidate(session.id)
            return false
        } catch KutanaSupabaseChatTransport.Failure.requestRejected(404) {
            if !Task.isCancelled, signedIn(as: key), directChat === identity {
                if alertInboxVisible { alertFeedFailed = true }
                else { privateError = "Cette notification n’est plus disponible pour ce compte." }
            }
            return true
        } catch {
            if !Task.isCancelled, signedIn(as: key), directChat === identity, alertInboxVisible {
                alertFeedFailed = true
            }
            return false
        }
    }

    @MainActor private func presentNativeAlert() {
        guard let route = pendingAlertPresentation else { return }
        guard chatDestination == nil, alertCandidate == nil else { return }
        pendingAlertPresentation = nil
        switch route {
        case .chat(let target):
            if nativeAlertsFixture || signedIn(as: target.profile) { chatDestination = target }
        case .candidate(let entry):
            if nativeAlertsFixture || signedIn(as: entry.profile) { alertCandidate = entry }
        }
    }

    private var chatProfilesEnabled: Bool {
        directChatEnabled && Bundle.main.object(forInfoDictionaryKey: "KutanaChatProfileEnabled") as? Bool == true
    }

    private var quickApplyEnabled: Bool {
        directChatEnabled && Bundle.main.object(forInfoDictionaryKey: "KutanaQuickApplicationEnabled") as? Bool == true
    }

    private var quickApplyFixture: Bool {
        #if targetEnvironment(simulator)
        applicationPDFUITest && ProcessInfo.processInfo.arguments.contains("-kutanaQuickApplyUITest")
        #else
        false
        #endif
    }

    @MainActor private func quickApplication(_ job: JobRecord) {
        if quickApplyFixture {
            privateSheet = .init(content: .quickApplication(job, Self.applicationFixtureProfile, true))
        } else if let key = appleSession.profileKey, signedIn(as: key) {
            privateSheet = .init(content: .quickApplication(job, key, false))
        } else {
            tab = .account
        }
    }

    @ViewBuilder private func privateSheetView(_ sheet: NativePrivateSheet) -> some View {
        switch sheet.content {
        case .application(let job, let key):
            let fixture = applicationPDFUITest && key == Self.applicationFixtureProfile
            KutanaApplicationSenderSheet(jobID: job.id, jobTitle: job.title, recruiterLabel: job.company,
                                        expectedProfileKey: key, useSyntheticPDF: fixture) { candidate in
                fixture ? candidate == Self.applicationFixtureProfile : signedIn(as: candidate)
            }
        case .quickApplication(let job, let key, let fixture):
            KutanaQuickApplication(jobID: job.id, title: job.title, profile: key,
                transport: directChatKey.flatMap { try? KutanaSupabaseChatTransport(publishableKey: $0) },
                isCurrent: { fixture || signedIn(as: key) }, fixture: fixture)
        case .chat(let id, let account):
            NavigationStack {
                if let thread = threads.threads.first(where: { $0.id == id }) {
                    KutanaPrivateConversationView(account: account,
                        recipient: .init(id: thread.peer.id, displayName: "Contact vérifié"),
                        outgoingOperationID: id, incoming: thread.incoming,
                        hasExistingOutgoing: thread.outgoingPrepared)
                    .id(thread.id)
                } else {
                    Text("Conversation privée indisponible.")
                }
            }
        case .receivedCV(let invite, let key):
            NavigationStack {
                KutanaReceivedCVSheet(metadata: invite.metadata, stillSignedIn: { signedIn(as: key) })
            }
        }
    }
    #endif

    private func fixtureContact(job: JobRecord) -> KutanaContactPolicy.Target? {
        #if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-kutanaVisualQA"), args.contains("-kutanaAppliedContact") {
            let member = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 97))
            let proof = ApplicationRecord(id: UUID(), job_id: job.id, candidate_id: member,
                                          status: .submitted, created_at: .now)
            return KutanaContactPolicy.forJob(job, member: member, privateApplication: proof)
        }
        #endif
        return nil
    }

    private func fixtureContact(listing: ListingRecord) -> KutanaContactPolicy.Target? {
        #if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-kutanaVisualQA"), args.contains("-kutanaListingContact") {
            let member = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 97))
            return KutanaContactPolicy.forListing(listing, member: member)
        }
        #endif
        return nil
    }

    #if KUTANA_NATIVE_CANDIDATE
    private func detailStatistics(id: UUID, action: NativeDetailAction?,
                                  ownerScope: (account: CKRecord.ID, profile: String)?) -> some View {
        let snapshot = engagementKey(id, action).flatMap { engagementRows[$0] }
        return Section("Statistiques") {
            KutanaPublicPublicationStats(views: snapshot?.views, favorites: snapshot?.favorites)
            if let ownerScope, myPublicationsProfile == ownerScope.profile, case .job? = action {
                KutanaImportedApplicationCount(jobID: id, expectedOwner: ownerScope.account,
                                               isCurrentSession: { myPublicationsProfile == ownerScope.profile },
                                               fixture: myPublicationsTest)
            }
        }
    }
    #endif

    private func detailGalleryLoader(id: UUID, hasPhotos: Bool) -> (@MainActor () async throws -> [Data])? {
        #if targetEnvironment(simulator)
        if catalogue == nil, publishingTest,
           ProcessInfo.processInfo.arguments.contains("-kutanaGalleryLifecycleQA"),
           KutanaCatalogueFixtures.listings.first?.id == id {
            return {
                try await Task.sleep(for: .seconds(2))
                guard let photo = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAAwADADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAL/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAQF/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AkBYygAAAAAAAAAAAAAAAH//Z") else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return [photo, photo]
            }
        }
        #endif
        guard hasPhotos, let catalogue else { return nil }
        return { try await catalogue.listingGallery(id: id) }
    }

    private func detail(title: String, subtitle: String, label: String, city: String,
                        description: String, heading: String, symbol: String,
                        id: UUID, bookmarks: Binding<String>, hasPhotos: Bool = false,
                        contact: KutanaContactPolicy.Target? = nil, nativeAction: NativeDetailAction? = nil,
                        ownerScope: (account: CKRecord.ID, profile: String)? = nil) -> some View {
        let kind = heading == "L’offre" ? "job" : "listing"
        let bookmarked = isBookmarked(id: id, kind: kind, in: bookmarks)
        let galleryLoader = detailGalleryLoader(id: id, hasPhotos: hasPhotos)
        return KutanaDetailGalleryHost(id: id, loader: galleryLoader) { gallery in
            List {
                VStack(alignment: .leading, spacing: 9) {
                    Image(systemName: symbol)
                        .font(.title2.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(14)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityHidden(true)
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(subtitle).font(.title3).foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
                .listRowInsets(.init(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
                if galleryLoader != nil {
                    KutanaPublishedListingGallery(model: gallery, id: id, cachedCover: {
                        await catalogue?.cachedListingCover(id: id)
                    })
                        .listRowInsets(.init())
                }
                Section("En bref") {
                    Label(city, systemImage: "mappin.circle")
                    Label(label, systemImage: symbol)
                }
                Section(heading) { Text(description).textSelection(.enabled) }
                #if KUTANA_NATIVE_CANDIDATE
                detailStatistics(id: id, action: nativeAction, ownerScope: ownerScope)
                if let ownerScope, myPublicationsProfile == ownerScope.profile, case .job? = nativeAction,
                   quickApplyEnabled, let key = directChatKey, let transport = try? KutanaSupabaseChatTransport(publishableKey: key) {
                    Section {
                        NavigationLink("Candidatures rapides") {
                            KutanaQuickApplicationsInbox(jobID: id, transport: transport,
                                isCurrent: { signedIn(as: ownerScope.profile) })
                        }
                    }
                }
                #endif
                if let contact {
                    Section {
                        Button { contactSheet = .init(target: contact) } label: {
                            switch contact {
                            case .listing: Label("Contacter le vendeur", systemImage: "bubble.left")
                            case .followUp: Label("Relancer ma candidature", systemImage: "bubble.left")
                            }
                        }
                        .accessibilityIdentifier("kutana-private-contact")
                    }
                }
            }
        }
        #if KUTANA_NATIVE_CANDIDATE
        .task(id: engagementKey(id, nativeAction).map { EngagementLoad(key: $0, profile: appleSession.profileKey) }) {
            guard let key = engagementKey(id, nativeAction) else { return }
            await loadEngagement(key, profile: appleSession.profileKey, countView: ownerScope == nil)
        }
        .task(id: ownerScope == nil ? sellerKey(for: nativeAction) : nil) {
            guard ownerScope == nil, let key = sellerKey(for: nativeAction) else { return }
            await verifyListingSeller(key)
        }
        #endif
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                HStack(alignment: .center, spacing: 10) {
                    #if KUTANA_NATIVE_CANDIDATE
                    if ownerScope == nil, let nativeAction {
                        switch nativeAction {
                        case .job(let job):
                            KutanaJobApplyButton(allowsQuick: quickApplyEnabled || quickApplyFixture,
                                onCV: { Task { await openPrivateContact(nativeAction) } },
                                onQuick: { quickApplication(job) })
                        case .listing(let listing):
                            VStack(alignment: .leading, spacing: 4) {
                                listingSellerContact(listing)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        detailFavoriteButton(id: id, kind: kind, bookmarks: bookmarks, bookmarked: bookmarked, compact: true)
                    } else {
                        detailFavoriteButton(id: id, kind: kind, bookmarks: bookmarks, bookmarked: bookmarked, compact: false)
                    }
                    #else
                    detailFavoriteButton(id: id, kind: kind, bookmarks: bookmarks, bookmarked: bookmarked, compact: false)
                    #endif
                }
                #if KUTANA_NATIVE_CANDIDATE
                if ownerScope == nil, case .job? = nativeAction, !publicationAuthorized && !applicationPDFUITest {
                    Text("Connecte-toi avec Apple pour joindre ton CV en privé.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("kutana-application-sign-in-hint")
                }
                #endif
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .navigationTitle("Détails")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        reportSheet = .init(subject: heading == "L’offre" ? .job(id) : .listing(id))
                    } label: { Label("Signaler", systemImage: "flag") }
                } label: {
                    Label("Plus d’actions", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("kutana-detail-actions")
            }
        }
    }

    private func bookmarkIDs(_ stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init))
    }

    private func detailFavoriteButton(id: UUID, kind: String, bookmarks: Binding<String>,
                                      bookmarked: Bool, compact: Bool) -> some View {
        Button {
            toggleBookmark(id: id, kind: kind, in: bookmarks)
        } label: {
            Group {
                if compact {
                    Image(systemName: bookmarked ? "heart.fill" : "heart")
                } else {
                    Label(bookmarked ? "Favori enregistré" : "Enregistrer en favori",
                          systemImage: bookmarked ? "heart.fill" : "heart")
                }
            }
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 12)
                .frame(minWidth: 48, maxWidth: compact ? 48 : .infinity, minHeight: 48)
                .background(Color.primary.opacity(0.10), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: bookmarked)
        .accessibilityLabel(bookmarked ? "Favori enregistré" : "Enregistrer en favori")
        .accessibilityIdentifier("kutana-save-favorite")
        .accessibilityHint(bookmarked ? "Retire cette fiche de tes favoris" : "Ajoute cette fiche à tes favoris")
    }

    private func catalogueFilterRow<Control: View>(_ label: String, control: Control) -> some View {
        HStack {
            Text(label).font(.subheadline)
            Spacer()
            control
        }
    }

    private func filterMenu(_ name: String, selection: Binding<String?>, values: [String]) -> some View {
        Menu {
            Picker(name, selection: selection) {
                Text("Tous").tag(String?.none)
                ForEach(Array(Set(values)).sorted(), id: \.self) { value in
                    Text(name == "Catégorie" ? ListingCategories.title(value) : value).tag(String?.some(value))
                }
            }
        } label: {
            Label("Filtrer", systemImage: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel(name)
        .accessibilityValue(selection.wrappedValue.map { name == "Catégorie" ? ListingCategories.title($0) : $0 } ?? "Tous")
    }

    @ViewBuilder
    private func catalogueStatus(_ state: KutanaCatalogueReadFeedback, hasMore: Bool, filtered: Bool, emptyTitle: String, icon: String,
                                 retry: @escaping @MainActor () async -> Void) -> some View {
        switch state {
        case .loading:
            ProgressView("Chargement…")
        case .unavailable, .stale:
            ContentUnavailableView {
                Label("Catalogue indisponible", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Impossible de charger les dernières publications.")
            } actions: {
                Button("Réessayer") { Task { await retry() } }
            }
        case .ready:
            if hasMore {
                ContentUnavailableView("Aucun résultat sur les pages chargées", systemImage: "magnifyingglass",
                                       description: Text("Tu peux charger la suite du catalogue."))
            } else if filtered {
                ContentUnavailableView("Aucun résultat", systemImage: "magnifyingglass")
            } else {
                ContentUnavailableView(emptyTitle, systemImage: icon)
            }
        }
    }

    private func needsLoad(ready: Bool, loaded: KutanaCloudSearch?, wanted: KutanaCloudSearch) -> Bool {
        !ready || (catalogue != nil && loaded != wanted)
    }

    private func staleCatalogue(retry: @escaping @MainActor () async -> Void) -> some View {
        Section {
            Label("Actualisation impossible. Les derniers résultats restent affichés.", systemImage: "wifi.exclamationmark")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Réessayer") { Task { await retry() } }
        }
    }

    private func price(_ amount: Int64) -> String {
        "\(amount.formatted(.number.locale(Locale(identifier: "fr_FR")))) FCFA"
    }

    private func moreResults(isLoading: Bool, hasError: Bool,
                             action: @escaping @MainActor () async -> Void) -> some View {
        Section {
            Button { Task { await action() } } label: {
                if isLoading { ProgressView("Chargement…") }
                else { Label(hasError ? "Réessayer" : "Afficher plus de résultats", systemImage: "arrow.down.circle") }
            }
            .disabled(isLoading)
        }
    }

    @MainActor private func loadJobs(more: Bool = false) async {
        guard let catalogue else {
            #if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
            jobs = KutanaCatalogueFixtures.jobs
            jobLoaded = true
            if ProcessInfo.processInfo.arguments.contains("-kutanaDetail"), let id = jobs.first?.id {
                jobPath = [id]
            }
            #endif
            return
        }
        let scope = jobSearchScope
        guard !more || (jobCursor != nil && jobScope == scope && !jobLoading) else { return }
        let revision = UUID()
        jobRevision = revision
        jobLoading = true
        defer { if jobRevision == revision { jobLoading = false } }
        do {
            let next = try await catalogue.publishedJobs(limit: 25, cursor: more ? jobCursor : nil, search: scope)
            try Task.checkCancellation()
            guard jobRevision == revision, jobSearchScope == scope else { return }
            jobs = more ? KutanaCatalogueResults.merge(jobs, with: next.items) : next.items
            jobCursor = next.cursor
            jobScope = scope
            jobPageError = false
            jobLoaded = true
            if !more { jobFailureScope = nil }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, jobRevision == revision, jobSearchScope == scope else { return }
            if more {
                jobPageError = true
            } else {
                jobFailureScope = scope
            }
        }
    }

    @MainActor private func loadListings(more: Bool = false) async {
        guard let catalogue else {
            #if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
            listings = KutanaCatalogueFixtures.listings
            if publishingTest { listings += KutanaCatalogueFixtures.extraCategories }
            marketLoaded = true
            if ProcessInfo.processInfo.arguments.contains("-kutanaDetail"), let id = listings.first?.id {
                marketPath = [id]
            }
            #endif
            return
        }
        let scope = marketSearchScope
        guard !more || (marketCursor != nil && marketScope == scope && !marketLoading) else { return }
        let revision = UUID()
        marketRevision = revision
        marketLoading = true
        defer { if marketRevision == revision { marketLoading = false } }
        do {
            let next = try await catalogue.publishedListings(limit: 25, cursor: more ? marketCursor : nil, search: scope)
            try Task.checkCancellation()
            guard marketRevision == revision, marketSearchScope == scope else { return }
            listings = more ? KutanaCatalogueResults.merge(listings, with: next.items) : next.items
            marketCursor = next.cursor
            marketScope = scope
            marketPageError = false
            marketLoaded = true
            if !more {
                marketFailureScope = nil
                let leading = Array(next.items.lazy.filter { ($0.photo_count ?? 0) > 0 }.prefix(4).map(\.id))
                if !leading.isEmpty { Task { await catalogue.primeListingCovers(leading) } }
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, marketRevision == revision, marketSearchScope == scope else { return }
            if more {
                marketPageError = true
            } else {
                marketFailureScope = scope
            }
        }
    }

    @MainActor private func reloadBookmarks() async {
        let jobIDs = bookmarkIDs(savedJobs), listingIDs = bookmarkIDs(savedListings)
        let revision = UUID()
        bookmarkRevision = revision
        bookmarkLoading = true
        defer { if bookmarkRevision == revision { bookmarkLoading = false } }
        guard let catalogue else {
            #if (KUTANA_CLOUD_QA || KUTANA_NATIVE_CANDIDATE) && targetEnvironment(simulator)
            savedJobRows = KutanaCatalogueFixtures.jobs.filter { jobIDs.contains($0.id.uuidString) }
            let fixtureListings = KutanaCatalogueFixtures.listings + (publishingTest ? KutanaCatalogueFixtures.extraCategories : [])
            savedListingRows = fixtureListings.filter { listingIDs.contains($0.id.uuidString) }
            checkedFavoriteJobs = jobIDs
            checkedFavoriteListings = listingIDs
            bookmarkLoadError = false
            #endif
            return
        }
        do {
            // Stable ordering, independent reads in parallel, one matching snapshot commit.
            async let jobsLoad = catalogue.bookmarkedJobs(jobIDs.sorted().compactMap(UUID.init(uuidString:)))
            async let listingsLoad = catalogue.bookmarkedListings(listingIDs.sorted().compactMap(UUID.init(uuidString:)))
            let (updatedJobs, updatedListings) = try await (jobsLoad, listingsLoad)
            try Task.checkCancellation()
            guard bookmarkRevision == revision,
                  bookmarkIDs(savedJobs) == jobIDs, bookmarkIDs(savedListings) == listingIDs else { return }
            savedJobRows = updatedJobs
            savedListingRows = updatedListings
            checkedFavoriteJobs = jobIDs
            checkedFavoriteListings = listingIDs
            bookmarkLoadError = false
            let leading = Array(updatedListings.lazy.filter { ($0.photo_count ?? 0) > 0 }.prefix(4).map(\.id))
            if !leading.isEmpty { Task { await catalogue.primeListingCovers(leading) } }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, bookmarkRevision == revision,
               bookmarkIDs(savedJobs) == jobIDs, bookmarkIDs(savedListings) == listingIDs {
                bookmarkLoadError = true
            }
        }
    }

    @MainActor private func refreshIdentity() async {
        guard let identity else { status = "Données fictives · Simulateur"; return }
        switch try? await identity.access() {
        case .accountAvailable?: status = "Compte iCloud disponible"
        case .browseOnly?: status = "Consultation sans compte iCloud"
        default: status = "État du compte iCloud indisponible"
        }
    }
}
#endif

