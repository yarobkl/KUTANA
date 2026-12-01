/// Empty means a completed authorized read, not an initial or interrupted load.
enum KutanaQuickInboxFeedback: Equatable {
    case unavailable, loading, failed, empty, rows

    init(canRead: Bool, receivedPage: Bool, loading: Bool, failed: Bool, count: Int) {
        if !canRead { self = .unavailable }
        else if loading { self = .loading }
        else if failed { self = .failed }
        else if !receivedPage { self = .loading }
        else { self = count == 0 ? .empty : .rows }
    }
}
