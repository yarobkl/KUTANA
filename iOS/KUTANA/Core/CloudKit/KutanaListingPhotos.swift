import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Bounded, metadata-free photos selected for a *public* listing.
/// Never accepts attachment paths from another document or conversation.
struct KutanaListingPhotoDraft: Identifiable, Sendable {
    static let maximumCount = 5
    static let maximumSourceBytes = 30 * 1024 * 1024
    let id: UUID
    let jpeg: Data
    let thumbnail: Data

    enum PhotoError: Error { case unsupported, oversized, encoding }

    /// The Photos transfer URL is valid only during import. Reject oversized sources
    /// without materializing the original in memory, then retain only fresh JPEGs.
    init(file: URL, id: UUID = UUID()) throws {
        try Task.checkCancellation()
        let resource = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard file.isFileURL, resource.isRegularFile == true, let size = resource.fileSize, size > 0 else {
            throw PhotoError.unsupported
        }
        guard size <= Self.maximumSourceBytes else { throw PhotoError.oversized }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(64 * 1024, Self.maximumSourceBytes - data.count + 1)), !chunk.isEmpty {
            try Task.checkCancellation()
            guard data.count + chunk.count <= Self.maximumSourceBytes else { throw PhotoError.oversized }
            data.append(chunk)
        }
        try self.init(data: data, id: id)
    }

    init(data: Data, id: UUID = UUID()) throws {
        guard data.count <= Self.maximumSourceBytes else { throw PhotoError.oversized }
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw PhotoError.unsupported }
        self.id = id
        // Re-encode only decoded pixels, never copy EXIF/GPS/XMP. ImageIO
        // applies the original orientation to the thumbnail pixels.
        jpeg = try Self.encode(source, limit: 1_600, quality: 0.78, maxBytes: 1_500_000)
        try Task.checkCancellation()
        thumbnail = try Self.encode(source, limit: 360, quality: 0.75, maxBytes: 180_000)
    }

    private static func encode(_ source: CGImageSource, limit: Int, quality: Double, maxBytes: Int) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw PhotoError.unsupported
        }
        for compression in [quality, 0.60, 0.43] {
            let bytes = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw PhotoError.encoding
            }
            CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: compression] as CFDictionary)
            if CGImageDestinationFinalize(writer), bytes.length <= maxBytes { return bytes as Data }
        }
        throw PhotoError.oversized
    }
}
