#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import PhotosUI
import UIKit
import ImageIO

struct KutanaChatProfileAvatar: View {
    let photo: Data?
    let size: CGFloat

    var body: some View {
        Group {
            if let photo, let image = Self.thumbnail(photo, maximum: 160) {
                Image(uiImage: UIImage(cgImage: image)).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable().scaledToFit().foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    nonisolated static func thumbnail(_ data: Data, maximum: Int) -> CGImage? {
        guard !data.isEmpty, data.count <= 12_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let dimensions = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = dimensions[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = dimensions[kCGImagePropertyPixelHeight] as? NSNumber,
              (1...14000).contains(width.intValue), (1...14000).contains(height.intValue),
              width.int64Value * height.int64Value <= 70_000_000 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum
        ] as CFDictionary)
    }

    @MainActor static func encode(_ source: Data) -> Data? {
        guard let decoded = thumbnail(source, maximum: 144) else { return nil }
        let image = UIImage(cgImage: decoded)
        let side: CGFloat = 112
        let ratio = max(side / image.size.width, side / image.size.height)
        let width = image.size.width * ratio, height = image.size.height * ratio
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let square = UIGraphicsImageRenderer(size: .init(width: side, height: side), format: format).image { context in
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(x: (side-width)/2, y: (side-height)/2, width: width, height: height))
        }
        for quality: CGFloat in [0.76, 0.60, 0.44] {
            if let jpeg = square.jpegData(compressionQuality: quality), jpeg.count <= 14_000 {
                return jpeg
            }
        }
        return nil
    }
}

struct KutanaChatProfileEditor: View {
    let transport: KutanaSupabaseChatTransport
    let isCurrent: @MainActor () -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var name = ""
    @State private var photo: Data?
    @State private var item: PhotosPickerItem?
    @State private var busy = true
    @State private var loaded = false
    @State private var shared = false
    @State private var status: String?
    @State private var session: KutanaSupabaseChatTransport.Session?
    @State private var revision = UUID()
    @State private var request: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                KutanaChatProfileAvatar(photo: photo, size: 62)
                TextField("Nom affiché sur KUTANA", text: $name)
                    .textContentType(.nickname)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("kutana-chat-profile-display-name")
                PhotosPicker("Choisir une photo", selection: $item, matching: .images)
                if photo != nil { Button("Retirer la photo") { photo = nil; item = nil } }
            } header: {
                Text("Nom et photo")
            } footer: {
                Text("Les personnes qui ouvrent une discussion depuis ton annonce ou échangent avec toi verront uniquement ce nom et cette photo. Ton compte Apple, ton e-mail et ton numéro ne sont pas partagés.")
            }
            .disabled(!loaded || busy || !isCurrent())
            Section {
                Button("Afficher dans les discussions") { change("save") }
                    .disabled(!loaded || busy || !isCurrent() || cleanName.isEmpty || cleanName.count > 44 ||
                              cleanName.contains("@") || cleanName.rangeOfCharacter(from: .controlCharacters) != nil)
                if shared {
                    Button("Masquer mon profil de discussion", role: .destructive) { change("hide") }
                        .disabled(busy || !isCurrent())
                }
                if !loaded && !busy { Button("Réessayer") { change("self") } }
                if busy { ProgressView() }
                if let status { Text(status).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Mon profil de discussion")
        .onAppear { change("self") }
        .onDisappear { invalidate() }
        .onChange(of: scenePhase) { _, phase in if phase == .active && !isCurrent() { invalidate(); dismiss() } }
        .task(id: item) {
            guard let selected = item, loaded, isCurrent() else { return }
            do {
                guard let data = try await selected.loadTransferable(type: Data.self),
                      !Task.isCancelled, isCurrent() else { return }
                if let encoded = KutanaChatProfileAvatar.encode(data) { photo = encoded; status = nil }
                else { status = "Cette photo ne peut pas être utilisée. Essaie une autre image." }
            } catch {
                if !Task.isCancelled, isCurrent() { status = "Impossible d’ouvrir cette photo." }
            }
        }
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    @MainActor private func change(_ operation: String) {
        guard request == nil, isCurrent() else { return }
        let epoch = revision, alias = cleanName, image = photo
        busy = true
        status = nil
        request = Task { @MainActor in
            defer { if revision == epoch { busy = false; request = nil } }
            do {
                let current: KutanaSupabaseChatTransport.Session
                if let session, session.validUntil > Date().addingTimeInterval(30) { current = session }
                else { current = try await transport.signInSilently() }
                guard !Task.isCancelled, revision == epoch, isCurrent() else { return }
                session = current
                let result = try await transport.chatProfile(operation, name: operation == "save" ? alias : nil,
                                                            avatar: operation == "save" ? image : nil, session: current)
                guard !Task.isCancelled, revision == epoch, isCurrent() else { return }
                loaded = true
                shared = result.displayName != nil
                name = result.displayName ?? ""
                photo = result.avatarJpeg
                if operation == "save" { status = "Ton profil est visible dans les discussions." }
                if operation == "hide" { status = "Ton profil de discussion est masqué." }
            } catch {
                guard !Task.isCancelled, revision == epoch, isCurrent() else { return }
                session = nil
                status = "Action non confirmée. Réessaie dans un instant."
            }
        }
    }

    @MainActor private func invalidate() {
        revision = UUID()
        request?.cancel()
        request = nil
        session = nil
        loaded = false
        shared = false
        name = ""
        photo = nil
        item = nil
    }
}
#endif
