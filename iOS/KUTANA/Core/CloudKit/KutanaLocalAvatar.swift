import CryptoKit
import Foundation

/// Device-local profile photo, scoped to the active Apple identity. Nothing
/// here syncs or publishes an account photo.
struct KutanaLocalAvatar {
    let directory: URL
    private static let maximumSize = 180_000

    static func system() throws -> KutanaLocalAvatar {
        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
        return KutanaLocalAvatar(directory: support.appendingPathComponent("KutanaPrivateAvatars", isDirectory: true))
    }

    static func key(for appleIdentifier: String) -> String {
        let digest = SHA256.hash(data: Data(("KUTANA.Avatar.v1:" + appleIdentifier).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    enum StoreError: Error { case invalidKey, tooLarge }

    private func url(for key: String) throws -> URL {
        let allowed = Set("0123456789abcdef")
        guard key.count == 64, key.allSatisfy(allowed.contains) else { throw StoreError.invalidKey }
        return directory.appendingPathComponent(key).appendingPathExtension("jpg")
    }

    func load(for key: String) throws -> Data? {
        let file = try url(for: key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let metadata = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard metadata.isRegularFile == true,
              let size = metadata.fileSize, (1...Self.maximumSize).contains(size) else { throw StoreError.tooLarge }
        return try Data(contentsOf: file)
    }

    func save(_ thumbnail: Data, for key: String) throws {
        let file = try url(for: key)
        guard (1...Self.maximumSize).contains(thumbnail.count) else { throw StoreError.tooLarge }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try thumbnail.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try thumbnail.write(to: file, options: .atomic)
        #endif
    }

    func remove(for key: String) throws {
        let file = try url(for: key)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
