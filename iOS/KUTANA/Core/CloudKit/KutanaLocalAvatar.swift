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

/// Optional, private profile. Uses the existing Apple-identity key and keeps
/// legacy JPEGs readable until the profile is first explicitly saved.
struct KutanaLocalProfile: Equatable {
    var givenName = ""
    var familyName = ""
    var photo: Data?

    var displayName: String {
        [givenName, familyName].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

extension KutanaLocalAvatar {
    enum ProfileError: Error { case invalidName, incompleteName, invalidFile }

    private struct ProfileFile: Codable {
        let givenName: String
        let familyName: String
        let photo: Data?
        let preventAppleNamePrefill: Bool?
    }

    private func profileFile(for key: String) throws -> URL {
        try url(for: key).deletingPathExtension().appendingPathExtension("profile-v1.json")
    }

    static func validatedNames(given: String, family: String) throws -> (String, String) {
        func clean(_ input: String) throws -> String {
            guard input.utf8.count <= 512,
                  input.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                throw ProfileError.invalidName
            }
            let value = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard value.count <= 80 else { throw ProfileError.invalidName }
            return value
        }
        let first = try clean(given)
        let last = try clean(family)
        guard first.isEmpty == last.isEmpty else { throw ProfileError.incompleteName }
        return (first, last)
    }

    func loadProfile(for key: String) throws -> KutanaLocalProfile {
        guard let value = try readProfileFile(for: key) else {
            // A bad legacy JPEG must not prevent editing the name or replacing the photo.
            return KutanaLocalProfile(photo: try? load(for: key))
        }
        let names = try Self.validatedNames(given: value.givenName, family: value.familyName)
        if let photo = value.photo, !(1...Self.maximumSize).contains(photo.count) {
            throw StoreError.tooLarge
        }
        return KutanaLocalProfile(givenName: names.0, familyName: names.1, photo: value.photo)
    }

    private func readProfileFile(for key: String) throws -> ProfileFile? {
        let file = try profileFile(for: key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let metadata = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard metadata.isRegularFile == true, let size = metadata.fileSize,
              (1...250_000).contains(size) else { throw ProfileError.invalidFile }
        return try JSONDecoder().decode(ProfileFile.self, from: Data(contentsOf: file))
    }

    func prefillAppleName(_ name: PersonNameComponents, for key: String) throws {
        guard let first = name.givenName, let last = name.familyName else { return }
        let names = try Self.validatedNames(given: first, family: last)
        guard !names.0.isEmpty, !names.1.isEmpty,
              try readProfileFile(for: key)?.preventAppleNamePrefill != true else { return }
        var current = try loadProfile(for: key)
        guard current.displayName.isEmpty else { return }
        current.givenName = names.0
        current.familyName = names.1
        try saveProfile(current, for: key)
    }

    @discardableResult
    func saveProfile(_ profile: KutanaLocalProfile, for key: String) throws -> KutanaLocalProfile {
        let file = try profileFile(for: key)
        let names = try Self.validatedNames(given: profile.givenName, family: profile.familyName)
        if let photo = profile.photo, !(1...Self.maximumSize).contains(photo.count) {
            throw StoreError.tooLarge
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let previous = try readProfileFile(for: key)
        let cleared = names.0.isEmpty && (previous?.preventAppleNamePrefill == true || !(previous?.givenName ?? "").isEmpty)
        let data = try encoder.encode(ProfileFile(givenName: names.0, familyName: names.1, photo: profile.photo,
                                                       preventAppleNamePrefill: cleared ? true : nil))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        // The new file is authoritative, including when the photo was removed.
        try? remove(for: key)
        return KutanaLocalProfile(givenName: names.0, familyName: names.1, photo: profile.photo)
    }
}
