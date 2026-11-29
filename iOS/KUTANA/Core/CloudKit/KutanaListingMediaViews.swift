#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit

struct KutanaListingCover: View {
    let catalogue: KutanaCloudCatalogue?
    let id: UUID?
    let icon: String
    let market: Bool
    @State private var bytes: Data?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: market ? 14 : 10).fill(Color.primary.opacity(0.07))
            if let bytes, let image = UIImage(data: bytes) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: icon)
                    .font(market ? .title3.weight(.medium) : .body.weight(.medium))
                    .foregroundStyle(market ? Color.primary : Color.secondary)
            }
        }
        .frame(width: market ? 54 : 38, height: market ? 54 : 38)
        .clipShape(RoundedRectangle(cornerRadius: market ? 14 : 10))
        .task(id: id) {
            bytes = nil
            guard let id, let catalogue else { return }
            let loaded = try? await catalogue.listingCover(id: id)
            if !Task.isCancelled { bytes = loaded }
        }
    }
}

struct KutanaPublishedListingGallery: View {
    let catalogue: KutanaCloudCatalogue
    let id: UUID
    @State private var photos: [Data] = []
    @State private var loading = true

    var body: some View {
        Group {
            if !photos.isEmpty {
                KutanaListingGallery(photos: photos)
            } else if loading {
                ProgressView("Chargement des photos…").padding()
            } else {
                Button("Recharger les photos") { Task { await load() } }
                    .padding()
            }
        }
        .task(id: id) { await load() }
    }

    @MainActor private func load() async {
        loading = true
        let loaded = try? await catalogue.listingGallery(id: id)
        guard !Task.isCancelled else { return }
        photos = loaded ?? []
        loading = false
    }
}
#endif
