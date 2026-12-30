import Foundation
import PlayerDomain
import StorageKit
import Testing

@Test func sessionRoundTripKeepsDuplicatesBookmarksAndSettings() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("track.wav")
    try Data("fixture".utf8).write(to: url)
    let first = QueueEntry.selectedFile(url)
    let second = QueueEntry.selectedFile(url)
    let store = SessionStore(file: directory.appendingPathComponent("state-v1.json"))
    var snapshot = SavedSession()
    snapshot.queue = [first, second]
    snapshot.selectedEntry = second.id
    snapshot.position = 7
    snapshot.volume = 0.25
    snapshot.theme = "plum"
    snapshot.language = "uk"
    snapshot.localOutputMode = .exclusive
    snapshot.shuffle = true
    snapshot.zoom = 3
    snapshot.glassScale = 0.625
    snapshot.glassPlaylistSize = CGSize(width: 812, height: 392)
    snapshot.nowPlayingFolderBookmark = Data([1, 2, 3, 4])
    snapshot.windows["nowPlaying"] = .init(frame: CGRect(x: 770, y: 0, width: 450, height: 800), visible: true)
    snapshot.windows["playlist"] = .init(frame: CGRect(x: 200, y: 0, width: 450, height: 250), visible: true,
                                          manuallyPlaced: true, glassAttachment: .init(target: .equalizer, side: .below))

    let folder = try FolderPlaylist(url: directory, securityScoped: false)
    snapshot.folderPlaylists = [folder]
    snapshot.queue[0].watchedFolderID = folder.id
    snapshot.outputProfiles = ["fixture-output": .init(settings: snapshot.equalizer, enabled: true)]
    snapshot.outputFallback = .init(settings: snapshot.equalizer, enabled: false)

    snapshot.windows["player"] = .init(frame: CGRect(x: 20, y: 80, width: 750, height: 300), visible: true, scale: 1.375, manuallySized: true)
    try store.save(snapshot)

    guard case let .restored(restored) = try store.load() else {
        Issue.record("Expected restored session")
        return
    }
    #expect(restored == snapshot)
    #expect(restored.restoredQueue.map(\.id) == [first.id, second.id])
    #expect(restored.restoredQueue[1].requiresBookmark)
    let access = try restored.restoredQueue[1].openPlaybackAccess()
    let resolved = access.url
    #expect(resolved.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path)
    #expect(try Data(contentsOf: resolved) == Data("fixture".utf8))
}

@Test func malformedSessionIsBackedUpBeforeDefaultsCanOverwriteIt() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("state-v1.json")
    let store = SessionStore(file: file)
    guard case .missing = try store.load() else {
        Issue.record("Expected a missing state file")
        return
    }
    let invalid = Data("{broken".utf8)
    try invalid.write(to: file)
    guard case let .recovered(backup) = try store.load() else {
        Issue.record("Expected a preserved backup")
        return
    }
    #expect(try Data(contentsOf: file) == invalid)
    #expect(try Data(contentsOf: backup) == invalid)
    try store.save(SavedSession())
    #expect(try Data(contentsOf: backup) == invalid)
}

@Test func missingBookmarkDoesNotAuthorizeLastKnownPath() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("exists.wav")
    try Data("fixture".utf8).write(to: file)
    var snapshot = SavedSession()
    snapshot.queue = [QueueEntry(url: file)]
    let restored = try #require(snapshot.restoredQueue.first)
    #expect(restored.isUnavailable)
    #expect(throws: (any Error).self) { try restored.openPlaybackAccess() }

    var invalid = restored
    invalid.bookmark = Data("invalid bookmark".utf8)
    #expect(throws: (any Error).self) { try invalid.openPlaybackAccess() }
}

@Test func restoresCueSourceWhenTheFileIsAlreadyReadable() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("album.flac")
    try Data("fixture".utf8).write(to: file)

    let cue = CueTrack(index: 7, startFrame: 160_347, endFrame: 190_072)
    let missingFile = directory.appendingPathComponent("missing.flac")
    var snapshot = SavedSession()
    snapshot.queue = [
        QueueEntry(url: file, cueTrack: cue, isUnavailable: true),
        QueueEntry(url: file, cueTrack: cue, isUnavailable: true,
                   bookmark: Data("invalid bookmark".utf8), bookmarkHasSecurityScope: true),
        QueueEntry(url: missingFile, cueTrack: cue)
    ]

    let restored = snapshot.restoredQueue
    for entry in restored.prefix(2) {
        #expect(!entry.isUnavailable)
        #expect(entry.cueTrack == cue)
        #expect(try entry.openPlaybackAccess().url == file)
    }
    let missing = try #require(restored.last)
    #expect(missing.isUnavailable)
    #expect(throws: (any Error).self) { try missing.openPlaybackAccess() }
}

private func temporaryDirectory() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}

@Test func shuffleModeRestoresLegacyFlagAndRoundTripsScopedModes() throws {
    var snapshot = SavedSession()
    snapshot.shuffle = true
    let legacy = try JSONDecoder().decode(SavedSession.self, from: JSONEncoder().encode(snapshot))
    #expect(legacy.shuffleMode == nil)
    #expect(legacy.restoredShuffleMode == .all)
    #expect(SavedSession().restoredShuffleMode == .off)

    snapshot.shuffleMode = .genre
    snapshot.repeatMode = .artist
    let current = try JSONDecoder().decode(SavedSession.self, from: JSONEncoder().encode(snapshot))
    #expect(current.restoredShuffleMode == .genre)
    #expect(current.repeatMode == .artist)
}
