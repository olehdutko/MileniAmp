import Foundation
import PlayerDomain
import Testing

private func entry(_ name: String = "track") -> QueueEntry {
    QueueEntry(url: URL(fileURLWithPath: "/fixtures/\(name).wav"))
}

@Test func loadAndSeekUseLatestIntentAndGeneration() {
    var player = Player()
    let first = entry("first")
    let second = entry("second")
    player.append([first, second])
    _ = player.open(first.id, autoplay: true)
    let old = player.generation
    _ = player.open(second.id, autoplay: true)
    let current = player.generation
    #expect(player.receive(.loaded(old, 100)).isEmpty)
    #expect(player.phase == .loading)

    #expect(player.pause().isEmpty)
    #expect(player.receive(.loaded(current, 60)).isEmpty)
    #expect(player.phase == .paused)
    #expect(player.active?.id == second.id)
    #expect(player.seek(12) == [.seek(12, player.generation)])
    #expect(player.receive(.sought(player.generation, 12)).isEmpty)
    #expect(player.phase == .paused)
    #expect(player.position == 12)
    #expect(player.play() == [.play])
    #expect(player.phase == .playing)
}

@Test func stopInvalidatesPendingLoadSeekAndEnd() {
    var player = Player()
    let track = entry()
    player.append([track])
    _ = player.open(track.id, autoplay: true)
    let load = player.generation
    #expect(player.stop() == [.stop])
    #expect(player.receive(.loaded(load, 60)).isEmpty)
    #expect(player.phase == .stopped)
    #expect(player.play() == [.load(track, player.generation)])

    _ = player.receive(.loaded(player.generation, 60))
    _ = player.seek(20)
    let seek = player.generation
    _ = player.stop()
    #expect(player.receive(.sought(seek, 20)).isEmpty)
    #expect(player.receive(.ended(seek)).isEmpty)
    #expect(player.position == 0)
    #expect(player.phase == .stopped)
}

@Test func duplicatesReorderAndDetachedSuccessor() {
    var player = Player()
    let first = entry()
    let duplicate = entry()
    let third = entry("third")
    let fourth = entry("fourth")
    #expect(first.url == duplicate.url)
    player.append([first, duplicate, third, fourth])
    _ = player.open(duplicate.id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 60))
    let generation = player.generation

    player.reorder([duplicate.id, first.id, third.id, fourth.id])
    #expect(player.active?.id == duplicate.id)
    #expect(player.generation == generation)
    player.remove([duplicate.id, first.id])
    #expect(player.active?.id == duplicate.id)
    #expect(player.phase == .playing)
    player.remove([third.id])
    #expect(player.next() == [.load(fourth, player.generation)])
    #expect(player.entries == [fourth])
}

@Test func removingOneDuplicatePreservesTheOther() {
    var player = Player()
    let first = entry()
    let duplicate = entry()
    player.append([first, duplicate])
    player.remove([first.id])
    #expect(player.entries == [duplicate])
}

@Test func repeatOneOnlyRepeatsOnEndAndPreviousRestartsPastThreeSeconds() {
    var player = Player()
    let first = entry("first")
    let second = entry("second")
    player.append([first, second])
    _ = player.open(first.id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 30))
    player.repeatMode = .one
    let knownFirst = player.entries[0]
    #expect(player.receive(.ended(player.generation)) == [.load(knownFirst, player.generation)])
    _ = player.receive(.loaded(player.generation, 30))
    #expect(player.next() == [.load(second, player.generation)])
    _ = player.receive(.loaded(player.generation, 30))
    player.updatePosition(4)
    #expect(player.previous() == [.seek(0, player.generation)])
    _ = player.receive(.sought(player.generation, 0))
    #expect(player.previous() == [.load(knownFirst, player.generation)])
}

@Test func shuffleVisitsEveryEntryAndPreviousUsesHistory() {
    var player = Player(shuffleSeed: 42)
    let tracks = (0..<5).map { entry("track-\($0)") }
    player.append(tracks)
    player.setShuffle(true)
    _ = player.play()
    let origin = player.active?.id
    var visited = Set([origin])
    for _ in 1..<tracks.count {
        _ = player.next()
        let inserted = visited.insert(player.active?.id).inserted
        #expect(inserted)
    }
    let last = player.active?.id
    _ = player.previous()
    #expect(player.active?.id != last)
    _ = player.next()
    #expect(player.active?.id == last)
    #expect(player.next() == [.stop])
    #expect(player.active?.id == last)
    player.repeatMode = .all
    _ = player.next()
    #expect(player.active?.id != last)
}

@Test func clampsFiniteValuesAndHelpersExposeIncompleteDuration() {
    var player = Player()
    let first = entry()
    player.append([first, entry("unknown")])
    _ = player.open(first.id, autoplay: false)
    _ = player.receive(.loaded(player.generation, 30))
    #expect(player.durationSummary.known == 30)
    #expect(player.durationSummary.isIncomplete)
    #expect(player.seek(.nan).isEmpty)
    #expect(player.seek(.infinity).isEmpty)
    #expect(player.seek(40) == [.seek(30, player.generation)])
    #expect(player.receive(.sought(player.generation, 30)).isEmpty)
    #expect(player.phase == .ready)
    #expect(player.setVolume(.nan).isEmpty)
    #expect(player.setVolume(-1) == [.volume(0)])
    #expect(player.setBalance(10) == [.balance(1)])
    #expect(player.setBalance(-.infinity).isEmpty)
    #expect(player.clear() == [.stop])
    #expect(player.active == nil)
    #expect(player.entries.isEmpty)
}

@Test func automaticFailureSkipsAtMostOnePassAndExplicitFailureKeepsEntry() {
    var player = Player()
    let tracks = [entry("one"), entry("two"), entry("three")]
    player.append(tracks)
    player.repeatMode = .all
    _ = player.open(tracks[0].id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 30))
    _ = player.receive(.ended(player.generation))
    #expect(player.active?.id == tracks[1].id)
    for index in [2, 0] {
        _ = player.receive(.failed(player.generation, .fileUnavailable))
        #expect(player.active?.id == tracks[index].id)
    }
    #expect(player.receive(.failed(player.generation, .fileUnavailable)) == [.stop])
    #expect(player.phase == .failed)
    #expect(player.entries.count == 3)
    let allUnavailable = player.entries.allSatisfy(\.isUnavailable)
    #expect(allUnavailable)
    _ = player.open(tracks[1].id, autoplay: true)
    #expect(player.receive(.failed(player.generation, .fileUnavailable)) == [.stop])
    #expect(player.active?.id == tracks[1].id)
}

@MainActor
@Test func controllerRoutesEffectsAndIgnoresStaleBackendCallbacks() {
    let backend = FakeBackend()
    let controller = PlayerController(backend: backend)
    let first = entry("first")
    let second = entry("second")
    controller.perform {
        $0.append([first, second])
        return $0.open(first.id, autoplay: true)
    }
    let firstTicket = controller.state.generation
    controller.perform { $0.next() }
    let secondTicket = controller.state.generation

    backend.onEvent?(.loaded(firstTicket, 42))
    #expect(backend.effects == [.load(first, firstTicket), .load(second, secondTicket)])
    backend.onEvent?(.loaded(secondTicket, 42))
    #expect(backend.effects.last == .play)
    backend.position = 10
    controller.perform { $0.pause() }
    #expect(controller.state.position == 10)
    #expect(backend.effects.last == .pause)
    controller.perform { $0.seek(20) }
    let seekTicket = controller.state.generation
    backend.onEvent?(.sought(seekTicket, 20))
    #expect(controller.state.phase == .paused)
    #expect(controller.state.position == 20)
    controller.perform { $0.stop() }
    backend.onEvent?(.ended(seekTicket))
    #expect(backend.effects.last == .stop)
    #expect(controller.state.phase == .stopped)
}

@MainActor
@Test func switchingOutputRestoresPositionAndPlaybackIntent() {
    let backend = FakeBackend()
    let controller = PlayerController(backend: backend)
    let selected = entry()
    controller.perform {
        $0.append([selected])
        return $0.open(selected.id, autoplay: true)
    }
    backend.onEvent?(.loaded(controller.state.generation, 60))
    backend.position = 22
    controller.switchOutput { backend.position = 0 }
    let loadTicket = controller.state.generation
    backend.onEvent?(.loaded(loadTicket, 60))
    let seekTicket = controller.state.generation
    #expect(backend.effects.last == .seek(22, seekTicket))
    backend.onEvent?(.sought(seekTicket, 22))
    #expect(controller.state.phase == .playing)
    #expect(controller.state.position == 22)
    #expect(backend.effects.last == .play)
    #expect(controller.state.entries.map(\.id) == [selected.id])
}

@MainActor
private final class FakeBackend: PlaybackBackend {
    var position: TimeInterval = 0
    var onEvent: ((Player.Event) -> Void)?
    private(set) var effects: [Player.Effect] = []

    func apply(_ effect: Player.Effect, generation: UInt64) -> Player.Event? {
        effects.append(effect)
        return nil
    }
}

@Test func restoredTransportLoadsAndSeeksOnlyAfterExplicitPlay() {
    var player = Player()
    let selected = entry("selected")
    player.restore([selected], selected: selected.id, lastPosition: 26)
    #expect(player.active?.id == selected.id)
    #expect(player.phase == .stopped)
    #expect(player.position == 26)
    #expect(player.play() == [.load(selected, player.generation)])
    #expect(player.receive(.loaded(player.generation, 90)) == [.seek(26, player.generation)])
    #expect(player.receive(.sought(player.generation, 26)) == [.play])
    #expect(player.phase == .playing)
}

@Test func stopClearsRestoredPositionAndRelinkKeepsQueueID() {
    var player = Player()
    let original = entry("missing")
    player.restore([original], selected: original.id, lastPosition: 8)
    _ = player.stop()
    let repaired = QueueEntry(id: original.id, url: URL(fileURLWithPath: "/fixtures/relinked.wav"))
    player.relink(repaired)
    #expect(player.entries == [repaired])
    #expect(player.active?.id == original.id)
    #expect(player.play() == [.load(repaired, player.generation)])
    #expect(player.receive(.loaded(player.generation, 20)) == [.play])
}

@Test func seekWhileStoppedReloadsFileBeforeResumingAtTheNewPosition() {
    var player = Player()
    let selected = entry("stopped")
    player.append([selected])
    _ = player.open(selected.id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 75))
    _ = player.stop()
    #expect(player.seek(22).isEmpty)
    #expect(player.phase == .stopped)
    #expect(player.position == 22)
    let known = player.entries[0]
    #expect(player.play() == [.load(known, player.generation)])
    #expect(player.receive(.loaded(player.generation, 75)) == [.seek(22, player.generation)])
    #expect(player.receive(.sought(player.generation, 22)) == [.play])
}

@Test func outputInterruptionPreservesDetachedTrackAndWaitsForExplicitPlay() {
    var player = Player()
    let track = entry("interrupted")
    let next = entry("next")
    player.append([track, next])
    _ = player.open(track.id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 60))
    player.updatePosition(12)
    player.remove([track.id])

    let interruptedGeneration = player.generation
    #expect(player.receive(.interrupted(interruptedGeneration, 10)).isEmpty)
    #expect(player.phase == .paused)
    #expect(player.position == 12)
    #expect(player.failure == .outputInterrupted)
    #expect(player.active?.id == track.id)
    #expect(player.entries == [next])

    #expect(player.play() == [.play])
    #expect(player.phase == .playing)
    #expect(player.failure == nil)
    #expect(player.receive(.ended(interruptedGeneration)).isEmpty)
    #expect(player.active?.id == track.id)

    _ = player.stop()
    #expect(player.receive(.interrupted(interruptedGeneration, 15)).isEmpty)
    #expect(player.phase == .idle)
    #expect(player.position == 0)
}

@Test func temporarilyUnavailableOutputCanBeRetriedAtTheSamePosition() {
    var player = Player()
    let track = entry()
    player.append([track])
    _ = player.open(track.id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 60))
    player.updatePosition(17)

    #expect(player.receive(.failed(player.generation, .outputUnavailable)).isEmpty)
    #expect(player.phase == .paused)
    #expect(player.position == 17)
    #expect(player.failure == .outputUnavailable)
    #expect(player.active?.isUnavailable == false)
    #expect(player.play() == [.play])
    #expect(player.failure == nil)
}

@Test func queueSearchMatchesFoldedTitlesAndMetadataAcrossWords() {
    let track = entry("Été acoustique")
    #expect(track.matchesSearch("ete"))
    #expect(track.matchesSearch("  album SINE ", metadata: ["Sine Ensemble", "Live Album"]))
    #expect(!track.matchesSearch("ensemble other", metadata: ["Sine Ensemble"]))
    #expect(track.matchesSearch(" "))
}

@Test func watchedFoldersReconcileOnlyOwnedEntriesAndKeepIDs() {
    let folder = UUID()
    let otherFolder = UUID()
    let manualCopy = entry("existing")
    var first = entry("existing")
    first.watchedFolderID = folder
    var stale = entry("stale")
    stale.watchedFolderID = folder
    var elsewhere = entry("second-folder")
    elsewhere.watchedFolderID = otherFolder
    var added = entry("new")
    added.watchedFolderID = folder

    var player = Player()
    player.append([manualCopy, first, stale, elsewhere])
    let present: Set = [first.url.standardizedFileURL, added.url.standardizedFileURL]
    player.updateWatchedFolder(folder, present: present, additions: [added, added])
    player.updateWatchedFolder(folder, present: present, additions: [added])
    #expect(player.entries == [manualCopy, first, elsewhere, added])
    player.updateWatchedFolder(folder, present: [], additions: [])
    #expect(player.entries == [manualCopy, elsewhere])
}

@Test func gaplessPredictionAgreesWithEndWithoutConsumingShuffle() throws {
    var player = Player(shuffleSeed: 42)
    let tracks = [entry("first"), entry("second"), entry("third")]
    player.append(tracks)
    player.setShuffle(true)
    player.repeatMode = .all
    _ = player.open(tracks[0].id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 10))
    let predicted = try #require(player.nextAutomaticEntry)
    #expect(player.nextAutomaticEntry?.id == predicted.id)
    #expect(player.active?.id == tracks[0].id)
    guard case let .load(next, _)? = player.receive(.ended(player.generation)).first else {
        Issue.record("Expected scheduled successor")
        return
    }
    #expect(next.id == predicted.id)
    _ = player.receive(.loaded(player.generation, 10))
    player.repeatMode = .one
    #expect(player.nextAutomaticEntry?.id == next.id)
    _ = player.stop()
    #expect(player.nextAutomaticEntry == nil)
}

@Test(arguments: [true, false])
func repeatAlbumUsesAlbumArtistAndWrapsAcrossNonAdjacentCueTracks(hasAlbumArtist: Bool) {
    let compilation = URL(fileURLWithPath: "/fixtures/compilation.flac")
    let albumArtist = hasAlbumArtist ? "Various Artists" : nil
    let first = QueueEntry(url: compilation, cueTrack: CueTrack(index: 1, startFrame: 0, endFrame: 750,
                           performer: "First Guest", album: "Collection", albumPerformer: albumArtist))
    let secondFile = hasAlbumArtist ? URL(fileURLWithPath: "/fixtures/compilation-disc-2.flac") : compilation
    let second = QueueEntry(url: secondFile, cueTrack: CueTrack(index: 2, startFrame: 750, endFrame: nil,
                            performer: "Second Guest", album: "Collection", albumPerformer: albumArtist))
    let unrelated = entry("other-collection")
    var player = Player()
    player.append([first, unrelated, second])
    player.setPlaybackTags([unrelated.url: PlaybackTags(artist: "Another Artist", album: "Collection")])
    player.repeatMode = .album
    _ = player.open(first.id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 10))
    #expect(player.nextAutomaticEntry?.id == second.id)
    _ = player.receive(.ended(player.generation))
    _ = player.receive(.loaded(player.generation, 10))
    #expect(player.nextAutomaticEntry?.id == first.id)
}

@Test func repeatArtistUsesMetadataForNextAndPrevious() {
    let tracks = ["first-album", "unrelated", "second-album"].map { entry($0) }
    var player = Player()
    player.append(tracks)
    player.setPlaybackTags([
        tracks[0].url: PlaybackTags(artist: "  Björk ", album: "Debut"),
        tracks[1].url: PlaybackTags(artist: "Different"),
        tracks[2].url: PlaybackTags(artist: "BJORK", album: "Post")
    ])
    player.repeatMode = .artist
    _ = player.open(tracks[0].id, autoplay: true)
    _ = player.next()
    #expect(player.active?.id == tracks[2].id)
    _ = player.previous()
    #expect(player.active?.id == tracks[0].id)
    _ = player.next()
    _ = player.next()
    #expect(player.active?.id == tracks[0].id)
}

@Test func scopedShuffleVisitsOnlyMatchesAndStopsUnlessRepeatIsEnabled() throws {
    let tracks = (0..<4).map { entry("scope-\($0)") }
    for mode in [Player.ShuffleMode.artist, .album, .genre] {
        var player = Player(shuffleSeed: 4)
        player.append(tracks)
        player.setPlaybackTags([
            tracks[0].url: PlaybackTags(artist: "Artist", album: "Album", genre: "Jazz"),
            tracks[1].url: PlaybackTags(artist: "Artist", album: "Album", genre: "JAZZ; Rock"),
            tracks[2].url: PlaybackTags(artist: "Other", album: "Album", genre: "Rock"),
            tracks[3].url: PlaybackTags(artist: "Other", album: "Other", genre: "Ambient")
        ])
        _ = player.open(tracks[0].id, autoplay: true)
        player.setShuffleMode(mode)
        _ = player.receive(.loaded(player.generation, 10))
        #expect(player.nextAutomaticEntry?.id == tracks[1].id)
        _ = player.receive(.ended(player.generation))
        _ = player.receive(.loaded(player.generation, 10))
        #expect(player.nextAutomaticEntry == nil)
        player.repeatMode = .all
        // Adding repeat does not re-anchor the shuffle genre to a multi-genre successor.
        #expect(player.nextAutomaticEntry?.id == tracks[0].id)
    }
}

@Test func scopedModesIntersectAndLateTagsUpdateGaplessPrediction() {
    let tracks = (0..<4).map { entry("combined-\($0)") }
    var player = Player(shuffleSeed: 8)
    player.append(tracks)
    _ = player.open(tracks[0].id, autoplay: true)
    _ = player.receive(.loaded(player.generation, 10))
    player.repeatMode = .artist
    player.setShuffleMode(.genre)
    #expect(player.nextAutomaticEntry?.id == tracks[0].id)
    player.setPlaybackTags([
        tracks[0].url: PlaybackTags(artist: "A", genre: "Jazz"),
        tracks[1].url: PlaybackTags(artist: "B", genre: "Jazz"),
        tracks[2].url: PlaybackTags(artist: "A", genre: "Pop"),
        tracks[3].url: PlaybackTags(artist: "A", genre: "Jazz")
    ])
    #expect(player.nextAutomaticEntry?.id == tracks[3].id)
    _ = player.receive(.ended(player.generation))
    #expect(player.active?.id == tracks[3].id)
    #expect(player.entries.map(\.id) == tracks.map(\.id))
}
