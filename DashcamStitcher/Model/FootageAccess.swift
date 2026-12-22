import Foundation

/// Remembers permission to read a card or folder between launches.
enum FootageAccess {
    static func bookmark(for url: URL) throws -> Data {
        #if os(macOS)
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        #else
        try url.bookmarkData()
        #endif
    }

    /// Finds the item again and opens access to it. Returns nil when it isn't connected.
    static func open(_ bookmark: Data) -> URL? {
        var isStale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
        #else
        let options: URL.BookmarkResolutionOptions = [.withoutUI]
        #endif
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: options, bookmarkDataIsStale: &isStale)
        else { return nil }
        // Access lasts until the app quits, because the player reads the footage at any time.
        _ = url.startAccessingSecurityScopedResource()
        return (try? url.checkResourceIsReachable()) == true ? url : nil
    }
}
