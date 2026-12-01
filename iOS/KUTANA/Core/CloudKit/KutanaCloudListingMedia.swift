import CloudKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum KutanaCloudListingMedia {
    enum MediaError: Error { case tooMany, invalidAsset }
    static let coverKey = "coverPhoto"
    static let countKey = "photoCount"
    static let imageKeys = (1...KutanaListingPhotoDraft.maximumCount).map { "photo\($0)" }

    static let galleryKeys = ["state", "expiresAt", countKey, coverKey] + imageKeys

    /// A missing or unreadable asset cannot hide remaining valid photos.
    /// Keep publication order and use the cover only if there are no originals.
    static func readGallery(from record: CKRecord) throws -> [Data] {
        let count = record[countKey] as? Int ?? 0
        let photos: [Data] = imageKeys.compactMap { key in
            try? read(record[key] as? CKAsset, maximumBytes: 1_500_000)
        }
        if !photos.isEmpty { return photos }
        if let cover = try? read(record[coverKey] as? CKAsset, maximumBytes: 180_000) {
            return [cover]
        }
        if count > 0 || record[coverKey] != nil || imageKeys.contains(where: { record[$0] != nil }) {
            throw MediaError.invalidAsset
        }
        return []
    }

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
        return try validatedJPEG(data, maximumBytes: maximumBytes)
    }

    /// Check the encoded type and dimensions before giving remotely supplied
    /// bytes to UIKit. The native uploader always publishes bounded JPEGs.
    static func validatedJPEG(_ data: Data, maximumBytes: Int) throws -> Data {
        let ceiling = maximumBytes <= 180_000 ? 360 : 1_600
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source), type as String == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              (1...ceiling).contains(width), (1...ceiling).contains(height) else { throw MediaError.invalidAsset }
        return data
    }
}
