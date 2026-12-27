import Foundation

public struct ThemeLibrary {
    public private(set) var themes: [ThemeManifest]
    private let location: URL

    public init(location: URL) throws {
        self.location = location
        do {
            themes = try JSONDecoder().decode([ThemeManifest].self, from: Data(contentsOf: location))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            themes = []
        }
    }

    public mutating func install(_ theme: ThemeManifest) throws {
        try install([theme])
    }

    public mutating func install(_ batch: [ThemeManifest]) throws {
        guard !batch.isEmpty else { return }
        var seen = Set<UUID>()
        let newest = batch.reversed().filter { seen.insert($0.id).inserted }.reversed()
        try commit(themes.filter { !seen.contains($0.id) } + newest)
    }

    public mutating func remove(_ id: UUID) throws {
        try commit(themes.filter { $0.id != id })
    }

    private mutating func commit(_ updated: [ThemeManifest]) throws {
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: location, options: .atomic)
        themes = updated
    }
}
