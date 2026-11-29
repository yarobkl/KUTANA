#if DEBUG || KUTANA_NATIVE_CANDIDATE
import PhotosUI
import SwiftUI
import UIKit

struct KutanaAvatarEditor: View {
    let profileKey: String
    let isActive: @MainActor () -> Bool
    @State private var photo: Data?
    @State private var selected: PhotosPickerItem?
    @State private var working = false
    @State private var notice: String?

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Group {
                if let photo, let image = UIImage(data: photo) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable().scaledToFit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                PhotosPicker(selection: $selected, matching: .images) {
                    Text(photo == nil ? "Ajouter une photo de profil" : "Modifier la photo de profil")
                }
                .accessibilityIdentifier("kutana-profile-photo-picker")
                .disabled(working)
                if photo != nil {
                    Button("Retirer la photo", role: .destructive, action: remove)
                        .buttonStyle(.borderless)
                        .disabled(working)
                }
                if working { ProgressView("Préparation…") }
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .task(id: profileKey) {
            do { photo = try KutanaLocalAvatar.system().load(for: profileKey) }
            catch { notice = "La photo de profil est indisponible." }
        }
        .onChange(of: selected) { _, next in
            guard let next else { return }
            working = true
            Task { await importPhoto(next) }
        }
    }

    @MainActor private func importPhoto(_ item: PhotosPickerItem) async {
        defer { working = false; selected = nil }
        do {
            guard let input = try await item.loadTransferable(type: Data.self) else {
                notice = "Cette image n’est pas disponible."
                return
            }
            let prepared = try await Task.detached(priority: .userInitiated) {
                try KutanaListingPhotoDraft(data: input).thumbnail
            }.value
            guard isActive() else { return }
            try KutanaLocalAvatar.system().save(prepared, for: profileKey)
            photo = prepared
            notice = nil
        } catch {
            notice = "Impossible d’utiliser cette image. Tu peux en choisir une autre."
        }
    }

    @MainActor private func remove() {
        guard isActive() else { return }
        do {
            try KutanaLocalAvatar.system().remove(for: profileKey)
            photo = nil
            notice = nil
        } catch { notice = "La photo n’a pas pu être retirée." }
    }
}
#endif
