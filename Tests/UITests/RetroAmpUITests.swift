import AppKit
import Foundation
import XCTest

@MainActor
final class RetroAmpUITests: XCTestCase {
    func testFreshLaunchOpensEqualizerAndPlaylistAndPreservesClosedPanels() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        let equalizer = app.windows["Equalizer"]
        let playlist = app.windows["Playlist"]
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))

        equalizer.buttons["glass.close"].click()
        playlist.buttons["glass.close"].click()
        XCTAssertTrue(equalizer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(playlist.waitForNonExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        let session = directory.appendingPathComponent("state-v1.json")
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        let windows = try XCTUnwrap(saved["windows"] as? [String: [String: Any]])
        XCTAssertEqual(windows["equalizer"]?["visible"] as? Bool, false)
        XCTAssertEqual(windows["playlist"]?["visible"] as? Bool, false)

        app.launch()
        XCTAssertTrue(app.windows["MileniAmp"].waitForExistence(timeout: 5))
        XCTAssertFalse(equalizer.exists)
        XCTAssertFalse(playlist.exists)
    }

    func testViewMenuResetsPlaylistSizeAndPersistsDefault() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(app.windows["Playlist"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        let session = directory.appendingPathComponent("state-v1.json")
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        var windows = try XCTUnwrap(saved["windows"] as? [String: [String: Any]])
        var playlistState = try XCTUnwrap(windows["playlist"])
        var frame = try XCTUnwrap(playlistState["frame"] as? [[Double]])
        frame[1][0] += 30
        frame[1][1] += 45
        playlistState["frame"] = frame
        playlistState["manuallySized"] = true
        windows["playlist"] = playlistState
        saved["glassPlaylistSize"] = [720, 380]
        saved["windows"] = windows
        try JSONSerialization.data(withJSONObject: saved).write(to: session)

        app.launch()
        let playlist = app.windows["Playlist"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(playlist.frame.width, player.frame.width + 10)
        app.activate()
        let view = app.menuBars.menuBarItems["View"]
        XCTAssertTrue(view.waitForExistence(timeout: 5))
        view.menuItems["Reset Playlist Size"].click()
        XCTAssertEqual(playlist.frame.width, player.frame.width, accuracy: 2)
        XCTAssertEqual(playlist.frame.height, player.frame.height, accuracy: 2)

        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        let persisted = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        XCTAssertNil(persisted["glassPlaylistSize"])
        let persistedWindows = try XCTUnwrap(persisted["windows"] as? [String: [String: Any]])
        XCTAssertNil(persistedWindows["playlist"]?["manuallySized"])
    }

    func testNowPlayingMatchesRestoredPlayerEQAndPlaylistStack() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let frameLog = directory.appendingPathComponent("frame.txt")
        let app = launch(directory: directory, language: "en", frameLog: frameLog)
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(app.windows["Equalizer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.windows["Playlist"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        let session = directory.appendingPathComponent("state-v1.json")
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        var windows = try XCTUnwrap(saved["windows"] as? [String: [String: Any]])
        var oldInfo = try XCTUnwrap(windows["nowPlaying"])
        oldInfo["frame"] = [[539, 656], [838, 220]]
        windows["nowPlaying"] = oldInfo
        var widerPlaylist = try XCTUnwrap(windows["playlist"])
        let previousFrame = try XCTUnwrap(widerPlaylist["frame"] as? [[Double]])
        var playlistSize = previousFrame[1]
        playlistSize[0] += 12
        widerPlaylist["frame"] = [previousFrame[0], playlistSize]
        widerPlaylist["manuallySized"] = true
        let playerFrame = try XCTUnwrap(windows["player"]?["frame"] as? [[Double]])
        var legacyEQ = try XCTUnwrap(windows["equalizer"])
        var equalizerFrame = try XCTUnwrap(legacyEQ["frame"] as? [[Double]])
        equalizerFrame[0] = [playerFrame[0][0] + 4,
                             playerFrame[0][1] - equalizerFrame[1][1] - 10]
        legacyEQ["frame"] = equalizerFrame
        legacyEQ["manuallyPlaced"] = true
        legacyEQ.removeValue(forKey: "glassAttachment")
        windows["equalizer"] = legacyEQ
        widerPlaylist["frame"] = [[equalizerFrame[0][0] - 1,
                                     equalizerFrame[0][1] - playlistSize[1] - 9], playlistSize]
        widerPlaylist["manuallyPlaced"] = true
        widerPlaylist.removeValue(forKey: "glassAttachment")
        windows["playlist"] = widerPlaylist
        saved["glassPlaylistSize"] = [680, 289]
        saved["windows"] = windows
        try JSONSerialization.data(withJSONObject: saved).write(to: session)
        try FileManager.default.removeItem(at: frameLog)

        app.launch()
        let equalizer = app.windows["Equalizer"]
        let playlist = app.windows["Playlist"]
        let info = app.windows["Now Playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        let geometry = try String(contentsOf: frameLog, encoding: .utf8)
        let values = geometry.split(separator: ";")[0].split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(values.count, 4)
        let stack = [player.frame, equalizer.frame, playlist.frame]
        let stackHeight = try XCTUnwrap(stack.map(\.maxY).max()) - XCTUnwrap(stack.map(\.minY).min())
        XCTAssertEqual(values[3], stackHeight, accuracy: 2)
        XCTAssertEqual(values[2], player.frame.width * 0.75, accuracy: 2)
        XCTAssertGreaterThan(playlist.frame.maxX, player.frame.maxX + 5)
        XCTAssertEqual(equalizer.frame.minY - player.frame.maxY, 4, accuracy: 2)
        XCTAssertEqual(playlist.frame.minY - equalizer.frame.maxY, 4, accuracy: 2)
        XCTAssertEqual(values[0] - stack.map(\.maxX).max()!, 4, accuracy: 2)
    }

    func testNowPlayingWindowShowsLocalLyricsBesidePlayer() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Packages/RetroCore/Tests/AudioKit/Fixtures/silence.mp3")
            .standardizedFileURL
        let file = directory.appendingPathComponent("quiet.mp3")
        try FileManager.default.copyItem(at: fixture, to: file)
        try "[00:01.00]A quiet test line\n[00:02.00]Another test line".write(
            to: directory.appendingPathComponent("quiet.lrc"), atomically: true, encoding: .utf8)
        let image = NSImage(size: NSSize(width: 2, height: 2), flipped: false) { bounds in
            NSColor.systemBlue.setFill()
            bounds.fill()
            return true
        }
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [:]))
        try jpeg.write(to: directory.appendingPathComponent("Cover.jpg"))

        let app = launch(directory: directory, language: "en", openFile: file,
                         frameLog: directory.appendingPathComponent("frame.txt"))
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        let info = app.windows["Now Playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        let geometry = try String(contentsOf: directory.appendingPathComponent("frame.txt"), encoding: .utf8)
        let appKitHeight = try XCTUnwrap(Double(geometry.split(separator: ";")[0].split(separator: ",").last ?? ""))
        XCTAssertGreaterThan(appKitHeight, player.frame.height * 2.8, geometry)
        XCTAssertEqual(info.frame.minX - player.frame.maxX, 4, accuracy: 2)
        let contentHeight = try XCTUnwrap(Double(geometry.components(separatedBy: "content=")[1].split(separator: ";")[0]))
        XCTAssertGreaterThan(contentHeight, player.frame.height * 2.8, geometry)
        XCTAssertEqual(info.frame.width, player.frame.width * 0.75, accuracy: 2)
        let lyrics = info.textViews["nowPlaying.lyrics"]
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5))
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "A quiet test line"), object: lyrics)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 10), .completed)
        XCTAssertFalse(info.staticTexts["No album artwork in this file"].exists)
        XCTAssertTrue(info.descendants(matching: .scrollBar)["nowPlaying.lyricsScroller"].exists)
    }

    func testNowPlayingDetachesSnapsAndFollowsPlayer() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        let info = app.windows["Now Playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(info.waitForExistence(timeout: 5))

        func drag(_ window: XCUIElement, by offset: CGVector, at point: CGVector) {
            let start = window.coordinate(withNormalizedOffset: point)
            start.press(forDuration: 0.2, thenDragTo: start.withOffset(offset))
        }
        let playerHeader = CGVector(dx: 0.65, dy: 0.12)
        let informationHeader = CGVector(dx: 0.35, dy: 0.035)
        drag(player, by: CGVector(dx: -55, dy: 0), at: playerHeader)
        XCTAssertEqual(info.frame.minX - player.frame.maxX, 4, accuracy: 2)
        XCTAssertEqual(info.frame.minY, player.frame.minY, accuracy: 2)

        drag(info, by: CGVector(dx: -90, dy: 0), at: informationHeader)
        let detachedOrigin = info.frame.origin
        drag(player, by: CGVector(dx: -40, dy: 0), at: playerHeader)
        XCTAssertEqual(info.frame.minX, detachedOrigin.x, accuracy: 2)
        XCTAssertEqual(info.frame.minY, detachedOrigin.y, accuracy: 2)
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        let session = directory.appendingPathComponent("state-v1.json")
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        let windows = try XCTUnwrap(saved["windows"] as? [String: [String: Any]])
        XCTAssertEqual(windows["nowPlaying"]?["manuallyPlaced"] as? Bool, true)
        app.launch()
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        XCTAssertEqual(info.frame.minX, detachedOrigin.x, accuracy: 2)

        drag(info, by: CGVector(dx: player.frame.maxX - info.frame.minX, dy: 0),
             at: informationHeader)
        let snapped = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in abs(info.frame.minX - player.frame.maxX - 4) <= 2 },
            object: info)
        XCTAssertEqual(XCTWaiter.wait(for: [snapped], timeout: 3), .completed)
        XCTAssertEqual(info.frame.minX - player.frame.maxX, 4, accuracy: 2)
        drag(player, by: CGVector(dx: -35, dy: 0), at: playerHeader)
        XCTAssertEqual(info.frame.minX - player.frame.maxX, 4, accuracy: 2)
        XCTAssertEqual(info.frame.minY, player.frame.minY, accuracy: 2)
    }

    func testGenrePresetUpdatesAfterTrackMetadataLoads() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Packages/RetroCore/Tests/AudioKit/Fixtures/silence.mp3")
            .standardizedFileURL
        var tagged = Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 15]) // ID3v2.3, 15-byte tag
        tagged.append(contentsOf: [0x54, 0x43, 0x4F, 0x4E, 0, 0, 0, 5, 0, 0, 0]) // TCON
        tagged.append(contentsOf: "Jazz".utf8)
        tagged.append(try Data(contentsOf: fixture))
        let file = directory.appendingPathComponent("jazz.mp3")
        try tagged.write(to: file)

        let app = launch(directory: directory, language: "en", openFile: file)
        defer { app.terminate() }
        let preset = app.windows["Equalizer"].popUpButtons["eq.preset"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        let selected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Automatic: Jazz"), object: preset)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
    }

    func testAutomaticEQCanBeReenabledAndPrefersCurrentTrackGenre() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pop = try makeTaggedMP3(in: directory, name: "pop", genre: "Pop")
        let metal = try makeTaggedMP3(in: directory, name: "metal", genre: "Post-Black Metal")
        let app = launch(directory: directory, language: "en", openFiles: [pop, metal])
        defer { app.terminate() }
        let preset = app.windows["Equalizer"].popUpButtons["eq.preset"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Automatic: Pop"), object: preset)], timeout: 10), .completed)

        preset.click()
        app.menuItems["Pop"].click()
        app.windows["MileniAmp"].buttons["player.next"].click()
        XCTAssertEqual(preset.value as? String, "Pop")

        preset.click()
        app.menuItems["Automatic: Metal"].click()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Automatic: Metal"), object: preset)], timeout: 10), .completed)
    }

    private func makeTaggedMP3(in directory: URL, name: String, genre: String) throws -> URL {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Packages/RetroCore/Tests/AudioKit/Fixtures/silence.mp3")
            .standardizedFileURL
        func frame(_ key: String, _ value: String) -> Data {
            let payload = Data([0]) + Data(value.utf8)
            let size = payload.count
            return Data(key.utf8) + Data([0, 0, 0, UInt8(size), 0, 0]) + payload
        }
        let tags = frame("TCON", genre) + frame("TALB", "Same Album") + frame("TPE1", "Same Artist")
        let tag = Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, UInt8(tags.count)]) + tags
        let file = directory.appendingPathComponent(name + ".mp3")
        try (tag + Data(contentsOf: fixture)).write(to: file)
        return file
    }

    func testPlaybackErrorUsesLocalizedDismissibleDialog() throws {
        try assertPlaybackError(language: "en",
                                message: "This audio file could not be opened. Check that it is available and supported, or choose it again.",
                                closeTitle: "Close")
    }

    func testUkrainianPlaybackErrorUsesLocalizedDialog() throws {
        try assertPlaybackError(language: "uk",
                                message: "Не вдалося відкрити аудіофайл. Перевірте, чи він доступний і підтримується, або виберіть його ще раз.",
                                closeTitle: "Закрити")
    }

    private func assertPlaybackError(language: String, message: String, closeTitle: String) throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let invalid = directory.appendingPathComponent("invalid.wav")
        try Data("This is not audio".utf8).write(to: invalid)
        let app = launch(directory: directory, language: language, openFile: invalid)
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))

        let dialog = app.sheets.containing(.staticText, identifier: message).firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(dialog.images.firstMatch.exists)
        XCTAssertNotEqual(player.staticTexts["player.title"].label, message)
        let close = dialog.buttons[closeTitle]
        XCTAssertTrue(close.exists)
        close.click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
    }

    func testUkrainianSessionNoticeUsesNotificationIcon() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("broken session".utf8).write(to: directory.appendingPathComponent("state-v1.json"))
        let app = launch(directory: directory, language: "uk")
        defer { app.terminate() }
        let message = "Налаштування скинуто. Резервну копію сеансу збережено."
        let dialog = app.sheets.containing(.staticText, identifier: message).firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(dialog.images.firstMatch.exists)
        let close = dialog.buttons["Закрити"]
        XCTAssertTrue(close.exists)
        close.click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
    }

    func testPlayerAndSecondaryPanelsExposeKeyboardReachableControls() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(player.buttons["player.open"].isHittable)
        XCTAssertFalse(player.buttons["player.playPause"].isEnabled)

        let shuffle = player.checkBoxes["player.shuffle"]
        XCTAssertTrue(shuffle.isHittable)
        XCTAssertEqual(shuffle.label, "Shuffle")
        shuffle.click()
        XCTAssertEqual(shuffle.value as? Int, 1)
        shuffle.click()
        XCTAssertEqual(shuffle.value as? Int, 0)

        // Exercise closing and reopening through the keyboard route.
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.windows["Playlist"].waitForNonExistence(timeout: 5))
        app.typeKey("l", modifierFlags: .command)
        let playlist = app.windows["Playlist"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        XCTAssertTrue(playlist.tables["playlist.table"].exists)
        XCTAssertTrue(playlist.buttons["playlist.add"].isHittable)

        app.typeKey("e", modifierFlags: .command)
        XCTAssertTrue(app.windows["Equalizer"].waitForNonExistence(timeout: 5))
        app.typeKey("e", modifierFlags: .command)
        let eq = app.windows["Equalizer"]
        XCTAssertTrue(eq.waitForExistence(timeout: 5))
        XCTAssertEqual(player.frame.width, eq.frame.width, accuracy: 1)
        XCTAssertEqual(eq.frame.width, playlist.frame.width, accuracy: 1)
        XCTAssertEqual(player.frame.height, eq.frame.height, accuracy: 1)
        XCTAssertEqual(eq.frame.height, playlist.frame.height, accuracy: 1)
        XCTAssertEqual(player.frame.minX, eq.frame.minX, accuracy: 1)
        XCTAssertEqual(eq.frame.minX, playlist.frame.minX, accuracy: 1)
        XCTAssertEqual(eq.frame.minY - player.frame.maxY, 4, accuracy: 1)
        XCTAssertEqual(playlist.frame.minY - eq.frame.maxY, 4, accuracy: 1)
        XCTAssertTrue(playlist.popUpButtons["Playlists"].exists)
        XCTAssertTrue(player.buttons["glass.minimize"].exists)
        XCTAssertFalse(eq.buttons["glass.minimize"].exists)
        XCTAssertFalse(playlist.buttons["glass.minimize"].exists)
        let enabled = eq.checkBoxes["eq.enabled"]
        XCTAssertTrue(enabled.exists)
        enabled.click()
        XCTAssertEqual(enabled.value as? Int, 1)
        let preamp = eq.sliders["eq.preamp"]
        XCTAssertTrue(preamp.isHittable)
        XCTAssertEqual(preamp.label, "Preamp")
        XCTAssertTrue(eq.sliders["eq.band.9"].isHittable)
        let close = eq.buttons["glass.close"]
        for identifier in ["eq.save", "eq.delete"] {
            let control = eq.buttons[identifier]
            XCTAssertTrue(control.exists)
            XCTAssertLessThan(control.frame.maxX, close.frame.minX)
            XCTAssertTrue(eq.frame.contains(control.frame))
        }
    }

    func testPlaybackMenuExposesLocalOutputModes() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        app.activate()
        let playback = app.menuBars.menuBarItems["Playback"]
        XCTAssertTrue(playback.waitForExistence(timeout: 5))
        let output = playback.menuItems["Local Audio Output"]
        XCTAssertTrue(output.exists)
        XCTAssertTrue(output.menuItems["System Mixer"].exists)
        XCTAssertTrue(output.menuItems["Match Track Sample Rate"].exists)
        XCTAssertTrue(output.menuItems["Exclusive PCM (Bit-perfect)"].exists)
    }

    func testCastingPanelOffersAirPlayAndGoogleCast() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        app.activate()
        let cast = app.buttons["player.airPlay"]
        XCTAssertTrue(cast.waitForExistence(timeout: 5))
        XCTAssertTrue(cast.isHittable)
        cast.click()
        XCTAssertTrue(app.staticTexts["Choose an AirPlay device"].waitForExistence(timeout: 5))
        let castHeading = app.staticTexts["Google Cast"]
        let airPlayNote = app.staticTexts["player.airPlay.note"]
        let devices = app.popUpButtons["player.cast.devices"]
        XCTAssertTrue(castHeading.exists)
        XCTAssertTrue(airPlayNote.exists)
        XCTAssertTrue(devices.exists)
        XCTAssertEqual(airPlayNote.frame.minX, castHeading.frame.minX, accuracy: 1)
        XCTAssertEqual(devices.frame.minX, castHeading.frame.minX, accuracy: 1)
        devices.click()
        XCTAssertTrue(app.menuItems["Find Cast devices…"].waitForExistence(timeout: 5))
    }

    func testMiniPlayerHidesTheFullPlayerAndRestoresOpenPanels() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        let full = app.windows["MileniAmp"]
        let equalizer = app.windows["Equalizer"]
        let playlist = app.windows["Playlist"]
        let information = app.windows["Now Playing"]
        let mini = app.windows["Mini Player"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertTrue(information.waitForExistence(timeout: 5))
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.buttons["glass.close"].click()
        XCTAssertTrue(playlist.waitForNonExistence(timeout: 5))

        app.typeKey("m", modifierFlags: [.command, .shift])
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertEqual(mini.frame.width, 248, accuracy: 1)
        XCTAssertGreaterThanOrEqual(mini.frame.height, 56)
        XCTAssertFalse(full.isHittable)
        XCTAssertFalse(information.isHittable)
        XCTAssertFalse(equalizer.isHittable)
        XCTAssertFalse(playlist.exists)
        XCTAssertFalse(mini.buttons["mini.fullPlayer"].exists)
        let play = mini.buttons["mini.playPause"]
        XCTAssertTrue(play.exists)
        XCTAssertTrue(mini.frame.contains(play.frame))
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)).doubleClick()

        XCTAssertTrue(mini.waitForNonExistence(timeout: 5))
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
        XCTAssertTrue(information.waitForExistence(timeout: 5))
        XCTAssertFalse(playlist.exists)
    }

    func testClosingPlayerQuitsAndRestoresVisiblePanelsOnRelaunch() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }

        let player = app.windows["MileniAmp"]
        let playlist = app.windows["Playlist"]
        let equalizer = app.windows["Equalizer"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(app.menuBars.menuBarItems["MileniAmp"].exists)
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))

        equalizer.buttons["glass.close"].click()
        XCTAssertTrue(equalizer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(player.exists)
        XCTAssertTrue(playlist.exists)
        player.buttons["player.equalizer"].click()
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))

        let close = player.buttons["glass.close"]
        XCTAssertTrue(close.isHittable)
        close.click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        app.launch()
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
    }

    func testUkrainianPanelsAndReopeningAfterQuit() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "uk")
        defer { app.terminate() }
        let player = app.windows["MileniAmp"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertEqual(player.buttons["player.open"].label, "Відкрити файл…")

        XCTAssertTrue(app.windows["Плейлист"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        app.launch()
        XCTAssertTrue(app.windows["Плейлист"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.windows["MileniAmp"].buttons["player.playPause"].isEnabled)
    }

    func testRemovedBuiltinThemesFallBackToLiquidGlass() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [.command, .shift])
        let skins = app.windows["Skins"]
        XCTAssertTrue(skins.waitForExistence(timeout: 5))
        let table = skins.tables["themes.table"]
        let activeGlass = table.staticTexts["Liquid Glass, active"]
        XCTAssertTrue(activeGlass.waitForExistence(timeout: 5))
        for removed in ["Graphite", "Plum", "Retro"] {
            XCTAssertFalse(table.staticTexts[removed].exists)
        }
        skins.buttons["themes.import"].click()
        let cancel = app.sheets["open-panel"].buttons["CancelButton"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertTrue(activeGlass.exists)

        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        let session = directory.appendingPathComponent("state-v1.json")
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        saved["theme"] = "plum" // A theme selected in a session from an older release.
        try JSONSerialization.data(withJSONObject: saved).write(to: session)

        app.launch()
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(activeGlass.waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        XCTAssertEqual(restored["theme"] as? String, "glass")
    }

    func testPlaylistImportRetainsMissingEntriesAndExportsThemWithoutPlayback() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("Missing.m3u8")
        try Data("#EXTM3U\n#EXTINF:-1,Track one\nmissing-one.wav\n#EXTINF:-1,Track two\nmissing-two.wav\n".utf8)
            .write(to: input)
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }
        let showPlaylist = app.windows["MileniAmp"].buttons["player.playlist"]
        XCTAssertTrue(showPlaylist.waitForExistence(timeout: 5))
        let playlist = app.windows["Playlist"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        let files = playlist.menuButtons["playlist.files"]
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        files.click()
        app.menuItems["Import Playlist…"].click()
        let open = app.sheets["open-panel"].buttons["OKButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        try openLocation(input, in: app)
        if open.exists && open.isEnabled { open.click() }

        let table = playlist.tables["playlist.table"]
        XCTAssertTrue(table.staticTexts["Track two (Unavailable)"].waitForExistence(timeout: 5))
        XCTAssertEqual(table.descendants(matching: .tableRow).count, 2)

        files.click()
        app.menuItems["Export M3U8…"].click()
        let save = app.sheets.firstMatch.buttons["OKButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        try openLocation(directory, in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.click()
        let output = directory.appendingPathComponent("MileniAmp.m3u8")
        let exists = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: output.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [exists], timeout: 5), .completed)
        let text = try String(contentsOf: output, encoding: .utf8)
        let paths = text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }
        XCTAssertEqual(paths.compactMap { URL(string: String($0))?.lastPathComponent },
                       ["missing-one.wav", "missing-two.wav"])

        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.launch()
        XCTAssertTrue(table.staticTexts["Track one (Unavailable)"].waitForExistence(timeout: 5))
        XCTAssertEqual(table.descendants(matching: .tableRow).count, 2)
    }

    private func openLocation(_ url: URL, in app: XCUIApplication) throws {
        app.typeKey("g", modifierFlags: [.command, .shift])
        let field = app.descendants(matching: .textField).matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(url.path)
        field.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
    }

    private func makeSessionDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func launch(directory: URL, language: String, openFile: URL? = nil,
                        openFiles: [URL] = [], frameLog: URL? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))"]
        app.launchEnvironment["RETROAMP_UI_TEST_SESSION"] = directory.path
        if let openFile { app.launchEnvironment["RETROAMP_UI_TEST_OPEN_FILE"] = openFile.path }
        if let frameLog { app.launchEnvironment["RETROAMP_UI_TEST_FRAME_LOG"] = frameLog.path }
        if !openFiles.isEmpty {
            app.launchEnvironment["RETROAMP_UI_TEST_OPEN_FILES"] = openFiles.map(\.path).joined(separator: "\n")
        }
        app.launch()
        return app
    }
}
