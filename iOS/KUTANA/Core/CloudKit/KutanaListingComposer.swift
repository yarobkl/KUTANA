#if DEBUG || KUTANA_NATIVE_CANDIDATE
import CoreTransferable
import PhotosUI
import UniformTypeIdentifiers
import SwiftUI
import UIKit

/// Composition remains read-only unless an authenticated submission route is supplied.
struct KutanaListingComposer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var price = ""
    @State private var city = ""
    @State private var country = ""
    @State private var district = ""
    @State private var askingLogin = false
    @State private var posting = false
    @State private var posted = false
    @State private var uncertain = false
    @State private var checking = false
    @State private var reference: UUID?
    @State private var scope: String?
    @State private var category = "Électroménager"
    @State private var picked: [PhotosPickerItem] = []
    @State private var photos: [KutanaListingPhotoDraft] = []
    @State private var processing = false
    @State private var photoImport: Task<Void, Never>?
    @State private var photoImportID = UUID()
    @State private var error: String?
    @State private var review: KutanaListingReviewSnapshot?
    let submission: KutanaListingSubmission?
    let auth: KutanaPublicationAuth?
    init(submission: KutanaListingSubmission? = nil, auth: KutanaPublicationAuth? = nil) {
        self.submission = submission; self.auth = auth
    }

    var body: some View {
        NavigationStack {
            Form {
                KutanaPublicationLocation(country: $country, city: $city, district: $district)
                    .disabled(posting || posted || uncertain)
                Section {
                    if !photos.isEmpty {
                        ForEach(photos) { photo in
                            HStack(spacing: 12) {
                                if let image = UIImage(data: photo.thumbnail) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 10))
                                        .accessibilityHidden(true)
                                }
                                let position = (photos.firstIndex(where: { $0.id == photo.id }) ?? 0) + 1
                                Text(position == 1 ? "Photo principale" : "Photo \(position)")
                                    .accessibilityIdentifier("kutana-photo-label-\(photo.id.uuidString)")
                                Spacer()
                                if position != 1 {
                                    Button { makeCover(photo.id) } label: { Image(systemName: "star") }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel("Mettre la photo \(position) en couverture")
                                        .accessibilityIdentifier("kutana-photo-cover-\(photo.id.uuidString)")
                                }
                                Button(role: .destructive) { photos.removeAll { $0.id == photo.id } } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Retirer la photo \(position)")
                                .accessibilityIdentifier("kutana-photo-remove-\(photo.id.uuidString)")
                            }
                        }
                    }
                    if photos.count < KutanaListingPhotoDraft.maximumCount {
                        PhotosPicker(selection: $picked,
                                     maxSelectionCount: KutanaListingPhotoDraft.maximumCount - photos.count,
                                     selectionBehavior: .ordered, matching: .images) {
                            Label("Ajouter des photos", systemImage: "photo.on.rectangle.angled")
                        }
                        .disabled(processing)
                        .accessibilityIdentifier("kutana-add-listing-photos")
                    }
                    if processing { ProgressView("Préparation des photos…") }
                } header: {
                    Text("Photos · \(photos.count)/5")
                } footer: {
                    Text("La photo principale apparaît dans les résultats. Rien n’est envoyé depuis cet aperçu.")
                }
                .disabled(posting || posted || uncertain)
                Section("Ton annonce") {
                    TextField("Titre", text: $title).accessibilityIdentifier("kutana-listing-title")
                    Picker("Catégorie", selection: $category) {
                        ForEach(ListingCategories.all, id: \.self) { Text(ListingCategories.title($0)).tag($0) }
                    }
                    TextField("Prix en FCFA", text: $price).keyboardType(.numberPad)
                        .accessibilityIdentifier("kutana-listing-price")
                    TextField("État, détails et lieu de retrait", text: $description, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("kutana-listing-description")
                }
                .disabled(posting || posted || uncertain)
                KutanaWritingAssistBox(mode: .listing, input: title + "\n" + description) { proposedTitle, proposedText in
                    title = proposedTitle
                    description = proposedText
                }
                .disabled(posting || posted || uncertain)
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section {
                    if posted || posting {
                        KutanaPublicationIndicator(confirmed: posted, checking: checking, title: "Annonce publiée",
                                                   id: "kutana-listing-published")
                    } else if uncertain {
                        KutanaPublicationPendingNotice(check: verify)
                    } else {
                        KutanaPublishPill(title: reference == nil ? "Publier mon annonce" : "Réessayer cette publication",
                                          id: "kutana-review-listing", action: validate)
                            .disabled(processing)
                    }
                    if let auth, askingLogin && !auth.ready() {
                        auth.controls { askingLogin = false }
                    }
                } footer: {
                    Text(auth?.ready() == false
                         ? "Prépare ton brouillon librement. La connexion Apple est nécessaire seulement pour publier."
                         : "Les informations et les photos de ton annonce seront publiques.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Déposer une annonce")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(posted ? "Retour aux annonces" : "Fermer") {
                        if posted, let reference, let scope, scope == auth?.scope() {
                            KutanaCloudPublication.acknowledge(reference, kind: .listing, scope: scope)
                        }
                        dismiss()
                    }.disabled(posting)
                }
            }
            .interactiveDismissDisabled(posting)
            .sheet(item: $review) { snapshot in
                KutanaListingReviewSheet(snapshot: snapshot, submission: submission)
            }
            .kutanaPublicationFeedback(confirmed: posted, kind: .listing, reference: reference, scope: scope, title: "Annonce publiée")
            .task { await loadVisualQAFixturesIfRequested() }
            .task(id: auth?.scope()) {
                guard !posting, !posted, !uncertain, let current = auth?.scope(),
                      let pending = KutanaCloudPublication.pending(kind: .listing, scope: current) else { return }
                reference = pending.id
                scope = current
                uncertain = true
            }
            .onChange(of: picked) { _, selection in
                guard !selection.isEmpty else { return }
                photoImport?.cancel()
                let id = UUID()
                photoImportID = id
                processing = true
                photoImport = Task { await importPhotos(selection, id: id) }
            }
            .onDisappear {
                photoImportID = UUID()
                photoImport?.cancel()
                photoImport = nil
                picked = []
                processing = false
            }
        }
    }

    @MainActor private func loadVisualQAFixturesIfRequested() async {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        let photoIncident = args.contains("-kutanaPublicationUITest") && args.contains("-kutanaPublicationPhotoIncident")
        guard args.contains("-kutanaVisualQA"), photos.isEmpty else { return }
        if photoIncident {
            title = "TEST"
            description = "Ceci est un tst"
            price = "2500"
            city = "Brazzaville"
            country = "CG"
            district = "Moungali"
        } else {
            #if KUTANA_CLOUD_QA
            guard args.contains("-kutanaPhotoFixture") else { return }
            if args.contains("-kutanaPhotoReviewFixture") {
                title = "Réfrigérateur 250 L d’occasion"
                description = "Bon état. À récupérer à Moungali. Exemple de test."
                price = "85000"
                city = "Brazzaville"
                country = "CG"
            }
            #else
            return
            #endif
        }
        let colors: [UIColor] = [.systemBlue, .systemOrange]
        let size = CGSize(width: 128, height: 96)
        let renderer = UIGraphicsImageRenderer(size: size)
        do {
            photos = try colors.enumerated().map { index, color in
                let data = renderer.jpegData(withCompressionQuality: 0.9) {
                    color.setFill()
                    $0.fill(CGRect(origin: .zero, size: size))
                }
                let id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, UInt8(21 + index)))
                return try KutanaListingPhotoDraft(data: data, id: id)
            }
        } catch { self.error = "Impossible de charger les exemples du simulateur." }
        #endif
    }

    private func makeCover(_ id: UUID) {
        if let index = photos.firstIndex(where: { $0.id == id }) {
            let chosen = photos.remove(at: index)
            photos.insert(chosen, at: 0)
        }
    }

    @MainActor private func validate() {
        guard !posting, !posted, !uncertain else { return }
        do {
            let place = PublicationPlace(country: KutanaPublicationLocation.name(for: country), city: city, district: district)
            let draft = try ListingDraftInput(category: category, title: title, description: description,
                                              city: city, price: price, publicLocation: place)
            error = nil
            if let auth, !auth.ready() { askingLogin = true; return }
            askingLogin = false
            let current = auth?.scope()
            if let current, let pending = KutanaCloudPublication.pending(kind: .listing, scope: current),
               reference != pending.id {
                reference = pending.id
                scope = current
                uncertain = true
                return
            }
            guard scope == nil || scope == current else { error = "Reconnecte le même compte pour reprendre."; return }
            let snapshot = KutanaListingReviewSnapshot(id: reference ?? UUID(), input: draft, photos: photos)
            guard let submission else {
                #if KUTANA_CLOUD_QA && targetEnvironment(simulator)
                review = snapshot
                #else
                error = "Connecte-toi avec Apple pour publier."
                #endif
                return
            }
            let isRetry = reference != nil
            reference = snapshot.id
            scope = current
            posting = true
            Task { @MainActor in
                defer { posting = false }
                do {
                    try await submission.send(snapshot)
                    guard auth?.ready() != false, auth?.scope() == current else { dismiss(); return }
                    posted = true
                } catch {
                    let result = KutanaPublicationFormStatus.after(error, retrying: isRetry)
                    self.error = result.message
                    uncertain = result.status == .pending
                    if result.clearReference { reference = nil; scope = nil }
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    @MainActor private func verify() {
        guard uncertain, !posting, let reference, let submission,
              auth?.ready() != false, auth?.scope() == scope else {
            error = "Reconnecte le même compte pour vérifier l’annonce."
            return
        }
        let current = scope
        error = nil
        checking = true
        posting = true
        Task { @MainActor in
            defer { checking = false; posting = false }
            do {
                let result = try await submission.check(reference)
                guard auth?.ready() != false, auth?.scope() == current else { return }
                switch result {
                case .published:
                    uncertain = false
                    posted = true
                case .missing:
                    error = "Annonce introuvable pour l’instant. Tu peux reprendre avec le même brouillon, sans créer de doublon."
                    uncertain = false
                case .unresolved: break
                }
            } catch {
                self.error = "Vérification indisponible. Réessaie quand iCloud est accessible."
            }
        }
    }

    @MainActor private func importPhotos(_ selection: [PhotosPickerItem], id: UUID) async {
        defer {
            if photoImportID == id { picked = []; processing = false; photoImport = nil }
        }
        var failed = 0
        var prepared: [KutanaListingPhotoDraft] = []
        let remaining = max(0, KutanaListingPhotoDraft.maximumCount - photos.count)
        for item in selection.prefix(remaining) {
            do {
                guard let image = try await item.loadTransferable(type: KutanaPickedListingImage.self) else {
                    failed += 1
                    continue
                }
                try Task.checkCancellation()
                guard photoImportID == id else { return }
                prepared.append(image.photo)
            } catch is CancellationError { return }
            catch { failed += 1 }
        }
        guard !Task.isCancelled, photoImportID == id else { return }
        photos.append(contentsOf: prepared.prefix(max(0, KutanaListingPhotoDraft.maximumCount - photos.count)))
        error = failed == 0 ? nil : "Certaines photos n’ont pas pu être ajoutées. Essaie une autre image."
    }
}

private struct KutanaPickedListingImage: Transferable {
    let photo: KutanaListingPhotoDraft

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try Self(photo: KutanaListingPhotoDraft(file: received.file))
        }
    }
}

/// A review represents the exact fields and order visible on screen. Subsequent
/// edits create a different snapshot; drafts are never implicitly published.
struct KutanaListingReviewSnapshot: Identifiable, Sendable {
    let id: UUID
    let input: ListingDraftInput
    let photos: [KutanaListingPhotoDraft]

    init(id: UUID = UUID(), input: ListingDraftInput, photos: [KutanaListingPhotoDraft]) {
        self.id = id
        self.input = input
        self.photos = photos
    }
}

struct KutanaListingSubmission {
    let isTest: Bool
    let send: @MainActor (KutanaListingReviewSnapshot) async throws -> Void
    let check: @MainActor (UUID) async throws -> KutanaCloudPublication.Verification

    init(isTest: Bool,
         send: @escaping @MainActor (KutanaListingReviewSnapshot) async throws -> Void,
         check: @escaping @MainActor (UUID) async throws -> KutanaCloudPublication.Verification = { _ in .unresolved }) {
        self.isTest = isTest
        self.send = send
        self.check = check
    }
}

struct KutanaListingReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: KutanaListingReviewSnapshot
    let submission: KutanaListingSubmission?
    init(snapshot: KutanaListingReviewSnapshot, submission: KutanaListingSubmission? = nil) {
        self.snapshot = snapshot
        self.submission = submission
    }
    @State private var confirm = false
    @State private var state = Submission.idle
    private enum Submission: Equatable { case idle, submitting, confirmed, uncertain }

    var body: some View {
        NavigationStack {
            List {
                if !snapshot.photos.isEmpty {
                    KutanaListingGallery(photos: snapshot.photos.map(\.jpeg))
                        .listRowInsets(.init())
                }
                Section {
                    Text(snapshot.input.p_title).font(.title2.bold())
                    Text("\(snapshot.input.p_price_xaf.formatted(.number.locale(Locale(identifier: "fr_FR")))) FCFA")
                    Text("\(snapshot.input.p_city) · \(snapshot.input.p_category)").foregroundStyle(.secondary)
                    Text(snapshot.input.p_description)
                }
                if !snapshot.photos.isEmpty {
                    Section {
                        Label("\(snapshot.photos.count) photo(s) · la première est la couverture", systemImage: "photo.stack")
                    }
                }
                Section {
                    if let submission {
                        switch state {
                        case .idle:
                            Button(submission.isTest ? "Tester la publication" : "Publier l’annonce") { confirm = true }
                        case .submitting:
                            ProgressView("Vérification de la publication…")
                        case .confirmed:
                            Label(submission.isTest ? "Publication de test confirmée" : "Annonce publiée", systemImage: "checkmark.circle")
                        case .uncertain:
                            Text("Publication non confirmée. Vérifie les annonces avant de réessayer.")
                        }
                        if submission.isTest {
                            Text("Recette uniquement. N’utilise ni annonce réelle ni photo personnelle.").font(.footnote)
                        } else {
                            Text("Le texte et les photos de ton annonce seront publics. Ne joins pas de document personnel.").font(.footnote)
                        }
                    } else {
                        Text("Aperçu uniquement. Connecte-toi avec Apple pour publier.").font(.footnote)
                    }
                }
            }
            .navigationTitle("Aperçu")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(state == .submitting)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(state == .idle ? "Modifier" : "Fermer") { dismiss() }
                        .disabled(state == .submitting)
                }
            }
            .confirmationDialog(submission?.isTest == true ? "Confirmer la publication de test" : "Rendre cette annonce publique ?", isPresented: $confirm, titleVisibility: .visible) {
                Button(submission?.isTest == true ? "Confirmer le test" : "Confirmer la publication") {
                    guard state == .idle, let submission else { return }
                    state = .submitting
                    Task { @MainActor in
                        do {
                            try await submission.send(snapshot)
                            state = .confirmed
                        } catch {
                            state = .uncertain
                        }
                    }
                }
                Button("Annuler", role: .cancel) {}
            }
        }
    }
}

struct KutanaListingGallery: View {
    let photos: [Data]
    @State private var selected = 0
    @State private var fullscreen = false

    var body: some View {
        if !photos.isEmpty {
            pager(tappable: true)
                .frame(height: 260)
                .fullScreenCover(isPresented: $fullscreen) {
                    ZStack(alignment: .topLeading) {
                        Color.black.ignoresSafeArea()
                        pager(tappable: false)
                        Button { fullscreen = false } label: {
                            Image(systemName: "xmark")
                                .font(.headline)
                                .padding(13)
                                .background(.white.opacity(0.18), in: Circle())
                        }
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                        .padding(16)
                        .accessibilityLabel("Fermer l’album")
                        .accessibilityIdentifier("kutana-close-photo-album")
                    }
                    .safeAreaInset(edge: .bottom) {
                        Text("Photo \(selected + 1) sur \(photos.count)")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.bottom, 20)
                    }
                }
        }
    }

    private func pager(tappable: Bool) -> some View {
        TabView(selection: $selected) {
            ForEach(photos.indices, id: \.self) { index in
                if let image = UIImage(data: photos[index]) {
                    if tappable {
                        Button { fullscreen = true } label: { albumImage(image) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Ouvrir la photo \(index + 1) sur \(photos.count)")
                            .accessibilityIdentifier("kutana-open-photo-\(index)")
                            .tag(index)
                    } else {
                        albumImage(image)
                            .accessibilityLabel("Photo \(index + 1) sur \(photos.count)")
                            .tag(index)
                    }
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
    }

    private func albumImage(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
    }
}
#endif
