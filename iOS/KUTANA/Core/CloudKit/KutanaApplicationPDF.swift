import Foundation
import PDFKit

/// Immutable CV preview for a future explicitly confirmed private application.
/// This value does not save, upload, log or cache any document bytes.
struct KutanaApplicationPDF: Sendable {
    static let maximumBytes = 8 * 1024 * 1024
    static let maximumPages = 15

    enum Rejection: Error, Equatable {
        case empty, tooLarge, invalidPDF, lockedPDF, pageLimit
    }

    let bytes: Data
    let pageCount: Int

    init(bytes: Data) throws {
        guard !bytes.isEmpty else { throw Rejection.empty }
        guard bytes.count <= Self.maximumBytes else { throw Rejection.tooLarge }
        guard bytes.starts(with: "%PDF-".utf8),
              let document = PDFDocument(data: bytes) else { throw Rejection.invalidPDF }
        guard !document.isEncrypted, !document.isLocked else { throw Rejection.lockedPDF }
        guard document.pageCount > 0 else { throw Rejection.invalidPDF }
        guard document.pageCount <= Self.maximumPages else { throw Rejection.pageLimit }
        self.bytes = bytes
        self.pageCount = document.pageCount
    }
}
