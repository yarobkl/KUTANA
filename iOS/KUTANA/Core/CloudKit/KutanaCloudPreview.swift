#if DEBUG
import SwiftUI
import AuthenticationServices

/// Development catalogue. No legacy backend, private data or demo records
/// are loaded. Publication and invitations remain disconnected from this UI.
struct KutanaCloudPreview: View {
    @StateObject private var appleSession = KutanaNativeAppleSession()
    @State private var jobs: [JobRecord] = []
    @State private var listings: [ListingRecord] = []
    @State private var status = "Vérification du compte iCloud…"
    @State private var jobState = CatalogueState.loading
    @State private var marketState = CatalogueState.loading
    @State private var jobSearch = ""
    @State private var marketSearch = ""
    @State private var contract: String?
    @State private var category: String?
    @State private var tab: Tab
    private let catalogue: KutanaCloudCatalogue?
    private let identity: KutanaCloudIdentity?
    private enum Tab: Hashable { case jobs, market, account }

    init() {
        #if KUTANA_CLOUD_QA && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-kutanaVisualQA") {
            catalogue = nil
            identity = nil
            _tab = State(initialValue: arguments.contains("-kutanaMarket") ? .market : .jobs)
            return
        }
        #endif
        catalogue = KutanaCloudCatalogue()
        identity = KutanaCloudIdentity()
        _tab = State(initialValue: .jobs)
    }

    private enum CatalogueState: Equatable { case loading, ready, unavailable }

    var body: some View {
        TabView(selection: $tab) {
            jobsTab.tabItem { Label("Emploi", systemImage: "briefcase") }.tag(Tab.jobs)
            marketTab.tabItem { Label("Annonces", systemImage: "tag") }.tag(Tab.market)
            accountTab.tabItem { Label("Compte", systemImage: "person.crop.circle") }.tag(Tab.account)
        }
        .task { await refreshIdentity() }
        .task { if identity != nil { await appleSession.restore() } }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            appleSession.signOut()
        }
    }

    private var jobsTab: some View {
        NavigationStack {
            List {
                if jobSearch.isEmpty && contract == nil {
                    KutanaCatalogueHero(eyebrow: "KUTANA · EMPLOI", title: "Le bon poste.\nPlus près de toi.",
                                       subtitle: "Des opportunités qui comptent, dans ta ville.", symbol: "briefcase.fill")
                        .listRowInsets(.init(top: 8, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                let visible = jobs.filter {
                    $0.contract_type == (contract ?? $0.contract_type)
                        && matches(jobSearch, [$0.title, $0.company, $0.city])
                }
                if jobState == .ready && !visible.isEmpty {
                    Section("Offres récentes") {
                        ForEach(visible) { job in
                            NavigationLink {
                                detail(title: job.title, subtitle: job.company,
                                       label: job.contract_type, city: job.city,
                                       description: job.description, heading: "L’offre")
                            } label: {
                                row(title: job.title, subtitle: job.company,
                                    city: job.city, label: job.contract_type, icon: "briefcase")
                            }
                        }
                    }
                } else {
                    catalogueStatus(jobState, filtered: !jobSearch.isEmpty || contract != nil,
                                    emptyTitle: "Aucune offre pour le moment", icon: "briefcase",
                                    retry: loadJobs)
                }
            }
            .navigationTitle("Emploi")
            .searchable(text: $jobSearch, prompt: "Métier, entreprise ou ville")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    filterMenu("Type de contrat", selection: $contract, values: jobs.map(\.contract_type))
                }
            }
            .refreshable { await loadJobs() }
            .task { if jobState == .loading { await loadJobs() } }
        }
    }

    private var marketTab: some View {
        NavigationStack {
            List {
                if marketSearch.isEmpty && category == nil {
                    KutanaCatalogueHero(eyebrow: "KUTANA · ANNONCES", title: "Trouve la bonne affaire.",
                                       subtitle: "Des objets à découvrir près de chez toi.", symbol: "tag.fill")
                        .listRowInsets(.init(top: 8, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                let visible = listings.filter {
                    $0.category == (category ?? $0.category)
                        && matches(marketSearch, [$0.title, $0.category, $0.city])
                }
                if marketState == .ready && !visible.isEmpty {
                    Section("Annonces récentes") {
                        ForEach(visible) { item in
                            NavigationLink {
                                detail(title: item.title, subtitle: price(item.price_xaf),
                                       label: item.category, city: item.city,
                                       description: item.description, heading: "Description")
                            } label: {
                                row(title: item.title, subtitle: price(item.price_xaf),
                                    city: item.city, label: item.category, icon: "tag")
                            }
                        }
                    }
                } else {
                    catalogueStatus(marketState, filtered: !marketSearch.isEmpty || category != nil,
                                    emptyTitle: "Aucune annonce pour le moment", icon: "tag",
                                    retry: loadListings)
                }
            }
            .navigationTitle("Annonces")
            .searchable(text: $marketSearch, prompt: "Objet, catégorie ou ville")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    filterMenu("Catégorie", selection: $category, values: listings.map(\.category))
                }
            }
            .refreshable { await loadListings() }
            .task { if marketState == .loading { await loadListings() } }
        }
    }

    private var accountTab: some View {
        NavigationStack {
            List {
                Section {
                    switch appleSession.state {
                    case .signedIn:
                        Label("Connecté avec Apple", systemImage: "checkmark.circle")
                        Button("Déconnecter le compte Apple", action: appleSession.signOut)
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
            }
            .navigationTitle("Compte")
            .refreshable { await refreshIdentity() }
        }
    }

    private func row(title: String, subtitle: String, city: String, label: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .padding(10)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline)
                Text("\(city) · \(label)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func detail(title: String, subtitle: String, label: String, city: String,
                        description: String, heading: String) -> some View {
        List {
            KutanaCatalogueHero(eyebrow: label, title: title, subtitle: subtitle,
                               symbol: heading == "L’offre" ? "briefcase.fill" : "tag.fill", compact: true)
                .listRowInsets(.init(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            Label(city, systemImage: "mappin").foregroundStyle(.secondary)
            Section(heading) { Text(description).textSelection(.enabled) }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func filterMenu(_ name: String, selection: Binding<String?>, values: [String]) -> some View {
        Menu {
            Picker(name, selection: selection) {
                Text("Tous").tag(String?.none)
                ForEach(Array(Set(values)).sorted(), id: \.self) { value in
                    Text(value).tag(String?.some(value))
                }
            }
        } label: {
            Label("Filtrer", systemImage: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel(name)
        .accessibilityValue(selection.wrappedValue ?? "Tous")
    }

    @ViewBuilder
    private func catalogueStatus(_ state: CatalogueState, filtered: Bool, emptyTitle: String, icon: String,
                                 retry: @escaping @MainActor () async -> Void) -> some View {
        switch state {
        case .loading:
            ProgressView("Chargement…")
        case .unavailable:
            ContentUnavailableView {
                Label("Catalogue indisponible", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Impossible de charger les dernières publications.")
            } actions: {
                Button("Réessayer") { Task { await retry() } }
            }
        case .ready:
            if filtered {
                ContentUnavailableView("Aucun résultat dans les publications chargées", systemImage: "magnifyingglass")
            } else {
                ContentUnavailableView(emptyTitle, systemImage: icon)
            }
        }
    }

    private func matches(_ query: String, _ values: [String]) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace })
        return words.allSatisfy { word in
            values.contains { $0.range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    private func price(_ amount: Int64) -> String {
        "\(amount.formatted(.number.locale(Locale(identifier: "fr_CG")))) FCFA"
    }

    @MainActor private func loadJobs() async {
        guard let catalogue else {
            #if KUTANA_CLOUD_QA && targetEnvironment(simulator)
            jobs = KutanaCatalogueFixtures.jobs
            jobState = .ready
            #endif
            return
        }
        do {
            jobs = try await catalogue.publishedJobs(limit: 50)
            if let contract, !jobs.contains(where: { $0.contract_type == contract }) { self.contract = nil }
            jobState = .ready
        } catch is CancellationError {
            // Tab changes are not catalogue errors.
        } catch {
            if !Task.isCancelled && jobs.isEmpty { jobState = .unavailable }
        }
    }

    @MainActor private func loadListings() async {
        guard let catalogue else {
            #if KUTANA_CLOUD_QA && targetEnvironment(simulator)
            listings = KutanaCatalogueFixtures.listings
            marketState = .ready
            #endif
            return
        }
        do {
            listings = try await catalogue.publishedListings(limit: 50)
            if let category, !listings.contains(where: { $0.category == category }) { self.category = nil }
            marketState = .ready
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled && listings.isEmpty { marketState = .unavailable }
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
