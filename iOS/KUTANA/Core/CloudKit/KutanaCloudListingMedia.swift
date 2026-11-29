import CloudKit
import Foundation

enum KutanaCloudListingMedia {
    enum MediaError: Error { case tooMany, invalidAsset }
    static let coverKey = "coverPhoto"
    static let countKey = "photoCount"
    static let imageKeys = (1...KutanaListingPhotoDraft.maximumCount).map { "photo\($0)" }

    /// The caller must keep this scope open until CloudKit finishes reading.
    /// These are fresh encodes, not URLs to the original device photos.
    static func prepare(_ photos: [KutanaListingPhotoDraft], for record: CKRecord) throws -> URL? {
        guard photos.count <= imageKeys.count else { throw MediaError.tooMany }
        guard let cover = photos.first else { return nil }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kutana-listing-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try write(cover.thumbnail, key: coverKey, in: directory, into: record)
            for (key, photo) in zip(imageKeys, photos) { try write(photo.jpeg, key: key, in: directory, into: record) }
            record[countKey] = NSNumber(value: photos.count)
            return directory
        } catch {
            remove(directory)
            throw error
        }
    }

    private static func write(_ data: Data, key: String, in directory: URL, into record: CKRecord) throws {
        let file = directory.appendingPathComponent(key + ".jpg")
        try data.write(to: file, options: .atomic)
        record[key] = CKAsset(fileURL: file)
    }

    static func remove(_ directory: URL?) {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    static func read(_ asset: CKAsset?, maximumBytes: Int) throws -> Data? {
        guard let asset else { return nil }
        guard let url = asset.fileURL, url.isFileURL else { throw MediaError.invalidAsset }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= maximumBytes
        else { throw MediaError.invalidAsset }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty, data.count <= maximumBytes else { throw MediaError.invalidAsset }
        return data
    }
}
