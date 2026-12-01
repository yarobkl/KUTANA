@main
struct QuickInboxFeedbackSmoke {
    static func main() {
        typealias Status = KutanaQuickInboxFeedback
        precondition(Status(canRead: true, receivedPage: false, loading: false, failed: false, count: 0) == .loading)
        precondition(Status(canRead: true, receivedPage: false, loading: false, failed: true, count: 0) == .failed)
        precondition(Status(canRead: false, receivedPage: true, loading: false, failed: false, count: 1) == .unavailable)
        precondition(Status(canRead: true, receivedPage: true, loading: true, failed: false, count: 0) == .loading)
        precondition(Status(canRead: true, receivedPage: true, loading: false, failed: false, count: 0) == .empty)
        precondition(Status(canRead: true, receivedPage: true, loading: false, failed: false, count: 2) == .rows)
    }
}
