#if DEBUG || KUTANA_NATIVE_CANDIDATE
import PhotosUI
import SwiftUI
import UIKit

struct KutanaProfileRow: View {
    let profileKey: String
    let store: () throws -> KutanaLocalAvatar
    let isActive: @MainActor () -> Bool
    @State private var profile: KutanaLocalProfile?
    @State private var failed = false

    init(profileKey: String, store: @escaping () throws -> KutanaLocalAvatar = { try KutanaLocalAvatar.system() },
         isActive: @escaping @MainActor () -> Bool) {
        self.profileKey = profileKey
        self.store = store
        self.isActive = isActive
    }

    var body: some View {
        Group {
            if let profile {
                NavigationLink {
                    KutanaProfileEditor(profile: profile) { draft in
                        guard isActive() else { throw CocoaError(.userCancelled) }
                        self.profile = try store().saveProfile(draft, for: profileKey)
                    }
                } label: {
                    HStack(spacing: 14) {
                        KutanaProfilePortrait(photo: profile.photo, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.displayName.isEmpty ? "Mon profil" : profile.displayName)
                                .font(.headline)
                            Text(profile.displayName.isEmpty ? "Compléter mon profil" : "Modifier mon profil")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityLabel(profile.displayName.isEmpty ? "Compléter mon profil" : "Modifier mon profil")
                .accessibilityValue(profile.displayName)
                .accessibilityIdentifier("kutana-edit-profile")
            } else if failed {
                Button("Réessayer de charger mon profil", action: load)
            } else {
                ProgressView("Chargement du profil…")
            }
        }
        .task(id: profileKey) { load() }
    }

    @MainActor private func load() {
        do {
            profile = try store().loadProfile(for: profileKey)
            failed = false
        } catch {
            failed = true
        }
    }
}

private struct KutanaProfilePortrait: View {
    let photo: Data?
    let size: CGFloat

    var body: some View {
        Group {
            if let photo, let image = UIImage(data: photo) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

private struct KutanaProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: KutanaLocalProfile
    @State private var selected: PhotosPickerItem?
    @State private var working = false
    @State private var notice: String?
    let save: @MainActor (KutanaLocalProfile) throws -> Void

    init(profile: KutanaLocalProfile, save: @escaping @MainActor (KutanaLocalProfile) throws -> Void) {
        _draft = State(initialValue: profile)
        self.save = save
    }

    var body: some View {
        Form {
            Section("Identité") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Prénom(s)").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Prénom(s)", text: $draft.givenName)
                        .textContentType(.givenName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("kutana-profile-given-name")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nom de famille").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Nom de famille", text: $draft.familyName)
                        .textContentType(.familyName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("kutana-profile-family-name")
                }
            }
            Section {
                HStack(spacing: 16) {
                    KutanaProfilePortrait(photo: draft.photo, size: 62)
                    PhotosPicker(selection: $selected, matching: .images) {
                        Text(draft.photo == nil ? "Ajouter une photo de profil" : "Modifier la photo de profil")
                    }
                    .accessibilityIdentifier("kutana-profile-photo-picker")
                    .disabled(working)
                }
                if draft.photo != nil {
                    Button("Retirer la photo", role: .destructive) {
                        draft.photo = nil
                        notice = nil
                    }
                    .accessibilityIdentifier("kutana-profile-remove-photo")
                    .disabled(working)
                }
                if working { ProgressView("Préparation de la photo…") }
            } header: {
                Text("Photo de profil")
            } footer: {
                Text("Ton nom et ta photo restent sur cet iPhone. Ils ne sont pas publiés dans tes annonces.")
            }
        }
        .navigationTitle("Modifier mon profil")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Enregistrer", action: commit)
                    .accessibilityIdentifier("kutana-save-profile")
                    .disabled(working)
            }
        }
        .task(id: selected) {
            guard let selected else { return }
            await importPhoto(selected)
        }
        .alert("Profil", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: { Text(notice ?? "") }
    }

    @MainActor private func commit() {
        do {
            try save(draft)
            dismiss()
        } catch KutanaLocalAvatar.ProfileError.incompleteName {
            notice = "Renseigne ton prénom et ton nom, ou laisse les deux champs vides."
        } catch KutanaLocalAvatar.ProfileError.invalidName {
            notice = "Utilise au maximum 80 caractères par champ, sans retour à la ligne."
        } catch {
            notice = "Tes modifications n’ont pas été enregistrées. Réessaie."
        }
    }

    @MainActor private func importPhoto(_ item: PhotosPickerItem) async {
        working = true
        defer {
            if !Task.isCancelled { working = false; selected = nil }
        }
        do {
            guard let input = try await item.loadTransferable(type: Data.self) else {
                if !Task.isCancelled { notice = "Cette image n’est pas disponible." }
                return
            }
            let prepared = try await Task.detached(priority: .userInitiated) {
                try KutanaListingPhotoDraft(data: input).thumbnail
            }.value
            try Task.checkCancellation()
            draft.photo = prepared
        } catch {
            if !Task.isCancelled { notice = "Impossible d’utiliser cette image. Tu peux en choisir une autre." }
        }
    }
}
#endif
