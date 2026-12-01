#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit

struct KutanaListingCover: View {
    let catalogue: KutanaCloudCatalogue?
    let id: UUID?
    let icon: String
    let market: Bool
    @State private var loaded: (id: UUID, image: UIImage)?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: market ? 14 : 10).fill(Color.primary.opacity(0.07))
            if let loaded, loaded.id == id {
                Image(uiImage: loaded.image).resizable().scaledToFill()
            } else if let id, let bytes = catalogue?.readyListingCover(id: id),
                      let image = UIImage(data: bytes) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if id == nil {
                Image(systemName: icon)
                    .font(market ? .title3.weight(.medium) : .body.weight(.medium))
                    .foregroundStyle(market ? Color.primary : Color.secondary)
            }
        }
        .frame(width: market ? 54 : 38, height: market ? 54 : 38)
        .clipShape(RoundedRectangle(cornerRadius: market ? 14 : 10))
        .task(id: id, priority: .userInitiated) {
            guard let id, let catalogue else { return }
            if loaded?.id != id { loaded = nil }
            do {
                let bytes = try await catalogue.listingCover(id: id)
                try Task.checkCancellation()
                loaded = bytes.flatMap { UIImage(data: $0) }.map { (id, $0) }
            } catch {
                guard !Task.isCancelled else { return }
                // A failed refresh is not a confirmed removal. Keep only a
                // same-ID image whose verified public cache entry is still valid.
                if loaded?.id != id || catalogue.readyListingCover(id: id) == nil {
                    loaded = nil
                }
            }
        }
    }
}

/// Lives on the detail route, above the List's virtualized photo row.
@MainActor
struct KutanaDetailGalleryHost<Content: View>: View {
    let id: UUID
    let loader: (@MainActor () async throws -> [Data])?
    let content: (KutanaDetailGalleryModel) -> Content
    @StateObject private var model = KutanaDetailGalleryModel()

    init(id: UUID, loader: (@MainActor () async throws -> [Data])?,
         @ViewBuilder content: @escaping (KutanaDetailGalleryModel) -> Content) {
        self.id = id
        self.loader = loader
        self.content = content
    }

    var body: some View {
        let request = KutanaDetailGalleryModel.Request(id: id, attempt: model.attempt)
        content(model)
            .task(id: loader == nil ? nil : request) {
                guard let loader else { return }
                await model.load(request, using: loader)
            }
    }
}

@MainActor
final class KutanaDetailGalleryModel: ObservableObject {
    enum Phase { case loading, empty, available([Data]), failed }
    struct Request: Equatable {
        let id: UUID
        let attempt: UUID
    }

    @Published private var state: (request: Request, phase: Phase)?
    @Published private(set) var attempt = UUID()

    func phase(for id: UUID) -> Phase {
        guard let state, state.request == Request(id: id, attempt: attempt) else { return .loading }
        return state.phase
    }

    func retry() { attempt = UUID() }

    func load(_ request: Request, using loader: @MainActor () async throws -> [Data]) async {
        if let state, state.request == request {
            if case .loading = state.phase {} else { return }
        }
        state = (request, .loading)
        do {
            let photos = try await loader()
            try Task.checkCancellation()
            guard state?.request == request, attempt == request.attempt else { return }
            state = (request, photos.isEmpty ? .empty : .available(photos))
        } catch {
            guard !Task.isCancelled, state?.request == request, attempt == request.attempt else { return }
            state = (request, .failed)
        }
    }
}

@MainActor
struct KutanaPublishedListingGallery: View {
    @ObservedObject var model: KutanaDetailGalleryModel
    let id: UUID
    let cachedCover: @MainActor () async -> Data?

    var body: some View {
        Group {
            switch model.phase(for: id) {
            case .available(let photos):
                KutanaListingGallery(photos: photos)
            case .loading:
                KutanaGalleryLoadingPlaceholder(id: id, cachedCover: cachedCover)
            case .empty:
                Label("Aucune photo disponible", systemImage: "photo")
                    .accessibilityIdentifier("kutana-listing-gallery-empty")
                    .foregroundStyle(.secondary)
            case .failed:
                Button("Recharger les photos") { model.retry() }
                    .padding()
            }
        }
    }
}

@MainActor
private struct KutanaGalleryLoadingPlaceholder: View {
    let id: UUID
    let cachedCover: @MainActor () async -> Data?
    @State private var cover: (id: UUID, image: UIImage)?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let cover, cover.id == id {
                Color.black
                Image(uiImage: cover.image)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            } else {
                Color.secondary.opacity(0.10)
                Image(systemName: "photo")
                    .font(.largeTitle).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            ProgressView("Chargement des photos…")
                .font(.footnote)
                .padding(9)
                .background(.regularMaterial, in: Capsule())
                .padding(12)
                .accessibilityIdentifier("kutana-listing-gallery-loading")
        }
        .frame(height: 260)
        .clipped()
        .task(id: id, priority: .userInitiated) {
            let bytes = await cachedCover()
            guard !Task.isCancelled else { return }
            cover = bytes.flatMap { UIImage(data: $0) }.map { (id, $0) }
        }
    }
}
#endif
