import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ModernSkin: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        case previous, play, pause, stop, next, open, minimize, close, playlist, equalizer, shuffle, repeatMode
        case playlistAdd, playlistRemove, playlistSelect, playlistDetails, playlistFiles, playlistMenu, eqToggle, eqPresets
    }

    public struct Sprite: Codable, Equatable, Sendable {
        public let path: String
        public let rect: CGRect
    }

    public struct BitmapFont: Codable, Equatable, Sendable {
        public let sprite: Sprite
        public let cell: CGSize
        public let spacing: Int

        public func sourceRect(for character: Character) -> CGRect? {
            let rows = ["ABCDEFGHIJKLMNOPQRSTUVWXYZ\"@", "0123456789….:()-†!_+\\/[]^&%,=$#", "ÄÖä?*"]
            var key = String(character)
            if !rows[2].contains(key) { key = key.uppercased() }
            guard key.count == 1, let letter = key.first, !letter.isWhitespace else { return nil }
            for (row, characters) in rows.enumerated() {
                if let index = characters.firstIndex(of: letter) {
                    let column = characters.distance(from: characters.startIndex, to: index)
                    let region = CGRect(x: sprite.rect.minX + CGFloat(column) * cell.width,
                                        y: sprite.rect.minY + CGFloat(row) * cell.height,
                                        width: cell.width, height: cell.height)
                    return sprite.rect.contains(region) ? region : nil
                }
            }
            return nil
        }
    }

    public struct Text: Codable, Equatable, Sendable {
        public enum Display: String, Codable, Sendable {
            case literal, songname, time, timeelapsed, timeremaining, playlistTitle
            case songbitrate, songsamplerate, songlength
        }

        public let display: Display
        public let value: String
        public let size: Int
        public let color: ThemeColor?
        public let bitmapFont: BitmapFont?
        public let alignment: String?
        public let showLength: Bool?
        public let backdrop: Sprite?
        public let trueTypePath: String?
    }

    public enum Transport: String, Codable, Equatable, Sendable {
        case seek, volume, pan
    }

    public enum Content: Codable, Equatable, Sendable {
        case bitmap(Sprite, pressed: Sprite?, action: Action?)
        case text(Text)
        case playlist
        case eqSlider(index: Int, thumb: Sprite, pressed: Sprite?, vertical: Bool)
        case eqFallback([Int])
        case transportSlider(Transport, thumb: Sprite, pressed: Sprite?, vertical: Bool)
        case status(stop: Sprite?, play: Sprite?, pause: Sprite?)
        case visualization([ThemeColor])
        case channelLabel(Sprite, stereo: Bool)
        case subtractRegion(Sprite)
    }

    public struct Item: Codable, Equatable, Sendable {
        public let frame: CGRect
        public let content: Content
        public let opacity: Double?
        public let equalizerClosedOnly: Bool?

        init(frame: CGRect, content: Content, opacity: Double? = nil, equalizerClosedOnly: Bool? = nil) {
            self.frame = frame
            self.content = content
            self.opacity = opacity
            self.equalizerClosedOnly = equalizerClosedOnly
        }
    }

    public struct PlaylistColors: Codable, Equatable, Sendable {
        public let text: ThemeColor?
        public let current: ThemeColor?
        public let selection: ThemeColor?
    }

    public let size: CGSize
    public let playlistColors: PlaylistColors?
    public let drawerOrigin: CGPoint?
    public let items: [Item]
    public let images: [String: Data]
}

enum ModernSkinImporter {
    static func hasManifest(_ records: [WSZDirectory.Record]) -> Bool {
        records.contains { !$0.directory && $0.name == "SKIN.XML" && $0.key.split(separator: "/").count <= 2 }
    }

    static func accepts(_ name: String) -> Bool {
        ["XML", "PNG", "BMP", "JPG", "JPEG", "TTF"].contains(String(name.split(separator: ".").last ?? ""))
    }

    static func read(_ files: [String: Data], title: String,
                     diagnostics: [WSZImportReport.Diagnostic]) throws -> WSZImportReport {
        let manifests = files.keys.filter { $0 == "SKIN.XML" || ($0.hasSuffix("/SKIN.XML") && $0.split(separator: "/").count == 2) }
        guard manifests.count == 1, let manifest = manifests.first else { throw WSZImportError.invalidArchive }
        let reader = ModernLayoutReader(files: files, manifest: manifest, diagnostics: diagnostics)
        let skins = try reader.read()
        return WSZImportReport(theme: ThemeManifest(name: title.isEmpty ? "Modern" : title, palette: .graphite,
                                                   modernPlayer: skins.player, modernPlaylist: skins.playlist,
                                                   modernEqualizer: skins.equalizer), diagnostics: reader.diagnostics)
    }
}

private final class ModernNode {
    let tag: String
    let attributes: [String: String]
    let file: String
    var children: [ModernNode] = []
    var frameInsets: [Int]?

    init(_ tag: String, _ attributes: [String: String], file: String) {
        self.tag = tag.lowercased()
        self.attributes = Dictionary(attributes.map { ($0.key.lowercased(), $0.value) },
                                     uniquingKeysWith: { first, _ in first })
        self.file = file
    }

    subscript(_ name: String) -> String? { attributes[name] }
    func number(_ name: String) -> Int? {
        guard let value = self[name], let number = Int(value), (-8192...8192).contains(number) else { return nil }
        return number
    }
}

private final class ModernXML: NSObject, XMLParserDelegate {
    var stack: [ModernNode]
    var count = 0
    var limitHit = false

    init(file: String) { stack = [ModernNode("", [:], file: file)] }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        count += 1
        guard count <= 8192, stack.count <= 33, attributeDict.count <= 64 else {
            limitHit = true
            parser.abortParsing()
            return
        }
        let node = ModernNode(elementName, attributeDict, file: stack[0].file)
        stack.last?.children.append(node)
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        _ = stack.popLast()
    }
}

private final class ModernLayoutReader {
    private let files: [String: Data]
    private let manifest: String
    private let root: String
    private var expandedNodes = 0
    private var parsedNodes = 0
    private var documents: [String: [ModernNode]] = [:]
    private var bitmaps: [String: ModernNode] = [:]
    private var bitmapFonts: [String: ModernNode] = [:]
    private var trueTypeFonts: [String: ModernNode] = [:]
    private var colors: [String: ThemeColor] = [:]
    private var groups: [String: ModernNode] = [:]
    private var containers: [ModernNode] = []
    private var groupSizes: [String: CGSize] = [:]
    private var compactPlayerDrawers: [String: CGPoint] = [:]
    private var items: [ModernSkin.Item] = []
    private var images: [String: Data] = [:]
    private var dimensions: [String: CGSize] = [:]
    private var alphaPNGs: Set<String> = []
    private var pixelCount = 0
    private var renderedNodes = 0
    private(set) var diagnostics: [WSZImportReport.Diagnostic]

    init(files: [String: Data], manifest: String, diagnostics: [WSZImportReport.Diagnostic]) {
        self.files = files
        self.manifest = manifest
        root = manifest.replacingOccurrences(of: "SKIN.XML$", with: "", options: .regularExpression)
        self.diagnostics = diagnostics
    }

    private enum Panel {
        case player, playlist, equalizer

        var ids: [String] {
            switch self {
            case .player: ["main", "player"]
            case .playlist: ["pledit", "playlist", "playlisteditor", "playlist editor", "pl"]
            case .equalizer: ["eq", "equalizer", "player.eq", "player.normal.eq", "player.normal.eq.group"]
            }
        }
    }

    func read() throws -> (player: ModernSkin, playlist: ModernSkin?, equalizer: ModernSkin?) {
        let rootNodes = try document(manifest)
        guard let skin = rootNodes.first(where: { ["winampabstractionlayer", "wasabixml"].contains($0.tag) }) else {
            throw WSZImportError.invalidArchive
        }
        let nodes = try expand(skin.children, stack: [manifest])
        index(nodes)
        indexGroupSizes(nodes)
        guard let player = try layout(for: .player) else { throw WSZImportError.noSupportedResources }
        let playlist = try layout(for: .playlist)
        let equalizer = try layout(for: .equalizer)
        if playlist == nil { add(.missing("Modern playlist layout")) }
        if equalizer == nil {
            add(.missing("Modern equalizer layout"))
        } else if equalizer?.items.contains(where: { if case .eqFallback = $0.content { true } else { false } }) == true {
            add(.missing("Modern equalizer controls"))
        }
        return (player, playlist, equalizer)
    }

    private func layout(for panel: Panel) throws -> ModernSkin? {
        let container = containers.first { container in
            [container["id"], container["name"]].compactMap { $0?.lowercased() }.contains(where: panel.ids.contains)
        }
        let layouts = container?.children.filter { $0.tag == "layout" } ?? []
        let normal = layouts.first(where: { $0["id"]?.lowercased() == "normal" })
        let candidates = [normal ?? layouts.first].compactMap { $0 } +
            (panel == .player ? [] : panel.ids.compactMap { groups[$0] })
        if layouts.count > 1 { add(.unsupported("secondary layouts")) }
        for candidate in candidates {
            if let skin = try renderLayout(candidate, panel: panel) { return skin }
        }
        if panel == .playlist { return try sharedPlaylistLayout() }
        guard panel == .equalizer else { return nil }

        // A Modern skin can declare the EQ as a drawer within the player.
        let drawers = groups.sorted { $0.key < $1.key }.compactMap { _, group -> (node: ModernNode, bands: Int)? in
            let bands = Set(group.children.filter { $0.tag == "slider" }.compactMap(bandIndex))
            return bands.count >= 5 ? (group, bands.count) : nil
        }.sorted { $0.bands > $1.bands }
        for drawer in drawers {
            if let skin = try renderLayout(drawer.node, panel: panel) { return skin }
        }
        return nil
    }

    private func indexGroupSizes(_ nodes: [ModernNode]) {
        for node in nodes {
            if node.tag == "group", let id = node["id"]?.lowercased(), groupSizes[id] == nil,
               (node.number("relatw") ?? 0) == 0, (node.number("relath") ?? 0) == 0,
               let width = node.number("w"), let height = node.number("h"),
               (1...2048).contains(width), (1...2048).contains(height) {
                groupSizes[id] = CGSize(width: width, height: height)
            }
            indexGroupSizes(node.children)
        }
    }

    private func sharedPlaylistLayout() throws -> ModernSkin? {
        guard let container = containers.first(where: {
            $0["dynamic"] == "1" && ($0["hold"]?.lowercased() == "@all@" || isPlaylist($0["hold"] ?? ""))
        }) else { return nil }
        for layout in container.children where layout.tag == "layout" {
            let hosted = layout.children.compactMap { node -> (frame: ModernNode, holder: ModernNode)? in
                guard node.tag == "group",
                      let target = node["notify"]?.split(separator: ",").last?
                        .trimmingCharacters(in: .whitespaces).lowercased(),
                      let holder = groups[target]?.children.first(where: {
                          ["component", "windowholder"].contains($0.tag) &&
                              ($0["param"] ?? $0["hold"])?.lowercased() == "guid:default"
                      }) else { return nil }
                return (node, holder)
            }.first
            guard let hosted,
                  let width = layout.number("w") ?? layout.number("default_w") ?? layout.number("minimum_w") ??
                    container.number("minimum_w"),
                  let height = layout.number("h") ?? layout.number("default_h") ?? layout.number("minimum_h") ??
                    container.number("minimum_h") else { continue }

            let holder = hosted.holder
            let usesHolderBounds = ["x", "y", "w", "h"].contains { holder[$0] != nil }
            let explicitHeight = layout.number("h") != nil || layout.number("default_h") != nil
            let size = CGSize(width: width, height: usesHolderBounds && !explicitHeight ? max(240, height) : height)
            let bounds = CGRect(origin: .zero, size: size)
            let area: CGRect
            if usesHolderBounds {
                let frameBounds = frame(for: hosted.frame, in: bounds, defaultSize: size)
                let body = hosted.frame["id"].flatMap { groups[$0.lowercased()] }?.children.first {
                    $0.tag == "group" && $0["id"]?.lowercased() == "wasabi.frame.layout" &&
                        $0["relath"] == "1" && ($0.number("h") ?? 0) < 0
                }
                var clientBounds = body.map { frame(for: $0, in: frameBounds, defaultSize: frameBounds.size) } ?? bounds
                if let body, let bodyID = body["id"]?.lowercased(), let bodyGroup = groups[bodyID] {
                    let headerBottom = bodyGroup.children.filter {
                        ["disable.resize.top", "wasabi.titlebar"].contains($0["id"]?.lowercased() ?? "")
                    }.map { frame(for: $0, in: clientBounds, defaultSize: .zero).maxY }.max()
                    if let headerBottom, headerBottom > clientBounds.minY {
                        let topInset = min(clientBounds.height, headerBottom - clientBounds.minY + 2)
                        clientBounds = clientBounds.divided(atDistance: topInset, from: .minYEdge).remainder
                    }
                }
                area = frame(for: holder, in: bounds, defaultSize: size).intersection(bounds).intersection(clientBounds)
            } else if let left = try sprite("component.left"), let right = try sprite("component.right"),
                      let top = try sprite("component.top.middle"), let bottom = try sprite("component.bottom.middle") {
                area = CGRect(x: left.rect.width, y: top.rect.height,
                              width: size.width - left.rect.width - right.rect.width,
                              height: size.height - top.rect.height - bottom.rect.height)
            } else {
                continue
            }
            guard !area.isNull, area.width >= 48, area.height >= 30 else { continue }
            if let skin = try renderLayout(layout, panel: .playlist, sharedFrame: (size, area)) { return skin }
        }
        return nil
    }

    private func renderLayout(_ layout: ModernNode, panel: Panel,
                              sharedFrame: (size: CGSize, area: CGRect)? = nil) throws -> ModernSkin? {
        items.removeAll(keepingCapacity: true)
        let background = try sprite(layout["alphabackground"] ?? layout["background"])
        let instance = layout.tag == "groupdef" ? layout["id"].flatMap { groupSizes[$0.lowercased()] } : nil
        var naturalSize = background?.rect.size ?? instance
        if naturalSize == nil, panel == .equalizer, layout.tag == "groupdef",
           let layer = layout.children.first(where: {
               $0.tag == "layer" && ($0.number("x") ?? 0) == 0 && ($0.number("y") ?? 0) == 0 && $0["image"] != nil
           }) {
            naturalSize = try sprite(layer["image"])?.rect.size
        }
        let minimumWidth = layout.number("minimum_w") ?? 0
        let minimumHeight = layout.number("minimum_h") ?? 0
        let naturalWidth = naturalSize.map { Int($0.width) } ?? 0
        let naturalHeight = naturalSize.map { Int($0.height) } ?? 0
        // A small playlist background texture does not define a useful initial viewport.
        let defaultHeight = panel == .playlist && background != nil && naturalHeight < minimumHeight
            ? max(240, minimumHeight) : max(naturalHeight, minimumHeight)
        let width = sharedFrame?.size.width ?? CGFloat(layout.number("w") ?? layout.number("default_w") ??
                                                       max(naturalWidth, minimumWidth))
        let height = sharedFrame?.size.height ?? CGFloat(layout.number("h") ?? layout.number("default_h") ?? defaultHeight)
        guard (1...2048).contains(width), (1...2048).contains(height) else { return nil }
        let declaredBounds = CGRect(x: 0, y: 0, width: width, height: height)
        let compact = panel == .player ? try compactPlayerLayout(layout.children, bounds: declaredBounds) : nil
        let bounds = compact?.bounds ?? declaredBounds
        if compact != nil, let background {
            for node in layout.children where node.tag == "group" {
                guard let id = node["id"]?.lowercased(),
                      let w = node.number("w"), let h = node.number("h"), w > 0, h > 0 else { continue }
                let closed = frame(for: node, in: declaredBounds, defaultSize: .zero)
                let openX = background.rect.width - CGFloat(w)
                guard abs(closed.maxX - bounds.maxX) <= 1, closed.minY >= 0, closed.maxY <= bounds.maxY,
                      openX > closed.minX, openX < bounds.maxX else { continue }
                compactPlayerDrawers[id] = CGPoint(x: openX, y: closed.minY)
            }
        }
        if panel == .player, compact == nil {
            for node in layout.children where node.tag == "group" {
                guard let id = node["id"]?.lowercased(), id.hasSuffix(".drawer.bottom"),
                      let group = groups[id], let width = node.number("w"), let height = node.number("h"),
                      width > 0, height > 0,
                      Set(group.children.filter { $0.tag == "slider" }.compactMap(bandIndex)).count == 11 else { continue }
                let closed = frame(for: node, in: bounds, defaultSize: .zero)
                let openY = bounds.maxY - CGFloat(height)
                guard bounds.contains(closed), openY > closed.minY else { continue }
                compactPlayerDrawers[id] = CGPoint(x: closed.minX, y: openY)
            }
        }
        if let background {
            let frame = compact == nil ? bounds : CGRect(origin: .zero, size: background.rect.size)
            items.append(.init(frame: frame, content: .bitmap(background, pressed: nil, action: nil)))
        }
        let rootGroup = layout.tag == "groupdef" ? layout["id"].map { [$0.lowercased()] } ?? [] : []
        try render(compact?.nodes ?? layout.children, parent: bounds, bounds: bounds, stack: rootGroup, panel: panel)
        if compact != nil, !compactPlayerDrawers.isEmpty,
           !items.contains(where: { if case .bitmap(_, _, .equalizer) = $0.content { true } else { false } }) {
            try renderEqualizerDrawerButton(in: layout.children, parent: declaredBounds, bounds: bounds)
        }
        if panel == .playlist {
            let controls = items.compactMap { item -> CGRect? in
                guard case .bitmap(_, _, .some) = item.content else { return nil }
                return item.frame
            }
            items = items.compactMap { item in
                guard case let .text(text) = item.content, text.backdrop != nil else { return item }
                var area = item.frame.intersection(bounds)
                let nextControl = controls.filter {
                    $0.maxX > area.minX && $0.minY < area.maxY && $0.maxY > area.minY
                }.map(\.minX).min()
                if let nextControl { area.size.width = min(area.width, nextControl - area.minX - 2) }
                guard !area.isNull, area.width > 0 else { return nil }
                return .init(frame: area, content: item.content, opacity: item.opacity)
            }
        }
        if let sharedFrame, !items.contains(where: { if case .playlist = $0.content { true } else { false } }) {
            items.append(.init(frame: sharedFrame.area, content: .playlist))
        }

        var decorative = false
        var playable = false
        var playlist = false
        var bands: Set<Int> = []
        var paths: Set<String> = []
        var regionPaths: Set<String> = []
        for item in items {
            switch item.content {
            case let .bitmap(image, pressed, action):
                paths.insert(image.path)
                if let pressed { paths.insert(pressed.path) }
                decorative = decorative || action == nil
                playable = playable || action == .play
            case .playlist: playlist = true
            case let .eqSlider(index, thumb, pressed, _):
                bands.insert(index)
                paths.insert(thumb.path)
                if let pressed { paths.insert(pressed.path) }
            case let .transportSlider(_, thumb, pressed, _):
                paths.insert(thumb.path)
                if let pressed { paths.insert(pressed.path) }
            case let .status(stop, play, pause):
                for sprite in [stop, play, pause].compactMap({ $0 }) { paths.insert(sprite.path) }
            case let .text(text):
                if let font = text.bitmapFont { paths.insert(font.sprite.path) }
                if let backdrop = text.backdrop { paths.insert(backdrop.path) }
                if let path = text.trueTypePath { paths.insert(path) }
            case let .channelLabel(image, _): paths.insert(image.path)
            case let .subtractRegion(image): regionPaths.insert(image.path)
            case .eqFallback, .visualization: break
            }
        }
        switch panel {
        case .player: guard playable, decorative else { return nil }
        case .playlist: guard playlist, !paths.isEmpty else { return nil }
        case .equalizer: guard decorative || !bands.isEmpty else { return nil }
        }
        var size = bounds.size
        if panel == .equalizer, bands.count < 11 {
            let missing = (0...10).filter { !bands.contains($0) }
            let footerWidth = max(width, CGFloat(missing.count * 70 + 16))
            let footerHeight: CGFloat = 53
            let footer = CGRect(x: 0, y: height, width: footerWidth, height: footerHeight)
            items.append(.init(frame: footer, content: .eqFallback(missing)))
            size = CGSize(width: footerWidth, height: height + footerHeight)
        }
        let playlistColors = panel == .playlist ? ModernSkin.PlaylistColors(
            text: colors["pledit.text"],
            current: colors["pledit.text.current"],
            selection: colors["studio.list.item.selected"]
        ) : nil
        let drawer = panel == .equalizer && bands.count == 11 && layout.tag == "groupdef"
            ? layout["id"].flatMap { compactPlayerDrawers[$0.lowercased()] } : nil
        return ModernSkin(size: size, playlistColors: playlistColors, drawerOrigin: drawer, items: items,
                          images: images.filter { paths.contains($0.key) || regionPaths.contains($0.key) })
    }

    private func renderEqualizerDrawerButton(in nodes: [ModernNode], parent: CGRect, bounds: CGRect) throws {
        // Compact MMD3-style layouts declare the script-driven EQ button in a sibling overlay.
        for node in nodes where node.tag == "group" && node["visible"] != "0" {
            guard let id = node["id"]?.lowercased(), let group = groups[id],
                  let button = group.children.first(where: {
                      $0.tag == "button" && $0["id"]?.lowercased() == "eqtoggle" && $0["action"] == nil &&
                          $0["visible"] != "0" && $0["ghost"] != "1" && $0["alpha"] != "0"
                  }), let image = try sprite(button["image"]) else { continue }
            let overlay = frame(for: node, in: parent, defaultSize: .zero)
            let rect = frame(for: button, in: overlay, defaultSize: image.rect.size)
            guard rect.width > 0, rect.height > 0, bounds.contains(rect) else { continue }
            if let background = try sprite(group["background"]), overlay.width > 0, overlay.height > 0,
               bounds.contains(overlay) {
                items.append(.init(frame: overlay, content: .bitmap(background, pressed: nil, action: nil),
                                   equalizerClosedOnly: true))
            }
            let pressed = try sprite(button["downimage"])
            items.append(.init(frame: rect, content: .bitmap(image, pressed: pressed, action: .equalizer),
                               equalizerClosedOnly: true))
            return
        }
    }

    private func compactPlayerLayout(_ nodes: [ModernNode], bounds: CGRect)
        throws -> (bounds: CGRect, nodes: [ModernNode])? {
        let siblings = nodes.filter { $0.tag == "group" && $0["visible"] != "0" }
        guard siblings.count >= 3, let player = siblings.last,
              let id = player["id"]?.lowercased(), let group = groups[id],
              group.children.contains(where: { $0.tag == "button" && $0["action"]?.lowercased() == "play" }),
              let width = player.number("w"), let height = player.number("h"),
              (player.number("x") ?? 0) == 0, (player.number("y") ?? 0) == 0,
              width > 0, CGFloat(width) < bounds.width, CGFloat(height) == bounds.height else { return nil }
        let primary = CGRect(x: 0, y: 0, width: width, height: height)
        let otherFrames = siblings.dropLast().map { frame(for: $0, in: bounds, defaultSize: .zero) }
        guard otherFrames.contains(where: { $0.minX >= primary.maxX }),
              Set(otherFrames.map { [$0.minX, $0.minY, $0.width, $0.height] }).count < otherFrames.count else { return nil }
        for overlay in nodes where overlay.tag == "layer" && (overlay.number("x") ?? 0) == 0 &&
            (overlay.number("y") ?? 0) == 0 {
            if try sprite(overlay["image"])?.rect.size == primary.size {
                add(.unsupported("alternate player drawers"))
                return (primary, [overlay, player])
            }
        }
        return nil
    }

    private func document(_ path: String) throws -> [ModernNode] {
        if let nodes = documents[path] { return nodes }
        guard let data = files[path], var xml = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .windowsCP1252), !xml.utf8.contains(0),
              !xml.lowercased().contains("<!doctype") else { throw WSZImportError.invalidArchive }
        if xml.hasPrefix("\u{FEFF}") { xml.removeFirst() }
        xml = xml.trimmingCharacters(in: .whitespacesAndNewlines)
        if xml.hasPrefix("<?xml "), let end = xml.range(of: "?>") {
            xml.removeSubrange(xml.startIndex..<end.upperBound)
        }

        // Includes may hold XML fragments with several top-level elements.
        let delegate = ModernXML(file: path)
        let parser = XMLParser(data: Data(("<fragment>" + xml + "</fragment>").utf8))
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate
        guard parser.parse() else {
            throw delegate.limitHit ? WSZImportError.limitExceeded : WSZImportError.invalidArchive
        }
        parsedNodes += delegate.count
        guard parsedNodes <= 16_384 else { throw WSZImportError.limitExceeded }
        guard let nodes = delegate.stack.first?.children.first?.children else { throw WSZImportError.invalidArchive }
        documents[path] = nodes
        return nodes
    }

    private func expand(_ nodes: [ModernNode], stack: [String]) throws -> [ModernNode] {
        var result: [ModernNode] = []
        for node in nodes {
            try Task.checkCancellation()
            expandedNodes += 1
            guard expandedNodes <= 16_384 else { throw WSZImportError.limitExceeded }
            if node.tag == "include" {
                guard let reference = node["file"], let path = resolve(reference, from: node.file, extension: "XML") else {
                    add(.missing(node["file"] ?? "include"))
                    continue
                }
                guard !stack.contains(path) else { throw WSZImportError.invalidArchive }
                guard stack.count < 16 else { throw WSZImportError.limitExceeded }
                result += try expand(document(path), stack: stack + [path])
            } else if !["script", "scripts"].contains(node.tag) {
                let expanded = ModernNode(node.tag, node.attributes, file: node.file)
                if node.tag == "groupdef", node["id"]?.lowercased().hasPrefix("wasabi.standardframe.") == true {
                    expanded.frameInsets = standardFrameInsets(node.children)
                }
                expanded.children = try expand(node.children, stack: stack)
                result.append(expanded)
            } else {
                add(.unsupported("script"))
            }
        }
        return result
    }

    private func standardFrameInsets(_ nodes: [ModernNode]) -> [Int]? {
        guard let marker = nodes.first(where: {
            $0.tag == "script" && $0["id"]?.lowercased() == "standardframe.script" &&
                $0["file"]?.lowercased().split(whereSeparator: { $0 == "/" || $0 == "\\" }).last == "standardframe.maki"
        }), let param = marker["param"] else { return nil }
        let fields = param.split(separator: ",", omittingEmptySubsequences: false)
        let values = fields.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard fields.count == 8, values.count == 8, values.prefix(4).allSatisfy({ (-2048...2048).contains($0) }),
              values.suffix(4).allSatisfy({ (0...1).contains($0) }) else { return nil }
        return values
    }

    private func index(_ nodes: [ModernNode]) {
        for node in nodes {
            switch node.tag {
            case "elements", "colors", "winampabstractionlayer", "wasabixml": index(node.children)
            case "color":
                if let id = node["id"]?.lowercased(), let value = color(node["value"]) { colors[id] = value }
            case "bitmap":
                if let id = node["id"]?.lowercased() { bitmaps[id] = node }
            case "bitmapfont":
                if let id = node["id"]?.lowercased() { bitmapFonts[id] = node }
            case "truetypefont":
                if let id = node["id"]?.lowercased() { trueTypeFonts[id] = node }
            case "groupdef":
                if let id = node["id"]?.lowercased() { groups[id] = node }
            case "container":
                containers.append(node)
                index(node.children.filter { ["groupdef", "elements", "colors"].contains($0.tag) })
            case "skininfo", "include": break
            default: add(.unsupported(node.tag))
            }
        }
    }

    private func render(_ nodes: [ModernNode], parent: CGRect, bounds: CGRect, stack: [String],
                        panel: Panel, titleBackdrop: (id: String, sprite: ModernSkin.Sprite)? = nil) throws {
        let animations = Dictionary(grouping: nodes.filter { $0.tag == "animatedlayer" }) {
            $0["image"]?.lowercased() ?? ""
        }
        for node in nodes {
            try Task.checkCancellation()
            guard items.count < 512 else { throw WSZImportError.limitExceeded }
            renderedNodes += 1
            guard renderedNodes <= 4096 else { throw WSZImportError.limitExceeded }
            let alpha = node.number("alpha").map { Double(min(255, max(0, $0))) / 255 }
            if node["visible"] == "0" || alpha == 0 { continue }
            if node["sysregion"] == "-2" {
                if panel == .playlist, node.tag == "layer",
                   let image = try sprite(node["image"]), alphaPNGs.contains(image.path) {
                    let rect = frame(for: node, in: parent, defaultSize: image.rect.size)
                    if rect.width > 0, rect.height > 0, bounds.intersects(rect) {
                        items.append(.init(frame: rect, content: .subtractRegion(image), opacity: alpha))
                    }
                } else {
                    add(.unsupported("region mask"))
                }
                continue
            }
            if let inherited = node["inherit_group"], !inherited.isEmpty {
                add(.unsupported(inherited))
                continue
            }

            switch node.tag {
            case "wasabi:standardframe", "wasabi:standardframe:static", "wasabi:standardframe:nostatus",
                 "wasabi:standardframe:status":
                guard panel == .playlist else { continue }
                let frame = frame(for: node, in: parent, defaultSize: parent.size)
                let style = switch node.tag {
                case "wasabi:standardframe:static": "static"
                case "wasabi:standardframe:nostatus": "nostatusbar"
                default: "statusbar"
                }
                let template = groups["wasabi.standardframe." + style]
                if let template {
                    try renderGroup(template, in: frame, bounds: bounds, stack: stack, panel: panel)
                }
                if let id = node["content"]?.lowercased(), let content = groups[id] {
                    let area = template?.frameInsets.map { frameContent(in: frame, values: $0) } ?? frame
                    try renderGroup(content, in: area, bounds: bounds, stack: stack, panel: panel)
                }
            case "group":
                guard let id = node["id"]?.lowercased(), let group = groups[id] else {
                    add(.missing(node["id"] ?? "group"))
                    continue
                }
                let size = CGSize(width: CGFloat(group.number("w") ?? Int(parent.width)),
                                  height: CGFloat(group.number("h") ?? Int(parent.height)))
                let start = items.count
                try renderGroup(group, in: frame(for: node, in: parent, defaultSize: size),
                                bounds: bounds, stack: stack, panel: panel)
                if panel == .player, id.hasSuffix(".drawer.bottom"), compactPlayerDrawers[id] != nil {
                    for index in start..<items.count {
                        let item = items[index]
                        items[index] = .init(frame: item.frame, content: item.content, opacity: item.opacity,
                                             equalizerClosedOnly: true)
                    }
                }
            case "animatedlayer":
                guard let image = try sprite(node["image"]), let width = node.number("w"), let height = node.number("h"),
                      width > 0, height > 0, CGFloat(width) <= image.rect.width,
                      CGFloat(height) <= image.rect.height else { continue }
                let source = CGRect(x: image.rect.minX, y: image.rect.minY, width: CGFloat(width), height: CGFloat(height))
                let first = ModernSkin.Sprite(path: image.path, rect: source)
                let frame = frame(for: node, in: parent, defaultSize: source.size)
                guard frame.size.width > 0, frame.size.height > 0, bounds.intersects(frame) else { continue }
                items.append(.init(frame: frame, content: .bitmap(first, pressed: nil, action: nil), opacity: alpha))
                add(.unsupported("bitmap animation"))
            case "layer", "button", "togglebutton":
                guard let image = try sprite(node["image"]) else { continue }
                let frame = frame(for: node, in: parent, defaultSize: image.rect.size)
                guard frame.size.width > 0, frame.size.height > 0, bounds.intersects(frame) else { continue }
                if node.tag == "layer", let imageID = node["image"]?.lowercased(),
                   animations[imageID]?.contains(where: { animation in
                       guard let width = animation.number("w"), let height = animation.number("h"),
                             width > 0, height > 0,
                             CGFloat(width) < image.rect.width || CGFloat(height) < image.rect.height else { return false }
                       let animatedFrame = self.frame(for: animation, in: parent, defaultSize: image.rect.size)
                       return abs(animatedFrame.minX - frame.minX) <= 2 && abs(animatedFrame.minY - frame.minY) <= 2
                   }) == true {
                    continue
                }
                if panel == .player, node.tag == "layer", let id = node["id"]?.lowercased(),
                   ["monodis", "stereodis"].contains(id) {
                    items.append(.init(frame: frame, content: .channelLabel(image, stereo: id == "stereodis"), opacity: alpha))
                    continue
                }
                let closesDrawer = panel == .equalizer && stack.contains(where: { compactPlayerDrawers[$0] != nil }) &&
                    node.tag == "button" && node["id"]?.lowercased() == "eqtoggle2" &&
                    node["action"] == nil && node["ghost"] != "1"
                let togglesBottomDrawer = node["id"]?.lowercased() == "toggledrawerbottom" &&
                    node["action"] == nil && node["ghost"] != "1" && stack.contains {
                        $0.hasSuffix(".drawer.bottom") && compactPlayerDrawers[$0] != nil
                    }
                let action: ModernSkin.Action? = switch node.tag {
                case "layer": nil
                case "button" where closesDrawer || togglesBottomDrawer: .equalizer
                default: buttonAction(node, panel: panel)
                }
                if node.tag != "layer" && action == nil { add(.unsupported(node["action"] ?? node.tag)) }
                let pressed = action == nil ? nil : try sprite(node["downimage"])
                items.append(.init(frame: frame, content: .bitmap(image, pressed: pressed, action: action), opacity: alpha))
            case "windowholder", "component":
                let hold = node["hold"] ?? node["component"] ?? node["param"] ?? ""
                guard panel == .playlist, hold.split(separator: ";").contains(where: { isPlaylist(String($0)) }) else {
                    add(.unsupported(node.tag))
                    continue
                }
                let frame = frame(for: node, in: parent, defaultSize: parent.size).intersection(bounds)
                guard frame.width >= 48, frame.height >= 30 else { continue }
                if !items.contains(where: { if case .playlist = $0.content { true } else { false } }) {
                    items.append(.init(frame: frame, content: .playlist))
                }
            case "slider":
                if node["ghost"] == "1" { continue }
                let band = panel == .equalizer ? bandIndex(node) : nil
                let transport = panel == .playlist ? nil : node["action"].flatMap { ModernSkin.Transport(rawValue: $0.lowercased()) }
                guard band != nil || transport != nil, let thumb = try sprite(node["thumb"]) else {
                    add(.unsupported(node["action"] ?? node.tag))
                    continue
                }
                let frame = frame(for: node, in: parent, defaultSize: thumb.rect.size)
                let vertical = ["vertical", "v"].contains(node["orientation"]?.lowercased() ?? "")
                let travel = vertical ? frame.height - thumb.rect.height : frame.width - thumb.rect.width
                let crossSize = vertical ? frame.width : frame.height
                let thumbCrossSize = vertical ? thumb.rect.width : thumb.rect.height
                guard travel > 0, crossSize > 0, band != nil || crossSize >= thumbCrossSize,
                      bounds.contains(frame) else { continue }
                let pressed = try sprite(node["downthumb"])
                if let band {
                    items.append(.init(frame: frame, content: .eqSlider(index: band, thumb: thumb, pressed: pressed,
                                                                       vertical: vertical), opacity: alpha))
                } else if let transport, !items.contains(where: {
                    guard $0.frame == frame, case let .transportSlider(kind, _, _, _) = $0.content else { return false }
                    return kind == transport
                }) {
                    items.append(.init(frame: frame, content: .transportSlider(transport, thumb: thumb, pressed: pressed,
                                                                              vertical: vertical), opacity: alpha))
                }
            case "status" where panel == .player:
                let stop = try sprite(node["stopbitmap"])
                let play = try sprite(node["playbitmap"])
                let pause = try sprite(node["pausebitmap"])
                guard let base = stop ?? play ?? pause else { continue }
                let frame = frame(for: node, in: parent, defaultSize: base.rect.size)
                guard frame.size.width > 0, frame.size.height > 0, bounds.intersects(frame) else { continue }
                items.append(.init(frame: frame, content: .status(stop: stop, play: play, pause: pause), opacity: alpha))
            case "vis" where panel == .player:
                let frame = frame(for: node, in: parent, defaultSize: .zero)
                guard frame.width > 2, frame.height > 2, bounds.contains(frame) else { continue }
                let colors = (1...16).compactMap { color(node["colorband" + String($0)]) }
                items.append(.init(frame: frame, content: .visualization(colors), opacity: alpha))
            case "text":
                let declared = node["display"]?.lowercased() ?? ""
                let id = node["id"]?.lowercased() ?? ""
                let display = if panel == .playlist && node["default"]?.lowercased() == ":componentname" {
                    "playlistTitle"
                } else if declared.isEmpty {
                    switch id {
                    case "bitrate": "songbitrate"
                    case "frequency", "samplerate": "songsamplerate"
                    default: "literal"
                    }
                } else {
                    declared
                }
                guard let kind = ModernSkin.Text.Display(rawValue: display) else {
                    add(.unsupported(display))
                    continue
                }
                let font = try font(node["font"])
                let fontSize = min(72, max(6, node.number("fontsize") ?? font.map { Int($0.cell.height) } ?? 12))
                let frame = frame(for: node, in: parent, defaultSize: CGSize(width: parent.width, height: CGFloat(fontSize + 4)))
                guard frame.size.width > 0, frame.size.height > 0, bounds.intersects(frame) else { continue }
                let text = ModernSkin.Text(display: kind, value: String((node["text"] ?? "").prefix(1024)),
                                           size: fontSize, color: color(node["color"]), bitmapFont: font,
                                           alignment: node["align"]?.lowercased(),
                                           showLength: node["showlen"] == "1" ? true : nil,
                                           backdrop: kind == .playlistTitle && titleBackdrop?.id == id ? titleBackdrop?.sprite : nil,
                                           trueTypePath: trueTypePath(node["font"]))
                items.append(.init(frame: frame, content: .text(text), opacity: alpha))
            default: add(.unsupported(node.tag))
            }
        }
    }

    private func renderGroup(_ group: ModernNode, in frame: CGRect, bounds: CGRect, stack: [String],
                             panel: Panel) throws {
        guard frame.size.width > 0, frame.size.height > 0, let id = group["id"]?.lowercased() else { return }
        guard !stack.contains(id) else { throw WSZImportError.invalidArchive }
        guard stack.count < 16 else { throw WSZImportError.limitExceeded }
        var titleBackdrop: (id: String, sprite: ModernSkin.Sprite)?
        if let background = try sprite(group["background"]), bounds.intersects(frame) {
            if panel == .playlist, let source = group["autowidthsource"]?.lowercased(),
               group.children.contains(where: {
                   $0.tag == "text" && $0["id"]?.lowercased() == source &&
                       $0["default"]?.lowercased() == ":componentname"
               }) {
                titleBackdrop = (source, background)
            } else {
                items.append(.init(frame: frame, content: .bitmap(background, pressed: nil, action: nil)))
            }
        }
        try render(group.children, parent: frame, bounds: bounds, stack: stack + [id], panel: panel,
                   titleBackdrop: titleBackdrop)
    }

    private func frameContent(in frame: CGRect, values: [Int]) -> CGRect {
        let width = frame.width
        let height = frame.height
        let spans = [width, height, width, height]
        let parts = (0..<4).map { CGFloat(values[$0]) + CGFloat(values[$0 + 4]) * spans[$0] }
        guard parts[2] > 0, parts[3] > 0 else { return .null }
        return CGRect(x: frame.minX + parts[0], y: frame.minY + parts[1], width: parts[2], height: parts[3])
    }

    private func frame(for node: ModernNode, in parent: CGRect, defaultSize: CGSize) -> CGRect {
        func coordinate(_ key: String, fallback: CGFloat, span: CGFloat) -> CGFloat {
            guard let configured = node.number(key) else { return fallback }
            let value = CGFloat(configured)
            return switch node["relat" + key] {
            case "1": span + value
            case "2": span * value / 100
            default: value
            }
        }
        return CGRect(x: parent.minX + coordinate("x", fallback: 0, span: parent.width),
                      y: parent.minY + coordinate("y", fallback: 0, span: parent.height),
                      width: coordinate("w", fallback: defaultSize.width, span: parent.width),
                      height: coordinate("h", fallback: defaultSize.height, span: parent.height))
    }

    private func bandIndex(_ node: ModernNode) -> Int? {
        switch node["action"]?.lowercased() {
        case "eq_preamp": return 0
        case "eq_band":
            if node["param"]?.lowercased() == "preamp" { return 0 }
            if let index = node.number("param"), (1...10).contains(index) { return index }
            return nil
        default: return nil
        }
    }

    private func isPlaylist(_ value: String) -> Bool {
        ["pledit", "guid:pl", "guid:playlist", "guid:{45f3f7c1-a6f3-4ee6-a15e-125e92fc3f8d}"]
            .contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    private func color(_ value: String?) -> ThemeColor? {
        let rgb = value?.split(separator: ",").compactMap { UInt8($0.trimmingCharacters(in: .whitespaces)) }
        guard let rgb, rgb.count == 3 else { return nil }
        return ThemeColor(rgb[0], rgb[1], rgb[2])
    }

    private func buttonAction(_ node: ModernNode, panel: Panel) -> ModernSkin.Action? {
        guard node["ghost"] != "1" else { return nil }
        return switch node["action"]?.lowercased() {
        case "prev": .previous
        case "play": .play
        case "pause": .pause
        case "stop": .stop
        case "next": .next
        case "eject": .open
        case "minimize": .minimize
        case "close": .close
        case "toggle_shuffle": .shuffle
        case "toggle_repeat": .repeatMode
        case "toggle" where isPlaylist(node["param"] ?? ""): .playlist
        case "toggle" where ["eq", "guid:eq"].contains(node["param"]?.lowercased() ?? ""): .equalizer
        case "controlmenu" where panel == .playlist: .playlistMenu
        case "pe_add" where panel == .playlist: .playlistAdd
        case "pe_rem" where panel == .playlist: .playlistRemove
        case "pe_sel" where panel == .playlist: .playlistSelect
        case "pe_misc" where panel == .playlist: .playlistDetails
        case "pe_list" where panel == .playlist: .playlistFiles
        case "eq_toggle" where panel == .equalizer: .eqToggle
        case "menu" where panel == .equalizer && node["param"]?.lowercased() == "presets": .eqPresets
        default: nil
        }
    }

    private func trueTypePath(_ id: String?) -> String? {
        guard let id, let definition = trueTypeFonts[id.lowercased()], let file = definition["file"],
              let path = resolve(file, from: definition.file), path.hasSuffix(".TTF"), let data = files[path] else {
            return nil
        }
        if images[path] == nil {
            guard data.count <= 512 * 1024, let provider = CGDataProvider(data: data as CFData),
                  CGFont(provider) != nil else {
                add(.invalidResource(path))
                return nil
            }
            images[path] = data
        }
        return path
    }

    private func font(_ id: String?) throws -> ModernSkin.BitmapFont? {
        guard let id, let definition = bitmapFonts[id.lowercased()],
              let width = definition.number("charwidth"), let height = definition.number("charheight"),
              (1...128).contains(width), (1...128).contains(height),
              let atlas = try sprite(id, using: definition) else { return nil }
        let spacing = max(1 - width, min(128, definition.number("hspacing") ?? 0))
        return .init(sprite: atlas, cell: CGSize(width: width, height: height), spacing: spacing)
    }

    private func sprite(_ id: String?, using definition: ModernNode? = nil) throws -> ModernSkin.Sprite? {
        guard let id, !id.isEmpty else { return nil }
        guard let bitmap = definition ?? bitmaps[id.lowercased()], let file = bitmap["file"],
              let path = resolve(file, from: bitmap.file), let data = files[path] else {
            add(.missing(id))
            return nil
        }
        if dimensions[path] == nil {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(source) as String?,
                  [UTType.png.identifier, UTType.bmp.identifier, UTType.jpeg.identifier].contains(type),
                  CGImageSourceGetCount(source) == 1,
                  let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = metadata[kCGImagePropertyPixelWidth] as? Int, let h = metadata[kCGImagePropertyPixelHeight] as? Int,
                  (1...4096).contains(w), (1...4096).contains(h), w * h <= 4_194_304,
                  CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                add(.invalidResource(path))
                return nil
            }
            pixelCount += w * h
            guard pixelCount <= 12_582_912 else { throw WSZImportError.limitExceeded }
            dimensions[path] = CGSize(width: w, height: h)
            if type == UTType.png.identifier, metadata[kCGImagePropertyHasAlpha] as? Bool == true {
                alphaPNGs.insert(path)
            }
            images[path] = data
        }
        guard let size = dimensions[path] else { return nil }
        let w = bitmap.number("w") ?? Int(size.width)
        let h = bitmap.number("h") ?? Int(size.height)
        let rect = CGRect(x: bitmap.number("x") ?? 0, y: bitmap.number("y") ?? 0, width: w, height: h)
        guard w > 0, h > 0, CGRect(origin: .zero, size: size).contains(rect) else {
            add(.invalidResource(id))
            return nil
        }
        return .init(path: path, rect: rect)
    }

    private func resolve(_ reference: String, from file: String, extension requiredExtension: String? = nil) -> String? {
        let ref = reference.replacingOccurrences(of: "\\", with: "/").precomposedStringWithCanonicalMapping.uppercased()
        let parts = ref.split(separator: "/", omittingEmptySubsequences: false)
        guard !ref.contains(":"), !ref.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              requiredExtension.map({ ref.hasSuffix("." + $0) }) ?? true else { return nil }
        let folder = file.lastIndex(of: "/").map { String(file[...$0]) } ?? ""
        return [root + ref, folder + ref].first { $0.hasPrefix(root) && files[$0] != nil }
    }

    private func add(_ diagnostic: WSZImportReport.Diagnostic) {
        if diagnostics.count < 256 && !diagnostics.contains(diagnostic) { diagnostics.append(diagnostic) }
    }
}
