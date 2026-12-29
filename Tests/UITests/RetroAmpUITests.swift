import Foundation
import XCTest

@MainActor
final class RetroAmpUITests: XCTestCase {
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

        // Exercise the keyboard routes through the actual menu and window system.
        app.typeKey("l", modifierFlags: .command)
        let playlist = app.windows["Playlist"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        XCTAssertTrue(playlist.tables["playlist.table"].exists)
        XCTAssertTrue(playlist.buttons["playlist.add"].isHittable)

        app.typeKey("e", modifierFlags: .command)
        let eq = app.windows["Equalizer"]
        XCTAssertTrue(eq.waitForExistence(timeout: 5))
        XCTAssertEqual(player.frame.width, eq.frame.width, accuracy: 1)
        XCTAssertEqual(eq.frame.width, playlist.frame.width, accuracy: 1)
        XCTAssertEqual(player.frame.height, eq.frame.height, accuracy: 1)
        XCTAssertEqual(eq.frame.height, playlist.frame.height, accuracy: 1)
        XCTAssertEqual(player.frame.minX, eq.frame.minX, accuracy: 1)
        XCTAssertEqual(eq.frame.minX, playlist.frame.minX, accuracy: 1)
        XCTAssertEqual(player.frame.maxY, eq.frame.minY, accuracy: 1)
        XCTAssertEqual(eq.frame.maxY, playlist.frame.minY, accuracy: 1)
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
        let mini = app.windows["Mini Player"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        full.buttons["player.equalizer"].click()
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
        XCTAssertFalse(playlist.exists)

        app.typeKey("m", modifierFlags: [.command, .shift])
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertEqual(mini.frame.width, 248, accuracy: 1)
        XCTAssertEqual(mini.frame.height, 56, accuracy: 1)
        XCTAssertFalse(full.isHittable)
        XCTAssertFalse(equalizer.isHittable)
        XCTAssertFalse(playlist.exists)
        XCTAssertFalse(mini.buttons["mini.fullPlayer"].exists)
        let play = mini.buttons["mini.playPause"]
        XCTAssertTrue(play.exists)
        XCTAssertEqual(play.frame.midX, mini.frame.midX, accuracy: 1)
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)).doubleClick()

        XCTAssertTrue(mini.waitForNonExistence(timeout: 5))
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))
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
        player.buttons["player.playlist"].click()
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        player.buttons["player.equalizer"].click()
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))

        equalizer.buttons["glass.close"].click()
        XCTAssertTrue(equalizer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(player.exists)
        XCTAssertTrue(playlist.exists)
        player.buttons["player.equalizer"].click()
        XCTAssertTrue(equalizer.waitForExistence(timeout: 5))

        let windowMenu = app.menuBars.menuBarItems["Window"]
        windowMenu.click()
        windowMenu.menuItems["MileniAmp"].click()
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

        player.buttons["player.playlist"].click()
        XCTAssertTrue(app.windows["Плейлист"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))

        app.launch()
        XCTAssertTrue(app.windows["Плейлист"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.windows["MileniAmp"].buttons["player.playPause"].isEnabled)
    }

    func testThemeSelectionPersistsAndCancellingPickerKeepsItActive() throws {
        let directory = try makeSessionDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = launch(directory: directory, language: "en")
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [.command, .shift])
        let skins = app.windows["Skins"]
        XCTAssertTrue(skins.waitForExistence(timeout: 5))
        let table = skins.tables["themes.table"]
        let plum = table.staticTexts["Plum"]
        let activePlum = table.staticTexts["Plum, active"]
        XCTAssertTrue(plum.waitForExistence(timeout: 5))
        plum.click()
        skins.buttons["themes.apply"].click()
        XCTAssertTrue(activePlum.exists)

        skins.buttons["themes.import"].click()
        let cancel = app.sheets["open-panel"].buttons["CancelButton"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertTrue(activePlum.exists)

        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.launch()
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(activePlum.waitForExistence(timeout: 5))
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
        showPlaylist.click()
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

    private func launch(directory: URL, language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))"]
        app.launchEnvironment["RETROAMP_UI_TEST_SESSION"] = directory.path
        app.launch()
        return app
    }
}
