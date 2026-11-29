import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Bounded, metadata-free photos selected for a *public* listing.
/// Never accepts attachment paths from another document or conversation.
struct KutanaListingPhotoDraft: Identifiable, Sendable {
    static let maximumCount = 5
    let id: UUID
    let jpeg: Data
    let thumbnail: Data

    enum PhotoError: Error { case unsupported, oversized, encoding }

    init(data: Data, id: UUID = UUID()) throws {
        guard data.count <= 30 * 1024 * 1024 else { throw PhotoError.oversized }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw PhotoError.unsupported }
        self.id = id
        // Re-encode only decoded pixels, never copy EXIF/GPS/XMP. ImageIO
        // applies the original orientation to the thumbnail pixels.
        jpeg = try Self.encode(source, limit: 1_600, quality: 0.78, maxBytes: 1_500_000)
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
