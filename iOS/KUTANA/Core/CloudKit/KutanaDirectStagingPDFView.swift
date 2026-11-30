#if KUTANA_DIRECT_CHAT_STAGING && os(iOS)
import PDFKit
import UIKit

/// Prototype detached from production. The caller attaches it only to an
/// authorized private reader. Signal a visible PDFKit draw, never acquisition
/// of the URL or creation/mounting of the PDFDocument.
final class KutanaDirectStagingPDFView: PDFView {
    // Supplied by the private reader after its account + ACL checks.
    var routeIsCurrent: () -> Bool = { false }
    var onRenderedVisiblePage: ((Int) -> Void)?
    private var alreadyObserved = false

    override func draw(_ page: PDFPage, to context: CGContext) {
        super.draw(page, to: context)
        guard !alreadyObserved, let document, document.pageCount > 0 else { return }
        let index = document.index(for: page)
        guard index >= 0, index < document.pageCount else { return }

        // Report after PDFKit hands the rendered frame back to UIKit. Do not
        // signal again for zoom, redraw, or paging; the broker also deduplicates.
        DispatchQueue.main.async { [weak self, weak document] in
            guard let self, let document, self.document === document, !self.alreadyObserved,
                  self.routeIsCurrent(), self.visibleOnActiveWindow(),
                  self.visiblePages.contains(where: { document.index(for: $0) == index }) else { return }
            self.alreadyObserved = true
            self.onRenderedVisiblePage?(index)
        }
    }

    private func visibleOnActiveWindow() -> Bool {
        guard let window, window.isKeyWindow, window.windowScene?.activationState == .foregroundActive,
              !bounds.isEmpty else { return false }
        var view: UIView? = self
        var rectangle = convert(bounds, to: window).intersection(window.bounds)
        while let ancestor = view {
            guard !ancestor.isHidden, ancestor.alpha > 0.01 else { return false }
            if ancestor.clipsToBounds { rectangle = rectangle.intersection(ancestor.convert(ancestor.bounds, to: window)) }
            view = ancestor.superview
        }
        return !rectangle.isNull && !rectangle.isEmpty
    }
}
#endif
