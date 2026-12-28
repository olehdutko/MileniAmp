import Foundation

public struct ThemeColor: Codable, Equatable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct ThemePalette: Codable, Equatable, Sendable {
    public var background: ThemeColor
    public var panel: ThemeColor
    public var foreground: ThemeColor
    public var accent: ThemeColor
    public var playing: ThemeColor
    public var visualizer: [ThemeColor]
    public var displayBackground: ThemeColor?
    public var playlistSelection: ThemeColor?
    public var playlistFontName: String?

    public init(background: ThemeColor, panel: ThemeColor, foreground: ThemeColor,
                accent: ThemeColor, playing: ThemeColor, visualizer: [ThemeColor],
                displayBackground: ThemeColor? = nil) {
        self.background = background
        self.panel = panel
        self.foreground = foreground
        self.accent = accent
        self.playing = playing
        self.visualizer = visualizer
        self.displayBackground = displayBackground
    }

    public static let glass = ThemePalette(
        background: ThemeColor(9, 18, 35), panel: ThemeColor(13, 27, 49),
        foreground: ThemeColor(233, 245, 255), accent: ThemeColor(118, 203, 255),
        playing: ThemeColor(255, 203, 105),
        visualizer: [ThemeColor(102, 196, 255), ThemeColor(255, 190, 70)],
        displayBackground: ThemeColor(8, 25, 44)
    )

    public static let graphite = ThemePalette(
        background: ThemeColor(28, 33, 41), panel: ThemeColor(32, 36, 43),
        foreground: ThemeColor(236, 240, 246), accent: ThemeColor(94, 212, 245),
        playing: ThemeColor(255, 185, 92), visualizer: [ThemeColor(67, 161, 218), ThemeColor(255, 185, 92)]
    )

    public static let plum = ThemePalette(
        background: ThemeColor(39, 30, 48), panel: ThemeColor(43, 34, 52),
        foreground: ThemeColor(247, 233, 248), accent: ThemeColor(227, 164, 246),
        playing: ThemeColor(255, 196, 140), visualizer: [ThemeColor(181, 112, 228), ThemeColor(255, 196, 140)]
    )

    public static let retro = ThemePalette(
        background: ThemeColor(34, 36, 36), panel: ThemeColor(43, 45, 42),
        foreground: ThemeColor(204, 249, 151), accent: ThemeColor(149, 229, 116),
        playing: ThemeColor(255, 192, 92),
        visualizer: [ThemeColor(96, 195, 96), ThemeColor(255, 174, 75)],
        displayBackground: ThemeColor(13, 27, 18)
    )
}

public struct ThemeManifest: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let palette: ThemePalette
    public let classicBitmaps: [String: Data]?
    public let modernPlayer: ModernSkin?
    public let modernPlaylist: ModernSkin?
    public let modernEqualizer: ModernSkin?

    public var hasClassicPlayer: Bool {
        classicBitmaps?["MAIN.BMP"] != nil && classicBitmaps?["CBUTTONS.BMP"] != nil
    }

    public init(id: UUID = UUID(), name: String, palette: ThemePalette,
                classicBitmaps: [String: Data]? = nil, modernPlayer: ModernSkin? = nil,
                modernPlaylist: ModernSkin? = nil, modernEqualizer: ModernSkin? = nil) {
        self.id = id
        self.name = name
        self.palette = palette
        self.classicBitmaps = classicBitmaps
        self.modernPlayer = modernPlayer
        self.modernPlaylist = modernPlaylist
        self.modernEqualizer = modernEqualizer
    }
}
