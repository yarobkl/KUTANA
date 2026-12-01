#if KUTANA_NATIVE_CANDIDATE
import CloudKit
import SwiftUI

struct KutanaMyPublications: View {
    struct Fixture {
        let jobs: [JobRecord]
        let listings: [ListingRecord]
    }
    let catalogue: KutanaCloudCatalogue?
    let isCurrentSession: @MainActor () -> Bool
    let fixture: Fixture?
    let jobDetail: @MainActor (JobRecord, CKRecord.ID) -> AnyView
    let listingDetail: @MainActor (ListingRecord, CKRecord.ID) -> AnyView

    init(catalogue: KutanaCloudCatalogue?, isCurrentSession: @escaping @MainActor () -> Bool,
         fixture: Fixture?,
         jobDetail: @escaping @MainActor (JobRecord, CKRecord.ID) -> AnyView,
         listingDetail: @escaping @MainActor (ListingRecord, CKRecord.ID) -> AnyView) {
        self.catalogue = catalogue
        self.isCurrentSession = isCurrentSession
        self.fixture = fixture
        self.jobDetail = jobDetail
        self.listingDetail = listingDetail
    }

    @State private var jobs: [JobRecord] = []
    @State private var listings: [ListingRecord] = []
    @State private var owner: CKRecord.ID?
    @State private var nextJob: CKQueryOperation.Cursor?
    @State private var nextListing: CKQueryOperation.Cursor?
    @State private var loading = false
    @State private var loaded = false
    @State private var message: String?
    @State private var accountEpoch = UUID()

    private var hasMore: Bool { nextJob != nil || nextListing != nil }

    var body: some View {
        List {
            if isCurrentSession() {
                publicationRows
            } else {
                ContentUnavailableView("Connexion Apple nécessaire", systemImage: "person.crop.circle.badge.exclamationmark",
                                       description: Text("Connecte-toi avec Apple dans Compte pour retrouver tes publications."))
                    .accessibilityIdentifier("kutana-my-publications-sign-in")
            }
        }
        .navigationTitle("Mes publications")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !loaded { await load(reset: true) } }
        .refreshable { await load(reset: true) }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            guard fixture == nil else { return }
            accountEpoch = UUID()
            owner = nil
            jobs = []
            listings = []
            nextJob = nil
            nextListing = nil
            loaded = false
            message = "Le compte iCloud a changé. Vérifie la connexion puis réessaie."
        }
    }

    @ViewBuilder private var publicationRows: some View {
        if let owner {
            if !listings.isEmpty {
                Section("Annonces de vente") {
                    ForEach(listings) { listing in
                        NavigationLink { listingDetail(listing, owner) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(listing.title).font(.headline)
                                    Text("\(listing.city) · \(listing.price_xaf.formatted(.number.locale(Locale(identifier: "fr_FR")))) FCFA")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "tag") }
                        }
                        .accessibilityIdentifier("kutana-my-listing-\(listing.id.uuidString)")
                    }
                }
            }
            if !jobs.isEmpty {
                Section("Offres d’emploi") {
                    ForEach(jobs) { job in
                        NavigationLink { jobDetail(job, owner) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(job.title).font(.headline)
                                    Text("\(job.company) · \(job.city)").font(.subheadline).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "briefcase") }
                        }
                        .accessibilityIdentifier("kutana-my-job-\(job.id.uuidString)")
                    }
                }
            }
        }
        if loading || !loaded && message == nil {
            ProgressView("Recherche de tes publications…")
        }
        if let message {
            Section {
                Text(message).foregroundStyle(.secondary)
                Button("Réessayer") { Task { await load(reset: true) } }
            }
        } else if loaded && hasMore {
            Section {
                Button("Rechercher d’autres publications") { Task { await load(reset: false) } }
                    .disabled(loading)
            } footer: {
                Text("La recherche n’a pas encore parcouru tout le catalogue.")
            }
        } else if loaded && !loading && jobs.isEmpty && listings.isEmpty {
            ContentUnavailableView("Tu n’as encore rien publié.", systemImage: "square.stack")
                .accessibilityIdentifier("kutana-my-publications-empty")
        }
    }

    @MainActor private func load(reset: Bool) async {
        guard !loading, isCurrentSession() else { return }
        loading = true
        message = nil
        let epoch = accountEpoch
        defer { loading = false }

        if let fixture {
            owner = CKRecord.ID(recordName: "synthetic-publication-owner")
            jobs = fixture.jobs
            listings = fixture.listings
            loaded = true
            return
        }

        guard let catalogue else {
            message = "Tes publications ne sont pas disponibles pour le moment."
            return
        }
        do {
            let router = KutanaPrivateConversationRoute()
            let account = try await router.currentAccount()
            guard isCurrentSession(), reset || owner == account else { throw KutanaPrivateConversationRoute.Rejection.wrongAccount }
            let jobCursor = reset ? nil : nextJob
            let listingCursor = reset ? nil : nextListing
            async let jobPage = findJobs(in: catalogue, account: account, cursor: jobCursor,
                                         requested: reset || jobCursor != nil)
            async let listingPage = findListings(in: catalogue, account: account, cursor: listingCursor,
                                                 requested: reset || listingCursor != nil)
            let (newJobs, newListings) = try await (jobPage, listingPage)
            try Task.checkCancellation()
            guard try await router.currentAccount() == account, isCurrentSession(), accountEpoch == epoch else {
                throw KutanaPrivateConversationRoute.Rejection.wrongAccount
            }
            owner = account
            jobs = KutanaCatalogueResults.merge(reset ? [] : jobs, with: newJobs?.items ?? [])
            listings = KutanaCatalogueResults.merge(reset ? [] : listings, with: newListings?.items ?? [])
            nextJob = newJobs?.cursor
            nextListing = newListings?.cursor
            loaded = true
        } catch is CancellationError {
            // Previous verified rows, if any, stay in the current view.
        } catch {
            guard accountEpoch == epoch else { return }
            // Fail closed rather than show a stale account's publications.
            owner = nil
            jobs = []
            listings = []
            nextJob = nil
            nextListing = nil
            loaded = false
            message = "Impossible de récupérer tes publications. Vérifie ta connexion à iCloud puis réessaie."
        }
    }

    private func findJobs(in catalogue: KutanaCloudCatalogue, account: CKRecord.ID,
                          cursor: CKQueryOperation.Cursor?, requested: Bool) async throws -> KutanaCloudCatalogue.Page<JobRecord>? {
        guard requested else { return nil }
        return try await scanUntilFirstMatch(from: cursor) {
            try await catalogue.myPublishedJobs(creator: account, cursor: $0)
        }
    }

    private func findListings(in catalogue: KutanaCloudCatalogue, account: CKRecord.ID,
                              cursor: CKQueryOperation.Cursor?, requested: Bool) async throws -> KutanaCloudCatalogue.Page<ListingRecord>? {
        guard requested else { return nil }
        return try await scanUntilFirstMatch(from: cursor) {
            try await catalogue.myPublishedListings(creator: account, cursor: $0)
        }
    }
    // A public catalogue page can contain zero of this account's publications.
    private func scanUntilFirstMatch<Item: Sendable>(
        from cursor: CKQueryOperation.Cursor?,
        read: (CKQueryOperation.Cursor?) async throws -> KutanaCloudCatalogue.Page<Item>
    ) async throws -> KutanaCloudCatalogue.Page<Item> {
        var next = cursor
        for _ in 0..<4 {
            try Task.checkCancellation()
            let page = try await read(next)
            if !page.items.isEmpty || page.cursor == nil { return page }
            next = page.cursor
        }
        return .init(items: [], cursor: next)
    }
}

/// No configured metric service means no trusted measurement. Never present
/// a cached local bookmark count (or a fabricated zero) as a public total.
struct KutanaPublicPublicationStats: View {
    var views: Int? = nil
    var favorites: Int? = nil
    var body: some View {
        LabeledContent("Vues", value: views?.formatted() ?? "Indisponible")
            .accessibilityIdentifier("kutana-public-view-unavailable")
        LabeledContent("Favoris", value: favorites?.formatted() ?? "Indisponible")
            .accessibilityIdentifier("kutana-public-favorites-unavailable")
    }
}

struct KutanaImportedApplicationCount: View {
    let jobID: UUID
    let expectedOwner: CKRecord.ID
    let isCurrentSession: @MainActor () -> Bool
    var fixture: Bool = false
    @State private var count: Int?
    @State private var loading = true
    @State private var accountEpoch = UUID()

    var body: some View {
        Group {
            if loading {
                ProgressView("Candidatures importées…")
            } else {
                LabeledContent("Candidatures importées", value: count?.formatted() ?? "Indisponible")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Candidatures importées")
                    .accessibilityValue(count?.formatted() ?? "Indisponible")
                    .accessibilityIdentifier("kutana-private-imported-applications")
            }
            Text("Candidatures dont le partage iCloud a été ouvert. Les invitations pas encore ouvertes ne sont pas comptées.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .task(id: jobID) { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            guard !fixture else { return }
            accountEpoch = UUID()
            count = nil
            loading = false
        }
    }

    @MainActor private func reload() async {
        guard isCurrentSession() else { loading = false; return }
        defer { loading = false }
        let epoch = accountEpoch
        if fixture { count = 2; return } // Synthetic UI test only.
        do {
            let verified = try await KutanaPrivateApplicationTransfer().importedApplicationCount(jobID: jobID, expectedRecruiter: expectedOwner)
            guard !Task.isCancelled, isCurrentSession(), accountEpoch == epoch else { return }
            count = verified
        } catch {
            count = nil
        }
    }
}
#endif

