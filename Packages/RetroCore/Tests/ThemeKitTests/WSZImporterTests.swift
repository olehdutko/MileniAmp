import CoreGraphics
import ImageIO
import Foundation
import Testing
import ThemeKit
import ZIPFoundation

@Test func importRecognizesRootAndCanonicalNamesAndReportsSkippedResources() throws {
    let data = try zipFile([
        ("Studio/", .directory, Data()),
        ("Studio/pLeDiT.TxT", .file, Data("[Text]\nNormalBG=#18202c\nNormal=#dfeafa\nCurrent=#ffbb55\n".utf8)),
        ("Studio/VISCOLOR.TXT", .file, Data("15,130,190\n255,190,80, // warm\n".utf8)),
        ("Studio/REGION.TXT", .file, Data("unsupported".utf8))
    ])
    let report = try WSZImporter.read(data, name: "Studio")
    #expect(report.theme.name == "Studio")
    #expect(report.theme.palette.background == ThemeColor(24, 32, 44))
    #expect(report.theme.palette.foreground == ThemeColor(223, 234, 250))
    #expect(report.theme.palette.playing == ThemeColor(255, 187, 85))
    #expect(report.theme.palette.visualizer == [ThemeColor(15, 130, 190), ThemeColor(255, 190, 80)])
    #expect(report.diagnostics.contains(.unsupported("REGION.TXT")))
    #expect(report.diagnostics.contains(.missing("MAIN.BMP")))
}

@Test(arguments: ["../outside.txt", "/absolute.txt", "C:/outside.txt", "Studio/nested/file.txt", "Other/file.txt"])
func rejectsPathsOutsideTheSingleRoot(_ path: String) throws {
    let data = try zipFile([
        ("Studio/PLEDIT.TXT", .file, Data("NormalBG=#18202c".utf8)),
        (path, .file, Data("x".utf8))
    ])
    #expect(throws: WSZImportError.unsafePath(path)) { try WSZImporter.read(data, name: "Studio") }
}

@Test func rejectsSymlinksAndCaseInsensitiveDuplicates() throws {
    let link = try zipFile([("PLEDIT.TXT", .symlink, Data("outside".utf8))])
    let duplicate = try zipFile([
        ("PLEDIT.TXT", .file, Data("Normal=#ffffff".utf8)),
        ("pledit.txt", .file, Data("Normal=#000000".utf8))
    ])
    #expect(throws: WSZImportError.unsafePath("PLEDIT.TXT")) { try WSZImporter.read(link, name: "Link") }
    #expect(throws: WSZImportError.duplicateName("pledit.txt")) { try WSZImporter.read(duplicate, name: "Duplicate") }
}

@Test func rejectsEncryptedFlagsAndCorruptCRCAndTruncatedDirectory() throws {
    let good = try zipFile([("PLEDIT.TXT", .file, Data("Normal=#ffffff".utf8))], compress: false)
    var encrypted = good
    let directory = try #require(encrypted.range(of: Data([0x50, 0x4b, 0x01, 0x02]))?.lowerBound)
    encrypted[directory + 8] |= 1
    #expect(throws: WSZImportError.encrypted) { try WSZImporter.read(encrypted, name: "Encrypted") }
    var corrupt = good
    let payload = try #require(corrupt.range(of: Data("Normal=#ffffff".utf8))?.lowerBound)
    corrupt[payload] = 0x00
    #expect(throws: WSZImportError.corruptEntry("PLEDIT.TXT")) { try WSZImporter.read(corrupt, name: "Corrupt") }
    #expect(throws: WSZImportError.invalidArchive) { try WSZImporter.read(Data(good.dropLast()), name: "Truncated") }
}

@Test func capsTextAndDistinguishesInvalidOptionalResourceFromUnusableTheme() throws {
    let tooLarge = try zipFile([("PLEDIT.TXT", .file, Data(repeating: 65, count: 65537))])
    #expect(throws: WSZImportError.limitExceeded) { try WSZImporter.read(tooLarge, name: "Large") }
    let longLine = try zipFile([
        ("VISCOLOR.TXT", .file, Data(repeating: 65, count: 4097)),
        ("PLEDIT.TXT", .file, Data("Normal=#ffffff".utf8))
    ])
    #expect(try WSZImporter.read(longLine, name: "Long").diagnostics.contains(.invalidResource("VISCOLOR.TXT")))

    let invalidBMP = ("MAIN.BMP", Entry.EntryType.file, Data("not a bitmap".utf8))
    let corrupt = try zipFile([invalidBMP, ("PLEDIT.TXT", .file, Data("Normal=#ffffff".utf8))])
    #expect(try WSZImporter.read(corrupt, name: "Partial").diagnostics.contains(.invalidResource("MAIN.BMP")))
    let noPalette = try zipFile([invalidBMP])
    #expect(throws: WSZImportError.noSupportedResources) { try WSZImporter.read(noPalette, name: "Invalid") }
}

@Test func rejectsTooManyDirectoryEntries() throws {
    let archive = try zipFile((0...256).map { ("entry-\($0).txt", .file, Data([65])) }, compress: false)
    #expect(throws: WSZImportError.limitExceeded) { try WSZImporter.read(archive, name: "Too many") }
}

@Test func samplesOnlyTheColorOfAnOriginalBitmap() throws {
    // A one-pixel, uncompressed 24-bit BMP. Pixel storage is BGR plus padding.
    let bitmap = Data([
        0x42, 0x4d, 58, 0, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0,
        40, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 24, 0,
        0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 45, 120, 230, 0
    ])
    let data = try zipFile([("main.bmp", .file, bitmap)])
    let result = try WSZImporter.read(data, name: "Swatch")
    #expect(result.theme.palette.accent == ThemeColor(230, 120, 45))
}

private func zipFile(_ records: [(String, Entry.EntryType, Data)], compress: Bool = true) throws -> Data {
    let archive = try Archive(accessMode: .create)
    for (path, type, data) in records {
        try archive.addEntry(with: path, type: type, uncompressedSize: Int64(data.count),
                             compressionMethod: compress && type == .file ? .deflate : .none) { offset, size in
            data.subdata(in: Int(offset)..<(Int(offset) + size))
        }
    }
    return try #require(archive.data)
}

@Test func keepsOriginalBitmapsForClassicPlayerAndRoundTripsOldAndNewManifests() throws {
    let main = makeBitmap(width: 275, height: 116)
    let buttons = makeBitmap(width: 136, height: 36)
    let archive = try zipFile([
        ("Main.bmp", .file, main),
        ("cbuttons.bmp", .file, buttons),
        ("volume.bmp", .file, Data("malformed bitmap".utf8))
    ])
    let report = try WSZImporter.read(archive, name: "Graphics")
    #expect(report.theme.hasClassicPlayer)
    #expect(report.theme.classicBitmaps == ["MAIN.BMP": main, "CBUTTONS.BMP": buttons])
    #expect(report.diagnostics.contains(.invalidResource("VOLUME.BMP")))
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    #expect(try decoder.decode(ThemeManifest.self, from: encoder.encode(report.theme)) == report.theme)

    let old = ThemeManifest(name: "Palette", palette: .graphite)
    #expect(try decoder.decode(ThemeManifest.self, from: encoder.encode(old)) == old)
    let partial = try zipFile([("MAIN.BMP", .file, main)])
    #expect(try !WSZImporter.read(partial, name: "Partial").theme.hasClassicPlayer)
}

private func makeBitmap(width: Int32, height: Int32) -> Data {
    let rowBytes = (width * 3 + 3) & ~3
    let bytes = rowBytes * height
    var bitmap = Data([0x42, 0x4d])
    for value: Int32 in [54 + bytes, 0, 54, 40, width, height, 0x0018_0001, 0, bytes, 0, 0, 0, 0] {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { bitmap.append(contentsOf: $0) }
    }
    bitmap.append(Data(repeating: 127, count: Int(bytes)))
    return bitmap
}

@Test func importsClassicPlaylistIndependentlyAndKeepsItsOwnSelectionColor() throws {
    let playlist = makeBitmap(width: 280, height: 186)
    let archive = try zipFile([
        ("pleDIT.bmp", .file, playlist),
        ("MAIN.BMP", .file, makeBitmap(width: 275, height: 116)),
        ("PLEDIT.TXT", .file, Data("SelectedBG=123456\nNormal=#ABCDEF\nFont=Tahoma\n".utf8))
    ])
    let report = try WSZImporter.read(archive, name: "Playlist")
    #expect(!report.theme.hasClassicPlayer)
    #expect(report.theme.classicBitmaps?["PLEDIT.BMP"] == playlist)
    #expect(report.theme.palette.playlistSelection == ThemeColor(18, 52, 86))
    #expect(report.theme.palette.foreground == ThemeColor(171, 205, 239))
    #expect(report.theme.palette.playlistFontName == "Tahoma")

    let bad = try zipFile([
        ("PLEDIT.BMP", .file, makeBitmap(width: 275, height: 100)),
        ("PLEDIT.TXT", .file, Data("Normal=ABCDEF".utf8))
    ])
    let fallback = try WSZImporter.read(bad, name: "Small")
    #expect(fallback.theme.classicBitmaps == nil)
    #expect(fallback.diagnostics.contains(.invalidResource("PLEDIT.BMP")))
}

@Test func modernSkinKeepsNestedBitmapsAndScopedTransportActions() throws {
    let backdrop = makeBitmap(width: 120, height: 48)
    let buttons = makeBitmap(width: 32, height: 16)
    let archive = try zipFile([
        ("Studio/", .directory, Data()),
        ("Studio/Layout/", .directory, Data()),
        ("Studio/Skin.xml", .file, Data("""
        <?xml version="1.0"?>
        <WinampAbstractionLayer>
            <include file="Layout/main.xml"/>
        </WinampAbstractionLayer>
        """.utf8)),
        ("Studio/Layout/main.xml", .file, Data("""
        <elements>
            <bitmap id="bg" file="images/background.bmp"/>
            <bitmap id="play" file="IMAGES/Buttons.bmp" x="16" y="0" w="16" h="16"/>
        </elements>
        <groupdef id="transport">
            <button action="PLAY" image="PLAY" x="3" y="2"/>
            <button action="EJECT_URL" image="PLAY" x="30" y="2"/>
        </groupdef>
        <container id="main">
            <layout id="normal" background="bg">
                <text display="songname" x="4" y="2" w="100" h="15"/>
                <group id="transport" x="8" y="23"/>
                <script file="script.maki"/>
            </layout>
        </container>
        """.utf8)),
        ("Studio/Images/Background.bmp", .file, backdrop),
        ("Studio/Images/Buttons.bmp", .file, buttons),
        ("Studio/Layout/script.maki", .file, Data([1, 2, 3]))
    ])

    let report = try WSZImporter.readModern(archive, name: "Studio")
    let skin = try #require(report.theme.modernPlayer)
    #expect(skin.size == CGSize(width: 120, height: 48))
    #expect(skin.images == ["STUDIO/IMAGES/BACKGROUND.BMP": backdrop, "STUDIO/IMAGES/BUTTONS.BMP": buttons])
    #expect(skin.items.count == 4)
    #expect(skin.items[2].frame == CGRect(x: 11, y: 25, width: 16, height: 16))
    guard case let .bitmap(sprite, _, .play) = skin.items[2].content else {
        Issue.record("Expected a mapped transport button")
        return
    }
    #expect(sprite.rect == CGRect(x: 16, y: 0, width: 16, height: 16))
    guard case .bitmap(_, _, nil) = skin.items[3].content else {
        Issue.record("Unsupported action must not become interactive")
        return
    }
    #expect(report.diagnostics.contains(.unsupported("EJECT_URL")))
    #expect(report.diagnostics.contains(.unsupported("script")))
    #expect(report.theme.modernPlaylist == nil && report.theme.modernEqualizer == nil)
    #expect(report.diagnostics.contains(.missing("Modern playlist layout")))
    #expect(report.diagnostics.contains(.missing("Modern equalizer layout")))
    let restored = try JSONDecoder().decode(ThemeManifest.self, from: JSONEncoder().encode(report.theme))
    #expect(restored == report.theme)

    let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
    defer { try? FileManager.default.removeItem(at: zipURL) }
    try archive.write(to: zipURL)
    #expect(try WSZImporter.read(file: zipURL).theme.modernPlayer == skin)
}

@Test(arguments: [
    "<!DOCTYPE outside SYSTEM 'file:///tmp/outside.xml'><WinampAbstractionLayer/>",
    "<WinampAbstractionLayer><include file='SKIN.XML'/></WinampAbstractionLayer>",
    "<WinampAbstractionLayer><container id='main'></WinampAbstractionLayer>"
])
func modernSkinRejectsDTDIncludeCyclesAndMalformedMarkup(_ xml: String) throws {
    let archive = try zipFile([("skin.xml", .file, Data(xml.utf8))])
    #expect(throws: WSZImportError.invalidArchive) { try WSZImporter.readModern(archive, name: "Invalid") }
}

@Test func modernSkinRejectsUnsafePathsAndEmptyPlayerLayouts() throws {
    let xml = Data("<WinampAbstractionLayer><container id='main'><layout id='normal' w='120' h='48'/></container></WinampAbstractionLayer>".utf8)
    let unsafe = try zipFile([("skin.xml", .file, xml), ("images/../outside.png", .file, Data([0]))])
    #expect(throws: WSZImportError.unsafePath("images/../outside.png")) {
        try WSZImporter.readModern(unsafe, name: "Unsafe")
    }
    let empty = try zipFile([("skin.xml", .file, xml)])
    #expect(throws: WSZImportError.noSupportedResources) { try WSZImporter.readModern(empty, name: "Empty") }
}

@Test func modernSkinLoadsPlaylistHolderAndAllEqualizerBands() throws {
    let bands = (0...10).map { index in
        let argument = index == 0 ? "<slider action='EQ_PREAMP'" : "<slider action='EQ_BAND' param='\(index)'"
        return "\(argument) thumb='thumb' x='\(4 + index * 10)' y='9' w='8' h='25' orientation='vertical'/>"
    }.joined()
    let archive = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="bg" file="panel.bmp"/>
            <bitmap id="thumb" file="sprite.bmp" x="4" y="0" w="4" h="8"/>
          </elements>
          <container id="main">
            <layout id="normal" background="bg">
              <button action="PLAY" image="thumb"/>
            </layout>
          </container>
          <container id="pledit">
            <layout id="normal" background="bg" w="160" h="110">
              <group id="tracks" x="7" y="10" w="-14" h="-30" relatw="1" relath="1"/>
              <button action="PE_ADD" image="thumb" x="7" y="-10" relaty="1"/>
            </layout>
          </container>
          <groupdef id="tracks">
            <component param="guid:playlist" x="2" w="-4" relatw="1" h="100" relath="2"/>
          </groupdef>
          <groupdef id="equalizer" background="bg">
            <button action="EQ_TOGGLE" image="thumb"/>
            \(bands)
          </groupdef>
        </WinampAbstractionLayer>
        """.utf8)),
        ("panel.bmp", .file, makeBitmap(width: 120, height: 50)),
        ("sprite.bmp", .file, makeBitmap(width: 8, height: 8))
    ])
    let report = try WSZImporter.readModern(archive, name: "Three panels")
    let playlist = try #require(report.theme.modernPlaylist)
    let equalizer = try #require(report.theme.modernEqualizer)
    #expect(playlist.size == CGSize(width: 160, height: 110))
    let holder = try #require(playlist.items.first { if case .playlist = $0.content { true } else { false } })
    #expect(holder.frame == CGRect(x: 9, y: 10, width: 142, height: 80))
    #expect(playlist.items.contains { if case .bitmap(_, _, .playlistAdd) = $0.content { true } else { false } })
    let indices = equalizer.items.compactMap { item -> Int? in
        guard case let .eqSlider(index, thumb, _, vertical) = item.content else { return nil }
        #expect(thumb.rect == CGRect(x: 4, y: 0, width: 4, height: 8))
        #expect(vertical)
        return index
    }
    #expect(indices == Array(0...10))
    #expect(report.diagnostics.isEmpty)
    let cached = try JSONEncoder().encode(report.theme)
    #expect(try JSONDecoder().decode(ThemeManifest.self, from: cached) == report.theme)
}

@Test(arguments: [true, false])
func modernSkinFindsDrawerOrRetainsArtworkWhenPreampIsScriptDriven(_ drawer: Bool) throws {
    let bands = (1...10).map { index in
        "<slider action='EQ_BAND' param='\(index)' thumb='thumb' orientation='v' x='\(index * 10)' y='6' w='8' h='28'/>"
    }.joined()
    let equalizer = drawer ? """
         <groupdef id="effects.drawer">
            <layer image="base"/>
            \(bands)
            <slider action="EQ_PREAMP" thumb="thumb" orientation="v" x="3" y="6" w="6" h="28"/>
         </groupdef>
         """ : """
         <container id="eq">
           <layout id="normal" background="base">
             \(bands)
             <slider action="EQ_PREAMP" thumb="thumb" orientation="vertical" x="140" y="6" w="6" h="28"/>
             <slider action="EQ_PREAMP" thumb="thumb" orientation="vertical" x="2" y="6" w="6" h="28" alpha="0"/>
           </layout>
         </container>
         """
    let data = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="base" file="board.bmp"/>
            <bitmap id="thumb" file="knob.bmp"/>
          </elements>
          <container id="main">
            <layout id="normal" background="base">
              <button action="PLAY" image="thumb"/>
              <button action="TOGGLE" param="EQ" image="thumb" x="10"/>
              \(drawer ? "<group id='effects.drawer' w='126' h='46'/>" : "")
            </layout>
          </container>
          \(equalizer)
        </WinampAbstractionLayer>
        """.utf8)),
        ("board.bmp", .file, makeBitmap(width: 124, height: 44)),
        ("knob.bmp", .file, makeBitmap(width: 4, height: 8))
    ])
    let report = try WSZImporter.readModern(data, name: "Equalizer layout")
    #expect(report.theme.modernPlayer?.items.contains {
        if case .bitmap(_, _, .equalizer) = $0.content { return $0.frame.minX == 10 }
        return false
    } == true)
    let layout = try #require(report.theme.modernEqualizer)
    let sliders = layout.items.compactMap { item -> Int? in
        guard case let .eqSlider(index, _, _, vertical) = item.content else { return nil }
        #expect(vertical)
        return index
    }
    let fallback = layout.items.compactMap { item -> [Int]? in
        guard case let .eqFallback(bands) = item.content else { return nil }
        #expect(item.frame.minY == 44)
        return bands
    }
    #expect(sliders.sorted() == Array((drawer ? 0 : 1)...10))
    #expect(fallback == (drawer ? [] : [[0]]))
    #expect(layout.size == (drawer ? CGSize(width: 126, height: 46) : CGSize(width: 124, height: 97)))
    #expect(!report.diagnostics.contains(.missing("Modern equalizer layout")))
    #expect(report.diagnostics.contains(.missing("Modern equalizer controls")) == !drawer)
}

@Test func modernSkinUsesNarrowEqualizerTracksAndATexturedPlaylistFrame() throws {
    let bands = (0...10).map { index in
        "<slider action='EQ_BAND' param='\(index == 0 ? "preamp" : String(index))' thumb='knob' downthumb='knob' x='\(index * 10)' y='5' w='6' h='58' orientation='vertical'/>"
    }.joined()
    let archive = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="panel" file="panel.bmp"/>
            <bitmap id="texture" file="small.bmp"/>
            <bitmap id="knob" file="knob.bmp"/>
          </elements>
          <container id="main"><layout background="panel">
            <button action="PLAY" image="knob"/>
            <button action="TOGGLE" param="pledit" image="knob" x="12"/>
          </layout></container>
          <groupdef id="eq.controls">\(bands)</groupdef>
          <container id="eq"><layout background="panel">
            <group id="eq.controls" x="20" y="10"/>
          </layout></container>
          <groupdef id="playlist.frame">
            <button action="CONTROLMENU" image="knob" x="10" y="8"/>
            <button action="CLOSE" image="knob" x="-20" relatx="1" y="8"/>
          </groupdef>
          <groupdef id="playlist.content">
            <component param="guid:pl" w="0" relatw="1" h="0" relath="1"/>
          </groupdef>
          <container id="pledit"><layout background="texture" minimum_w="277" minimum_h="116">
            <group id="playlist.frame" w="0" relatw="1" h="0" relath="1"/>
            <group id="playlist.content" x="26" y="48" w="-50" relatw="1" h="-85" relath="1"/>
          </layout></container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("panel.bmp", .file, makeBitmap(width: 222, height: 119)),
        ("small.bmp", .file, makeBitmap(width: 50, height: 50)),
        ("knob.bmp", .file, makeBitmap(width: 7, height: 11))
    ])
    let theme = try WSZImporter.readModern(archive, name: "Textured playlist").theme
    let eq = try #require(theme.modernEqualizer)
    let playlist = try #require(theme.modernPlaylist)
    #expect(eq.size == CGSize(width: 222, height: 119))
    let controls = eq.items.compactMap { item -> Int? in
        guard case let .eqSlider(index, thumb, pressed, vertical) = item.content else { return nil }
        #expect(vertical && item.frame.width == 6 && thumb.rect.width == 7)
        #expect(pressed == thumb)
        return index
    }
    #expect(controls == Array(0...10))
    #expect(playlist.size == CGSize(width: 277, height: 240))
    let holder = try #require(playlist.items.first { if case .playlist = $0.content { true } else { false } })
    #expect(holder.frame == CGRect(x: 26, y: 48, width: 227, height: 155))
    for action: ModernSkin.Action in [.playlistMenu, .close] {
        #expect(playlist.items.contains {
            if case let .bitmap(_, _, command) = $0.content { return command == action }
            return false
        })
    }
    #expect(theme.modernPlayer?.items.contains {
        if case .bitmap(_, _, .playlist) = $0.content { return true }
        return false
    } == true)
}

@Test func modernPlaylistUsesSharedWasabiFrameAndTrackColors() throws {
    let xml = """
    <WinampAbstractionLayer>
      <elements>
        <bitmap id="face" file="sheet.bmp" w="80" h="40"/>
        <bitmap id="component.left" file="sheet.bmp" w="7" h="20"/>
        <bitmap id="component.right" file="sheet.bmp" w="9" h="20"/>
        <bitmap id="component.top.middle" file="sheet.bmp" w="40" h="16"/>
        <bitmap id="component.bottom.middle" file="sheet.bmp" w="40" h="12"/>
        <color id="pledit.text" value="240,246,250"/>
        <color id="pledit.text.current" value="100,220,200"/>
      </elements>
      <container id="main"><layout background="face"><button action="PLAY" image="face"/></layout></container>
      <groupdef id="frame.layout">
        <layer image="component.top.middle" w="0" relatw="1"/>
        <layer image="component.left" y="16"/>
        <layer image="component.right" x="-9" y="16" relatx="1"/>
        <layer image="component.bottom.middle" y="-12" relaty="1"/>
        <text default=":componentname" x="17" y="2" fontsize="10"/>
      </groupdef>
      <container id="Component" dynamic="1" hold="@all@">
        <groupdef id="host.content"><component param="guid:default"/></groupdef>
        <layout minimum_w="150" minimum_h="100">
          <group id="frame.layout" w="0" h="0" relatw="1" relath="1" notify="content,host.content"/>
        </layout>
      </container>
    </WinampAbstractionLayer>
    """
    let archive = try zipFile([
        ("skin.xml", .file, Data(xml.utf8)),
        ("sheet.bmp", .file, makeBitmap(width: 80, height: 40))
    ])
    let report = try WSZImporter.readModern(archive, name: "Shared frame")
    let playlist = try #require(report.theme.modernPlaylist)
    #expect(playlist.size == CGSize(width: 150, height: 100))
    let tracks = try #require(playlist.items.first { if case .playlist = $0.content { true } else { false } })
    #expect(tracks.frame == CGRect(x: 7, y: 16, width: 134, height: 72))
    #expect(playlist.items.contains { if case .text(let text) = $0.content { text.display == .playlistTitle } else { false } })
    #expect(playlist.playlistColors?.text == ThemeColor(240, 246, 250))
    #expect(playlist.playlistColors?.current == ThemeColor(100, 220, 200))
    #expect(!report.diagnostics.contains(.missing("Modern playlist layout")))
}

@Test func modernSkinFitsPrimaryPlayerAndDrawsTemplatedPlaylist() throws {
    let data = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="base" file="base.bmp"/>
            <bitmap id="overlay" file="overlay.bmp"/>
            <bitmap id="detail" file="detail.bmp"/>
          </elements>
          <groupdef id="deck">
            <button action="PLAY" image="detail" x="7" y="7"/>
            <animatedlayer x="50" y="6" w="8" h="8" image="detail"/>
          </groupdef>
          <groupdef id="drawer"><layer image="detail"/></groupdef>
          <container id="main"><layout background="base" w="190" h="48">
            <group id="drawer" x="30" y="4" w="30" h="20"/>
            <group id="drawer" x="30" y="4" w="30" h="20"/>
            <layer image="overlay"/>
            <group id="drawer" x="130" y="10" w="35" h="20"/>
            <group id="deck" x="0" y="0" w="110" h="48"/>
          </layout></container>
          <groupdef id="wasabi.standardframe.statusbar">
            <layer image="base" w="0" relatw="1" h="0" relath="1"/>
            <layer image="detail" sysregion="-2"/>
            <script id="standardframe.script" file="scripts/standardframe.maki" param="12,20,-24,-48,0,0,1,1"/>
          </groupdef>
          <groupdef id="contents">
            <windowholder hold="guid:pl" fitparent="1"/>
          </groupdef>
          <container id="pledit"><layout minimum_w="145" minimum_h="124">
            <Wasabi:StandardFrame:Status content="contents" fitparent="1"/>
          </layout></container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("base.bmp", .file, makeBitmap(width: 190, height: 48)),
        ("overlay.bmp", .file, makeBitmap(width: 110, height: 48)),
        ("detail.bmp", .file, makeBitmap(width: 16, height: 16))
    ])
    let report = try WSZImporter.readModern(data, name: "Static panel")
    let player = try #require(report.theme.modernPlayer)
    #expect(player.size == CGSize(width: 110, height: 48))
    #expect(player.items.count == 4)
    #expect(player.items.contains { item in
        if case let .bitmap(sprite, _, nil) = item.content, item.frame.minX == 50 {
            return sprite.rect.size == CGSize(width: 8, height: 8)
        }
        return false
    })
    let playlist = try #require(report.theme.modernPlaylist)
    let area = try #require(playlist.items.first { if case .playlist = $0.content { true } else { false } })
    #expect(area.frame == CGRect(x: 12, y: 20, width: 121, height: 76))
    #expect(playlist.images.keys.sorted() == ["BASE.BMP"])
    #expect(report.diagnostics.contains(.unsupported("script")))
}

@Test func modernPlaylistTitleUsesItsOwnBackdropAndClearsHeaderControls() throws {
    let data = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="panel" file="panel.bmp"/>
            <bitmap id="titleplate" file="title.bmp"/>
            <bitmap id="button" file="button.bmp"/>
          </elements>
          <container id="main"><layout background="panel">
            <button action="PLAY" image="button" x="5" y="25"/>
          </layout></container>
          <groupdef id="header" background="titleplate" autowidthsource="caption">
            <text id="caption" default=":componentname" w="0" relatw="1" h="21" align="left"/>
          </groupdef>
          <groupdef id="wasabi.standardframe.statusbar">
            <layer image="panel"/>
            <group id="header" x="55" h="21"/>
          </groupdef>
          <container id="pledit"><layout w="160" h="100">
            <Wasabi:StandardFrame:Status fitparent="1"/>
            <windowholder hold="guid:pl" x="5" y="25" w="140" h="65"/>
            <button action="CLOSE" image="button" x="133" y="4"/>
          </layout></container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("panel.bmp", .file, makeBitmap(width: 160, height: 100)),
        ("title.bmp", .file, makeBitmap(width: 8, height: 21)),
        ("button.bmp", .file, makeBitmap(width: 10, height: 10))
    ])
    let report = try WSZImporter.readModern(data, name: "Playlist caption")
    let playlist = try #require(report.theme.modernPlaylist)
    let item = try #require(playlist.items.first { if case .text = $0.content { true } else { false } })
    guard case let .text(text) = item.content else { return }
    #expect(text.display == .playlistTitle)
    #expect(text.alignment == "left")
    #expect(item.frame == CGRect(x: 55, y: 0, width: 76, height: 21))
    #expect(text.backdrop?.path == "TITLE.BMP")
    #expect(playlist.images["TITLE.BMP"] != nil)
    #expect(!playlist.items.contains {
        if case let .bitmap(sprite, _, _) = $0.content { return sprite.path == "TITLE.BMP" }
        return false
    })
}

@Test func modernPlaylistPreservesSubtractivePNGRegionsFromItsFrame() throws {
    let canvas = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    canvas.setFillColor(CGColor(gray: 0, alpha: 1))
    canvas.fill(CGRect(x: 3, y: 0, width: 1, height: 2))
    let mask = try #require(canvas.makeImage())
    let bytes = NSMutableData()
    let png = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(png, mask, nil)
    try #require(CGImageDestinationFinalize(png))
    let archive = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="panel" file="panel.bmp"/>
            <bitmap id="corner" file="corner.png"/>
          </elements>
          <container id="main"><layout background="panel">
            <button action="PLAY" image="panel"/>
          </layout></container>
          <groupdef id="wasabi.standardframe.statusbar" background="panel">
            <layer image="corner" x="-4" relatx="1" y="-4" relaty="1" sysregion="-2"/>
          </groupdef>
          <container id="pledit"><layout w="80" h="60">
            <Wasabi:StandardFrame:Status fitparent="1"/>
            <windowholder hold="guid:pl" x="7" y="7" w="66" h="46"/>
          </layout></container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("panel.bmp", .file, makeBitmap(width: 80, height: 60)),
        ("corner.png", .file, bytes as Data)
    ])
    let report = try WSZImporter.readModern(archive, name: "Rounded playlist")
    let playlist = try #require(report.theme.modernPlaylist)
    let maskItem = try #require(playlist.items.first { if case .subtractRegion = $0.content { true } else { false } })
    #expect(maskItem.frame == CGRect(x: 76, y: 56, width: 4, height: 4))
    #expect(playlist.images["CORNER.PNG"] == bytes as Data)
    #expect(report.theme.modernPlayer?.images["CORNER.PNG"] == nil)
    #expect(!report.diagnostics.contains(.unsupported("region mask")))
}

@Test func modernPlayerKeepsAnimationCellsAndDeclarativePlaybackControls() throws {
    let data = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="panel" file="base.bmp"/>
            <bitmap id="atlas" file="atlas.bmp"/>
            <bitmap id="key" file="atlas.bmp" w="10" h="8"/>
          </elements>
          <container id="main"><layout background="panel">
            <animatedlayer image="atlas" x="14" y="4" w="10" h="8"/>
            <layer image="atlas" x="14" y="5"/>
            <layer image="key" x="14" y="4" alpha="50"/>
            <button action="PLAY" image="key" x="4" y="12"/>
            <status playBitmap="key" stopBitmap="key" x="30" y="10" w="10" h="8"/>
            <vis x="44" y="3" w="34" h="20" colorband1="20,40,60"/>
            <slider action="SEEK" thumb="key" x="20" y="32" w="54" h="9"/>
            <slider action="SEEK" thumb="key" x="20" y="32" w="54" h="9"/>
          </layout></container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("base.bmp", .file, makeBitmap(width: 92, height: 48)),
        ("atlas.bmp", .file, makeBitmap(width: 10, height: 40))
    ])
    let report = try WSZImporter.readModern(data, name: "Controls")
    let player = try #require(report.theme.modernPlayer)
    let layers = player.items.filter { item in
        guard case let .bitmap(image, _, nil) = item.content else { return false }
        return image.path == "ATLAS.BMP"
    }
    #expect(layers.count == 2)
    #expect(layers.allSatisfy { $0.frame.size == CGSize(width: 10, height: 8) })
    #expect(layers.contains { $0.opacity == 50.0 / 255 })
    let seeks = player.items.filter { if case .transportSlider(.seek, _, _, _) = $0.content { true } else { false } }
    #expect(seeks.count == 1)
    #expect(player.items.contains { if case .status = $0.content { true } else { false } })
    #expect(player.items.contains {
        if case let .visualization(colors) = $0.content { colors == [ThemeColor(20,40,60)] } else { false }
    })
    #expect(try JSONDecoder().decode(ThemeManifest.self, from: JSONEncoder().encode(report.theme)) == report.theme)
}

@Test func modernLCDUsesBitmapFontsAndRecognizesTrackReadouts() throws {
    let xml = """
    <WinampAbstractionLayer>
      <elements>
        <bitmap id="face" file="face.bmp"/>
        <bitmapfont id="lcd" file="font.bmp" charwidth="5" charheight="6" hspacing="-1"/>
      </elements>
      <container id="main"><layout id="normal" background="face">
        <button action="PLAY" image="face"/>
        <text display="songname" x="3" y="2" w="40" h="9" font="lcd" align="center" showlen="1"/>
        <text id="Bitrate" display="" x="8" y="15" font="lcd"/>
        <text id="Frequency" x="30" y="15" font="lcd"/>
        <layer id="StereoDis" image="face"/>
      </layout></container>
    </WinampAbstractionLayer>
    """
    let archive = try zipFile([
        ("skin.xml", .file, Data(xml.utf8)),
        ("face.bmp", .file, makeBitmap(width: 84, height: 36)),
        ("font.bmp", .file, makeBitmap(width: 160, height: 18))
    ])
    let player = try #require(WSZImporter.readModern(archive, name: "LCD").theme.modernPlayer)
    let labels = player.items.compactMap { item -> ModernSkin.Text? in
        guard case let .text(text) = item.content else { return nil }
        return text
    }
    #expect(labels.map(\.display) == [.songname, .songbitrate, .songsamplerate])
    let title = try #require(labels.first)
    #expect(title.alignment == "center" && title.showLength == true)
    let font = try #require(title.bitmapFont)
    #expect(font.sourceRect(for: "b") == CGRect(x: 5, y: 0, width: 5, height: 6))
    #expect(font.sourceRect(for: "2") == CGRect(x: 10, y: 6, width: 5, height: 6))
    #expect(font.sourceRect(for: "Я") == nil)
    #expect(player.images["FONT.BMP"] != nil)
    #expect(player.items.contains { if case .channelLabel(_, stereo: true) = $0.content { true } else { false } })
}

@Test func modernBottomDrawerAndSharedPlaylistUseDeclaredPositions() throws {
    let bands = (0...10).map { index in
        "<slider action='EQ_BAND' param='\(index == 0 ? "preamp" : String(index))' thumb='key' x='\(index * 5)' y='8' w='4' h='25' orientation='v'/>"
    }.joined()
    let archive = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="base" file="base.bmp"/>
            <bitmap id="drawer" file="drawer.bmp"/>
            <bitmap id="key" file="key.bmp"/>
          </elements>
          <groupdef id="main.drawer.bottom" background="drawer">
            <button id="ToggleDrawerBottom" image="key" x="50" y="40"/>
            \(bands)
          </groupdef>
          <container id="main"><layout background="base">
            <group id="main.drawer.bottom" x="10" y="15" w="60" h="50"/>
            <button action="PLAY" image="key" x="6" y="1"/>
          </layout></container>
          <groupdef id="wasabi.frame.layout" background="base">
            <layer id="disable.resize.top" x="3" y="3" h="25" w="-8" relatw="1"/>
            <button action="CLOSE" image="key" x="-12" relatx="1" y="5"/>
          </groupdef>
          <groupdef id="component.frame">
            <group id="wasabi.frame.layout" w="0" relatw="1" h="-56" relath="1"/>
            <layer image="base" w="0" relatw="1" h="56" y="-56" relaty="1"/>
          </groupdef>
          <container id="Component" dynamic="1" hold="@all@">
            <groupdef id="component.content">
              <component param="guid:default" x="17" y="19" w="-32" relatw="1" h="-40" relath="1"/>
            </groupdef>
            <layout minimum_w="160" minimum_h="110">
              <group id="component.frame" w="0" relatw="1" h="0" relath="1" notify="content,component.content"/>
            </layout>
          </container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("base.bmp", .file, makeBitmap(width: 100, height: 120)),
        ("drawer.bmp", .file, makeBitmap(width: 60, height: 50)),
        ("key.bmp", .file, makeBitmap(width: 4, height: 4))
    ])
    let theme = try WSZImporter.readModern(archive, name: "Bottom drawer").theme
    let eq = try #require(theme.modernEqualizer)
    #expect(eq.drawerOrigin == CGPoint(x: 10, y: 70))
    for skin in [try #require(theme.modernPlayer), eq] {
        let toggle = try #require(skin.items.first {
            if case .bitmap(_, _, .equalizer) = $0.content { return true }
            return false
        })
        #expect(toggle.equalizerClosedOnly == (skin.drawerOrigin == nil ? true : nil))
    }
    let playlist = try #require(theme.modernPlaylist)
    let area = try #require(playlist.items.first { if case .playlist = $0.content { true } else { false } })
    #expect(area.frame == CGRect(x: 17, y: 30, width: 128, height: 154))
}

@Test func modernEqualizerDrawerUsesOriginalOpenPosition() throws {
    let bands = (0...10).map { index in
        "<slider action='EQ_BAND' param='\(index == 0 ? "preamp" : String(index))' thumb='knob' x='\(index * 4)' y='2' w='4' h='20' orientation='v'/>"
    }.joined()
    let archive = try zipFile([
        ("skin.xml", .file, Data("""
        <WinampAbstractionLayer>
          <elements>
            <bitmap id="base" file="base.bmp"/>
            <bitmap id="deck" file="deck.bmp"/>
            <bitmap id="side" file="side.bmp"/>
            <bitmap id="edge" file="edge.bmp"/>
            <bitmap id="knob" file="knob.bmp"/>
          </elements>
          <groupdef id="main.eq" background="side">
            \(bands)
            <button id="eqtoggle2" x="40" y="24" image="knob" downimage="knob"/>
          </groupdef>
          <groupdef id="drawer.buttons" background="edge">
            <button id="eqtoggle" x="2" y="12" image="knob" downimage="knob"/>
          </groupdef>
          <groupdef id="other"/>
          <groupdef id="main.deck"><button action="PLAY" image="knob"/></groupdef>
          <container id="main"><layout id="normal" background="base" w="142" h="40">
            <group id="main.eq" x="62" y="4" w="48" h="30"/>
            <group id="other" x="62" y="4" w="48" h="30"/>
            <layer image="deck"/>
            <group id="drawer.buttons" x="100" y="3" w="10" h="34"/>
            <group id="other" x="114" y="4" w="26" h="30"/>
            <group id="main.deck" w="110" h="40"/>
          </layout></container>
        </WinampAbstractionLayer>
        """.utf8)),
        ("base.bmp", .file, makeBitmap(width: 140, height: 40)),
        ("deck.bmp", .file, makeBitmap(width: 110, height: 40)),
        ("side.bmp", .file, makeBitmap(width: 48, height: 30)),
        ("edge.bmp", .file, makeBitmap(width: 10, height: 34)),
        ("knob.bmp", .file, makeBitmap(width: 4, height: 4))
    ])
    let theme = try WSZImporter.readModern(archive, name: "Sliding panel").theme
    #expect(theme.modernPlayer?.size == CGSize(width: 110, height: 40))
    #expect(theme.modernEqualizer?.size == CGSize(width: 48, height: 30))
    #expect(theme.modernEqualizer?.drawerOrigin == CGPoint(x: 92, y: 4))
    let player = try #require(theme.modernPlayer)
    let equalizer = try #require(theme.modernEqualizer)
    let closedLayers = player.items.filter { $0.equalizerClosedOnly == true }
    #expect(closedLayers.count == 2)
    let edge = try #require(closedLayers.first)
    #expect(edge.frame == CGRect(x: 100, y: 3, width: 10, height: 34))
    if case let .bitmap(sprite, _, nil) = edge.content {
        #expect(sprite.path == "EDGE.BMP")
    } else {
        Issue.record("Expected the original non-interactive edge artwork")
    }
    for (skin, expectedFrame) in [(player, CGRect(x: 102, y: 15, width: 4, height: 4)),
                                  (equalizer, CGRect(x: 40, y: 24, width: 4, height: 4))] {
        let buttons = skin.items.filter {
            if case .bitmap(_, _, .equalizer) = $0.content { return true }
            return false
        }
        let button = try #require(buttons.first)
        #expect(buttons.count == 1)
        #expect(button.frame == expectedFrame)
        #expect(button.equalizerClosedOnly == (skin.drawerOrigin == nil ? true : nil))
        if case let .bitmap(image, pressed, _) = button.content {
            #expect(image.path == "KNOB.BMP")
            #expect(pressed == image)
        }
    }
    #expect(try JSONDecoder().decode(ThemeManifest.self, from: JSONEncoder().encode(theme)) == theme)
}
