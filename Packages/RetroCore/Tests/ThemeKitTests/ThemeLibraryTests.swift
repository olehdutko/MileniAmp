import Foundation
import Testing
import ThemeKit

@Test func themeLibraryPersistsValidatedModelsAndRemovesOnlyCacheEntries() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let selected = folder.appendingPathComponent("source.wsz")
    try Data("User source".utf8).write(to: selected)
    let cache = folder.appendingPathComponent("cache/themes.json")
    var library = try ThemeLibrary(location: cache)

    let theme = ThemeManifest(name: "Studio", palette: .glass)
    try library.install(theme)
    #expect(try ThemeLibrary(location: cache).themes == [theme])
    try library.remove(theme.id)
    #expect(try ThemeLibrary(location: cache).themes.isEmpty)
    #expect(try Data(contentsOf: selected) == Data("User source".utf8))
}

@Test func libraryWriteFailureKeepsItsCurrentState() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = folder.appendingPathComponent("themes.json")
    var library = try ThemeLibrary(location: cache)
    try Data("blocks parent directory creation".utf8).write(to: folder)
    #expect(throws: (any Error).self) {
        try library.install(ThemeManifest(name: "Studio", palette: .glass))
    }
    #expect(library.themes.isEmpty)
}

@Test func batchInstallPersistsAllThemesAndKeepsTheLatestVersionOfEachID() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = folder.appendingPathComponent("themes.json")
    var library = try ThemeLibrary(location: cache)
    let existing = ThemeManifest(name: "Existing", palette: .glass)
    let first = ThemeManifest(name: "First", palette: .glass)
    let second = ThemeManifest(name: "Second", palette: .glass)
    let updated = ThemeManifest(id: first.id, name: "Updated", palette: .glass)

    try library.install([existing, first])
    try library.install([first, second, updated])

    #expect(library.themes == [existing, second, updated])
    #expect(try ThemeLibrary(location: cache).themes == library.themes)
}
