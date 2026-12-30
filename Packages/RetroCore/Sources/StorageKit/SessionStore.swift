import AudioKit
import CoreGraphics
import Foundation
import PlayerDomain

public struct SavedSession: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var queue: [QueueEntry] = []
    public var selectedEntry: UUID?
    public var position: TimeInterval = 0
    public var volume: Float = 1
    public var balance: Float = 0
    public var repeatMode = Player.RepeatMode.off
    public var shuffle = false
    public var shuffleMode: Player.ShuffleMode?
    public var equalizer = EqualizerSettings.flat
    public var equalizerEnabled = false
    public var automaticGenreEQ: Bool?
    public var inputGain: Float?
    public var theme = "glass"
    public var visualizer = "spectrum"
    public var zoom = 1
    public var glassScale: Double?
    public var glassPlaylistSize: CGSize?
    public var remainingTime = false
    public var language: String?
    public var folderPlaylists: [FolderPlaylist]?
    public var nowPlayingFolderBookmark: Data?
    public var localOutputMode: LocalOutputMode?
    public var outputFallback: OutputEQProfile?
    public var outputProfiles: [String: OutputEQProfile]?
    public var windows: [String: Panel] = [:]

    public struct Panel: Codable, Equatable, Sendable {
        public var frame: CGRect
        public var visible: Bool
        public var manuallyPlaced: Bool?
        public var scale: Double?
        public var manuallySized: Bool?
        public var glassAttachment: WindowDocking.Attachment?

        public init(frame: CGRect, visible: Bool, manuallyPlaced: Bool? = nil,
                    scale: Double? = nil, manuallySized: Bool? = nil,
                    glassAttachment: WindowDocking.Attachment? = nil) {
            self.frame = frame
            self.visible = visible
            self.manuallyPlaced = manuallyPlaced
            self.scale = scale
            self.manuallySized = manuallySized
            self.glassAttachment = glassAttachment
        }
    }

    public init() {}

    public var restoredShuffleMode: Player.ShuffleMode {
        shuffleMode ?? (shuffle ? .all : .off)
    }

    public var restoredQueue: [QueueEntry] {
        queue.map { saved in
            var entry = saved
            entry.requiresBookmark = true
            if entry.bookmark == nil && entry.cueFolderAccess == nil || entry.isUnavailable {
                entry.isUnavailable = !entry.hasDirectCueAccess
            }
            return entry
        }
    }

    func validate() throws {
        guard schemaVersion == 1 else { throw SessionStore.StoreError.version }
        guard position.isFinite, position >= 0, volume.isFinite, balance.isFinite,
              (1...4).contains(zoom),
              inputGain.map({ (-12...12).contains($0) }) ?? true,
              glassScale.map({ PanelScaling.isValid(CGFloat($0), minimum: PanelScaling.glassMinimum) && $0 <= 4 }) ?? true,
              glassPlaylistSize.map({ size in
                  [size.width, size.height].allSatisfy { $0.isFinite && $0 > 0 && $0 < 100_000 }
              }) ?? true,
              folderPlaylists.map({ $0.count <= 32 && Set($0.map(\.id)).count == $0.count }) ?? true,
              nowPlayingFolderBookmark.map({ $0.count <= 65_536 }) ?? true,
              outputProfiles.map({ $0.count <= 128 }) ?? true,
              queue.count <= 10_000,
              Set(queue.map(\.id)).count == queue.count,
              queue.allSatisfy({
                  $0.url.isFileURL && ($0.cueTrack?.isValid ?? true) &&
                  ($0.duration.map { $0.isFinite && (0...Double(Int32.max)).contains($0) } ?? true)
              }),
              windows.values.allSatisfy({ panel in
                  let frame = panel.frame
                  if let scale = panel.scale, !PanelScaling.isValid(CGFloat(scale)) { return false }
                  return [frame.minX, frame.minY, frame.width, frame.height].allSatisfy {
                      $0.isFinite && abs($0) < 100_000
                  } && frame.width > 0 && frame.height > 0
              }) else { throw SessionStore.StoreError.invalidState }
    }
}

public struct SessionStore: Sendable {
    public enum StoreError: Error {
        case version, invalidState, tooLarge
    }

    public enum LoadResult {
        case restored(SavedSession)
        case missing
        case recovered(backup: URL)
    }

    private static let maxBytes = 32 * 1024 * 1024
    private let file: URL

    public init(file: URL) { self.file = file }

    public func load() throws -> LoadResult {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .missing
        }
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maxBytes + 1) ?? Data()
        guard data.count <= Self.maxBytes else { throw StoreError.tooLarge }
        do {
            let session = try JSONDecoder().decode(SavedSession.self, from: data)
            try session.validate()
            return .restored(session)
        } catch {
            let parent = file.deletingLastPathComponent()
            let backup = parent.appendingPathComponent("state-recovery-\(UUID().uuidString).json")
            try FileManager.default.copyItem(at: file, to: backup)
            return .recovered(backup: backup)
        }
    }

    public func save(_ session: SavedSession) throws {
        try session.validate()
        let data = try JSONEncoder().encode(session)
        guard data.count <= Self.maxBytes else { throw StoreError.tooLarge }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

public struct FolderPlaylist: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let bookmark: Data
    public let securityScoped: Bool

    public init(url: URL, securityScoped: Bool) throws {
        let access = LocalFileAccess(selectedURL: url)
        id = UUID()
        name = url.lastPathComponent
        self.securityScoped = securityScoped
        bookmark = try access.makeBookmark(readOnlySecurityScope: securityScoped)
    }
}

public struct OutputEQProfile: Codable, Equatable, Sendable {
    public let settings: EqualizerSettings
    public let enabled: Bool

    public init(settings: EqualizerSettings, enabled: Bool) {
        self.settings = settings
        self.enabled = enabled
    }
}
