#if DEBUG
import SwiftUI
import AuthenticationServices

/// Explicit development-only preview. Never selected by a distributed build.
struct KutanaCloudPreview: View {
    @StateObject private var appleSession = KutanaNativeAppleSession()
    @State private var jobs: [JobRecord] = []
    @State private var listings: [ListingRecord] = []
    @State private var status = "Chargement du catalogue…"
    @State private var loading = false
    private let catalogue = KutanaCloudCatalogue()
    private let identity = KutanaCloudIdentity()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(status).font(.footnote)
                    switch appleSession.state {
                    case .signedIn:
                        Button("Déconnecter le compte Apple", action: appleSession.signOut)
                    case .signedOut, .temporarilyUnavailable:
                        SignInWithAppleButton(.signIn, onRequest: { _ in }, onCompletion: appleSession.consume)
                            .frame(height: 44)
                        if appleSession.state == .temporarilyUnavailable {
                            Text("Connexion Apple temporairement indisponible.").font(.footnote)
                        }
                    }
                }
                Section("Offres d’emploi") {
                    ForEach(jobs) { job in
                        VStack(alignment: .leading) { Text(job.title).font(.headline); Text(job.company) }
                    }
                }
                Section("Annonces") {
                    ForEach(listings) { listing in
                        VStack(alignment: .leading) { Text(listing.title).font(.headline); Text(listing.city) }
                    }
                }
            }
            .navigationTitle("KUTANA")
            .refreshable { await load() }
            .task { await load() }
            .task { await appleSession.restore() }
            .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
                appleSession.signOut()
            }
        }
    }

    @MainActor private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            async let availableJobs = catalogue.publishedJobs()
            async let availableListings = catalogue.publishedListings()
            let (newJobs, newListings) = try await (availableJobs, availableListings)
            jobs = newJobs
            listings = newListings
            switch try? await identity.access() {
            case .accountAvailable?: status = "Catalogue CloudKit · iCloud disponible"
            case .browseOnly?: status = "Catalogue CloudKit · consultation sans compte"
            default: status = "Catalogue CloudKit · état du compte iCloud indisponible"
            }
        } catch {
            status = "Le catalogue de développement ne peut pas être chargé."
        }
    }
}
#endif
