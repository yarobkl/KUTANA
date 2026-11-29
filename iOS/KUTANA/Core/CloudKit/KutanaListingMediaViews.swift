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
    private enum Phase {
        case loading, empty, available([Data]), failed
    }

    private struct Request: Equatable {
        let id: UUID
        let attempt: UUID
    }

    @State private var phase: Phase = .loading
    @State private var attempt = UUID()

    var body: some View {
        Group {
            switch phase {
            case .available(let photos):
                KutanaListingGallery(photos: photos)
            case .loading:
                ProgressView("Chargement des photos…").padding()
            case .empty:
                Label("Aucune photo disponible", systemImage: "photo")
                    .foregroundStyle(.secondary)
            case .failed:
                Button("Recharger les photos") { attempt = UUID() }
                    .padding()
            }
        }
        .task(id: Request(id: id, attempt: attempt)) { await load() }
    }

    @MainActor private func load() async {
        phase = .loading
        do {
            let photos = try await catalogue.listingGallery(id: id)
            try Task.checkCancellation()
            phase = photos.isEmpty ? .empty : .available(photos)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
    }
}
#endif
