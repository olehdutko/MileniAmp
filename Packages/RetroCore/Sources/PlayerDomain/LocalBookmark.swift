import Foundation

public final class LocalFileAccess: Sendable {
    public let url: URL
    private let hasScope: Bool
    private let parentAccess: LocalFileAccess?

    public init(selectedURL: URL) {
        url = selectedURL
        parentAccess = nil
        hasScope = selectedURL.startAccessingSecurityScopedResource()
    }

    fileprivate init(resolvedURL: URL, requiresSecurityScope: Bool) throws {
        url = resolvedURL
        parentAccess = nil
        let started = requiresSecurityScope && resolvedURL.startAccessingSecurityScopedResource()
        guard !requiresSecurityScope || started else { throw CocoaError(.fileReadNoPermission) }
        hasScope = started
    }

    fileprivate init(fileURL: URL, parent: LocalFileAccess) {
        url = fileURL
        parentAccess = parent
        hasScope = false
    }

    public static func openBookmark(_ bookmark: Data, scoped: Bool) throws -> LocalFileAccess {
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        if scoped { options.insert(.withSecurityScope) }
        var stale = false
        let candidate = try URL(resolvingBookmarkData: bookmark, options: options,
                                relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, candidate.isFileURL else { throw CocoaError(.fileReadNoSuchFile) }
        return try LocalFileAccess(resolvedURL: candidate, requiresSecurityScope: scoped)
    }

    public func makeBookmark(readOnlySecurityScope: Bool) throws -> Data {
        let options: URL.BookmarkCreationOptions = readOnlySecurityScope
            ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withoutImplicitSecurityScope]
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    deinit {
        if hasScope { url.stopAccessingSecurityScopedResource() }
    }
}

public struct CueFolderAccess: Codable, Equatable, Sendable {
    public let bookmark: Data
    public let relativePath: String

    public init(bookmark: Data, relativePath: String) {
        self.bookmark = bookmark
        self.relativePath = relativePath
    }

    fileprivate func open() throws -> LocalFileAccess {
        let parent = try LocalFileAccess.openBookmark(bookmark, scoped: true)
        let root = parent.url.resolvingSymlinksInPath().standardizedFileURL
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let file = root.appendingPathComponent(relativePath).resolvingSymlinksInPath().standardizedFileURL
        guard file.pathComponents.count > root.pathComponents.count,
              file.pathComponents.starts(with: root.pathComponents) else { throw CocoaError(.fileReadNoPermission) }
        return LocalFileAccess(fileURL: file, parent: parent)
    }
}

public extension QueueEntry {
    static func selectedFile(_ url: URL, id: UUID = UUID(), title: String? = nil,
                             duration: TimeInterval? = nil, isUnavailable: Bool = false,
                             readOnlySecurityScope: Bool = false) -> QueueEntry {
        let access = LocalFileAccess(selectedURL: url)
        let bookmark = try? access.makeBookmark(readOnlySecurityScope: readOnlySecurityScope)
        return QueueEntry(id: id, url: url, title: title, duration: duration,
                          isUnavailable: isUnavailable, bookmark: bookmark,
                          bookmarkHasSecurityScope: readOnlySecurityScope && bookmark != nil ? true : nil)
    }

    var hasDirectCueAccess: Bool {
        cueTrack != nil && url.isFileURL && FileManager.default.isReadableFile(atPath: url.path)
    }

    func openPlaybackAccess() throws -> LocalFileAccess {
        do {
            return try openSavedAccess()
        } catch {
            // A CUE source may already be readable under the app's Music entitlement.
            guard hasDirectCueAccess else { throw error }
            return try LocalFileAccess(resolvedURL: url, requiresSecurityScope: false)
        }
    }

    private func openSavedAccess() throws -> LocalFileAccess {
        if let cueFolderAccess { return try cueFolderAccess.open() }
        if !requiresBookmark, bookmarkHasSecurityScope != true {
            return LocalFileAccess(selectedURL: url)
        }
        guard let bookmark else { throw CocoaError(.fileReadNoSuchFile) }
        return try LocalFileAccess.openBookmark(bookmark, scoped: bookmarkHasSecurityScope == true)
    }
}
