import Foundation

public final class LocalFileAccess: Sendable {
    public let url: URL
    private let hasScope: Bool

    public init(selectedURL: URL) {
        url = selectedURL
        hasScope = selectedURL.startAccessingSecurityScopedResource()
    }

    fileprivate init(resolvedURL: URL, requiresSecurityScope: Bool) throws {
        url = resolvedURL
        let started = requiresSecurityScope && resolvedURL.startAccessingSecurityScopedResource()
        guard !requiresSecurityScope || started else { throw CocoaError(.fileReadNoPermission) }
        hasScope = started
    }

    deinit {
        if hasScope { url.stopAccessingSecurityScopedResource() }
    }
}

public extension QueueEntry {
    static func selectedFile(_ url: URL, id: UUID = UUID(), title: String? = nil,
                             duration: TimeInterval? = nil, isUnavailable: Bool = false,
                             readOnlySecurityScope: Bool = false) -> QueueEntry {
        let access = LocalFileAccess(selectedURL: url)
        let options: URL.BookmarkCreationOptions = readOnlySecurityScope
            ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
            : [.withoutImplicitSecurityScope]
        let bookmark = withExtendedLifetime(access) {
            try? access.url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return QueueEntry(id: id, url: url, title: title, duration: duration,
                          isUnavailable: isUnavailable, bookmark: bookmark,
                          bookmarkHasSecurityScope: readOnlySecurityScope && bookmark != nil ? true : nil)
    }

    func openPlaybackAccess() throws -> LocalFileAccess {
        if !requiresBookmark, bookmarkHasSecurityScope != true {
            return LocalFileAccess(selectedURL: url)
        }
        guard let bookmark else { throw CocoaError(.fileReadNoSuchFile) }
        let scoped = bookmarkHasSecurityScope == true
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        if scoped { options.insert(.withSecurityScope) }
        var stale = false
        let candidate = try URL(resolvingBookmarkData: bookmark, options: options,
                                relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, candidate.isFileURL else { throw CocoaError(.fileReadNoSuchFile) }
        return try LocalFileAccess(resolvedURL: candidate, requiresSecurityScope: scoped)
    }
}
