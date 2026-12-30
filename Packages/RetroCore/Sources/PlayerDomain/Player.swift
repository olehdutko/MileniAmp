import Foundation

public struct QueueEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let url: URL
    public var title: String?
    public var cueTrack: CueTrack?
    public var cueFolderAccess: CueFolderAccess?
    public var duration: TimeInterval?
    public var watchedFolderID: UUID?
    public var isUnavailable: Bool
    public var bookmark: Data?
    public var bookmarkHasSecurityScope: Bool?
    public var requiresBookmark: Bool

    public init(id: UUID = UUID(), url: URL, title: String? = nil,
                duration: TimeInterval? = nil, cueTrack: CueTrack? = nil, isUnavailable: Bool = false,
                bookmark: Data? = nil, bookmarkHasSecurityScope: Bool? = nil, requiresBookmark: Bool = false) {
        self.id = id
        self.url = url
        self.title = title
        self.cueTrack = cueTrack
        self.isUnavailable = isUnavailable
        self.bookmark = bookmark
        self.bookmarkHasSecurityScope = bookmarkHasSecurityScope
        self.requiresBookmark = requiresBookmark
        self.duration = duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
    public func matchesSearch(_ query: String, metadata: [String] = []) -> Bool {
        let fields = [title ?? "", url.deletingPathExtension().lastPathComponent] + metadata
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            fields.contains { $0.range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

}

public struct PlaybackTags: Equatable, Sendable {
    let artist: String?
    let albumArtist: String?
    let album: String?
    let genres: Set<String>

    public init(artist: String? = nil, albumArtist: String? = nil, album: String? = nil, genre: String? = nil) {
        self.artist = Self.normalize(artist)
        self.albumArtist = Self.normalize(albumArtist)
        self.album = Self.normalize(album)
        genres = Self.genreTags(genre)
    }

    private static func normalize(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return normalized.isEmpty ? nil : normalized
    }

    private static func genreTags(_ value: String?) -> Set<String> {
        Set((value ?? "").split { ";,|/".contains($0) }.compactMap { normalize(String($0)) })
    }

    private init(artist: String?, albumArtist: String?, album: String?, genres: Set<String>) {
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.genres = genres
    }

    func applying(_ cue: CueTrack?) -> Self {
        guard let cue else { return self }
        return Self(artist: Self.normalize(cue.performer) ?? artist,
                    albumArtist: Self.normalize(cue.albumPerformer) ?? albumArtist,
                    album: Self.normalize(cue.album) ?? album,
                    genres: cue.genre.map(Self.genreTags) ?? genres)
    }
}

public struct Player: Sendable {
    public enum Phase: String, Sendable {
        case idle, loading, ready, playing, paused, seeking, stopped, failed
    }

    public enum RepeatMode: String, CaseIterable, Codable, Sendable {
        case off, one, album, artist, all
    }

    public enum ShuffleMode: String, CaseIterable, Codable, Sendable {
        case off, all, artist, album, genre
    }

    public enum Failure: String, Sendable {
        case fileUnavailable, outputUnavailable, outputInterrupted, castMediaUnavailable
        case exclusiveTrackUnavailable, exclusiveFormatUnavailable, exclusiveDeviceUnavailable, sampleRateUnavailable
    }

    public enum Effect: Equatable, Sendable {
        case load(QueueEntry, UInt64)
        case seek(TimeInterval, UInt64)
        case play, pause, stop
        case volume(Float), balance(Float)
    }

    public enum Event: Sendable {
        case loaded(UInt64, TimeInterval)
        case sought(UInt64, TimeInterval)
        case ended(UInt64)
        case interrupted(UInt64, TimeInterval)
        case failed(UInt64, Failure)
    }

    public private(set) var entries: [QueueEntry] = []
    public private(set) var active: QueueEntry?
    public private(set) var phase: Phase = .idle
    public private(set) var generation: UInt64 = 0
    public private(set) var position: TimeInterval = 0
    public private(set) var volume: Float = 1
    public private(set) var balance: Float = 0
    public private(set) var failure: Failure?
    public private(set) var shuffleMode: ShuffleMode = .off
    public var shuffleEnabled: Bool { shuffleMode != .off }
    public var repeatMode: RepeatMode = .off {
        didSet {
            guard oldValue != repeatMode else { return }
            repeatAnchor = active
            syncShuffle()
        }
    }

    public var nextAutomaticEntry: QueueEntry? {
        guard phase == .playing || phase == .paused else { return nil }
        var preview = self
        guard case let .load(entry, _)? = preview.advance(automatic: true).first else { return nil }
        return entry
    }

    public var durationSummary: (known: TimeInterval, isIncomplete: Bool) {
        (entries.reduce(0) { $0 + ($1.duration ?? 0) }, entries.contains { $0.duration == nil })
    }

    private var resumePhase: Phase = .ready
    private var restoredPosition: TimeInterval?
    private var isLoaded = false
    private var detachedFollowers: [UUID]?
    private var automaticAttempts = 0
    private var shuffle: ShuffleOrder
    private var shuffleIDs: [UUID] = []
    private var playbackTags: [URL: PlaybackTags] = [:]
    private var repeatAnchor: QueueEntry?
    private var shuffleAnchor: QueueEntry?

    public init(shuffleSeed: UInt64? = nil) {
        shuffle = ShuffleOrder(seed: shuffleSeed ?? UInt64.random(in: .min ... .max))
    }

    public mutating func append(_ batch: [QueueEntry]) {
        var ids = Set(entries.map(\.id))
        entries.append(contentsOf: batch.filter { ids.insert($0.id).inserted })
        syncShuffle()
    }

    public mutating func updateWatchedFolder(_ id: UUID, present: Set<URL>, additions: [QueueEntry]) {
        let removed = entries.filter {
            $0.watchedFolderID == id && !present.contains($0.url.standardizedFileURL)
        }.map(\.id)
        if !removed.isEmpty { remove(Set(removed)) }
        let existing = Set(entries.filter { $0.watchedFolderID == id }.map { $0.url.standardizedFileURL })
        let room = max(0, 10_000 - entries.count)
        guard room > 0 else { return }
        var seen = existing
        var batch: [QueueEntry] = []
        for entry in additions where entry.watchedFolderID == id {
            let url = entry.url.standardizedFileURL
            guard present.contains(url), seen.insert(url).inserted else { continue }
            batch.append(entry)
            if batch.count == room { break }
        }
        append(batch)
    }

    public mutating func restore(_ items: [QueueEntry], selected: UUID?, lastPosition: TimeInterval) {
        self = Player()
        append(items)
        active = entries.first { $0.id == selected }
        if active != nil {
            phase = .stopped
            position = lastPosition.isFinite ? max(lastPosition, 0) : 0
            if let duration = active?.duration { position = min(position, duration) }
            restoredPosition = position
        }
    }

    public mutating func relink(_ replacement: QueueEntry) {
        guard let index = entries.firstIndex(where: { $0.id == replacement.id }),
              active?.id != replacement.id || !isLoaded else { return }
        entries[index] = replacement
        if repeatAnchor?.id == replacement.id { repeatAnchor = replacement }
        if shuffleAnchor?.id == replacement.id { shuffleAnchor = replacement }
        syncShuffle()
        if active?.id == replacement.id {
            active = replacement
            failure = nil
            phase = .stopped
        }
    }

    public mutating func reorder(_ ids: [UUID]) {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let reordered = ids.compactMap { byID[$0] }
        guard reordered.count == entries.count, Set(ids).count == entries.count else { return }
        entries = reordered
        syncShuffle()
    }

    public mutating func remove(_ ids: Set<UUID>) {
        if let active, ids.contains(active.id),
           let index = entries.firstIndex(where: { $0.id == active.id }) {
            detachedFollowers = entries.dropFirst(index + 1).map(\.id)
        }
        entries.removeAll { ids.contains($0.id) }
        detachedFollowers?.removeAll { ids.contains($0) }
        syncShuffle()
    }

    public mutating func clear() -> [Effect] {
        entries.removeAll()
        active = nil
        repeatAnchor = nil
        shuffleAnchor = nil
        detachedFollowers = nil
        syncShuffle()
        return stop()
    }

    public mutating func setShuffle(_ enabled: Bool) {
        guard enabled != shuffleEnabled else { return }
        setShuffleMode(enabled ? .all : .off)
    }

    public mutating func setShuffleMode(_ mode: ShuffleMode) {
        guard mode != shuffleMode else { return }
        shuffleMode = mode
        shuffleAnchor = active
        syncShuffle(reset: true)
    }

    public mutating func setPlaybackTags(_ tags: [URL: PlaybackTags]) {
        var updated = tags
        for anchor in [repeatAnchor, shuffleAnchor].compactMap({ $0 })
            where updated[anchor.url] == nil && !entries.contains(where: { $0.url == anchor.url }) {
            updated[anchor.url] = playbackTags[anchor.url]
        }
        guard playbackTags != updated else { return }
        playbackTags = updated
        syncShuffle()
    }

    public mutating func open(_ id: UUID, autoplay: Bool) -> [Effect] {
        guard let entry = entries.first(where: { $0.id == id }) else { return [] }
        repeatAnchor = entry
        shuffleAnchor = entry
        syncShuffle()
        if shuffleEnabled { shuffle.select(id) }
        automaticAttempts = 0
        return load(entry, autoplay: autoplay)
    }

    public mutating func reopenForOutputChange() -> [Effect] {
        guard let entry = active, phase != .stopped, phase != .idle, phase != .failed else { return [] }
        let currentPosition = restoredPosition ?? position
        let nextPhase = phase == .loading || phase == .seeking ? resumePhase : phase
        let followers = detachedFollowers
        let effects = load(entry, autoplay: nextPhase == .playing)
        restoredPosition = currentPosition
        detachedFollowers = followers
        if nextPhase == .paused { resumePhase = .paused }
        return effects
    }

    public mutating func play() -> [Effect] {
        if phase == .loading || phase == .seeking {
            resumePhase = .playing
            return []
        }
        guard phase != .playing else { return [] }
        guard isLoaded else {
            if let entry = active, let savedPosition = restoredPosition {
                if shuffleEnabled { shuffle.select(entry.id) }
                let effects = load(entry, autoplay: true)
                restoredPosition = savedPosition
                return effects
            }
            if let id = active?.id { return open(id, autoplay: true) }
            return next()
        }
        failure = nil
        phase = .playing
        return [.play]
    }

    public mutating func pause() -> [Effect] {
        if phase == .loading || phase == .seeking {
            resumePhase = .paused
            return []
        }
        guard phase == .playing else { return [] }
        phase = .paused
        return [.pause]
    }

    public mutating func stop() -> [Effect] {
        generation &+= 1
        if detachedFollowers != nil {
            active = nil
            repeatAnchor = nil
            shuffleAnchor = nil
            detachedFollowers = nil
            syncShuffle()
        }
        position = 0
        restoredPosition = nil
        isLoaded = false
        automaticAttempts = 0
        failure = nil
        phase = active == nil ? .idle : .stopped
        return [.stop]
    }

    public mutating func seek(_ seconds: TimeInterval) -> [Effect] {
        guard seconds.isFinite, let duration = active?.duration, phase != .failed else { return [] }
        let target = min(max(seconds, 0), duration)
        if !isLoaded {
            // Stop releases the file lease. Seek can still set the next start position.
            if phase == .stopped {
                position = target
                restoredPosition = target
            }
            return []
        }
        if phase != .seeking {
            resumePhase = phase == .stopped ? .ready : phase
        }
        generation &+= 1
        phase = .seeking
        return [.seek(target, generation)]
    }

    public mutating func updatePosition(_ seconds: TimeInterval) {
        guard seconds.isFinite, let duration = active?.duration,
              phase == .playing || phase == .paused else { return }
        position = min(max(seconds, 0), duration)
    }

    public mutating func next() -> [Effect] {
        automaticAttempts = 0
        return advance(automatic: false)
    }

    public mutating func previous() -> [Effect] {
        automaticAttempts = 0
        if position > 3 { return seek(0) }
        let previous: UUID?
        if shuffleEnabled {
            previous = shuffle.previous()
        } else {
            let candidates = scopedEntries
            if let index = candidates.firstIndex(where: { $0.id == active?.id }) {
                previous = index > 0 ? candidates[index - 1].id : nil
            } else {
                previous = nil
            }
        }
        if let previous, let entry = entries.first(where: { $0.id == previous }) {
            return load(entry, autoplay: true)
        }
        if active == nil { return next() }
        return seek(0)
    }

    public mutating func setVolume(_ value: Float) -> [Effect] {
        guard value.isFinite else { return [] }
        volume = min(max(value, 0), 1)
        return [.volume(volume)]
    }

    public mutating func setBalance(_ value: Float) -> [Effect] {
        guard value.isFinite else { return [] }
        balance = min(max(value, -1), 1)
        return [.balance(balance)]
    }

    public mutating func receive(_ event: Event) -> [Effect] {
        switch event {
        case let .loaded(ticket, duration) where ticket == generation && phase == .loading:
            guard duration.isFinite, duration > 0 else {
                return receive(.failed(ticket, .fileUnavailable))
            }
            isLoaded = true
            automaticAttempts = 0
            active?.duration = duration
            active?.isUnavailable = false
            if let index = entries.firstIndex(where: { $0.id == active?.id }) {
                entries[index].duration = duration
                entries[index].isUnavailable = false
            }
            if let savedPosition = restoredPosition, savedPosition > 0, savedPosition < duration {
                restoredPosition = nil
                generation &+= 1
                phase = .seeking
                return [.seek(savedPosition, generation)]
            }
            restoredPosition = nil
            return resume()
        case let .sought(ticket, seconds) where ticket == generation && phase == .seeking:
            guard let duration = active?.duration, seconds.isFinite else { return [] }
            position = min(max(seconds, 0), duration)
            if position == duration, resumePhase == .playing {
                return advance(automatic: true)
            }
            return resume()
        case let .ended(ticket) where ticket == generation && phase == .playing:
            return advance(automatic: true)
        case let .interrupted(ticket, seconds) where ticket == generation && isLoaded &&
            (phase == .playing || phase == .paused):
            updatePosition(max(position, seconds))
            generation &+= 1
            phase = .paused
            failure = .outputInterrupted
            return []
        case let .failed(ticket, issue) where ticket == generation && isLoaded && phase == .playing &&
            (issue == .outputUnavailable || issue == .sampleRateUnavailable ||
             issue == .exclusiveFormatUnavailable || issue == .exclusiveDeviceUnavailable):
            phase = .paused
            failure = issue
            return []
        case let .failed(ticket, issue) where ticket == generation &&
            (phase == .loading || phase == .playing || phase == .paused || phase == .seeking):
            if issue == .fileUnavailable {
                active?.isUnavailable = true
                if let index = entries.firstIndex(where: { $0.id == active?.id }) {
                    entries[index].isUnavailable = true
                }
            }
            let retry = phase == .loading && issue == .fileUnavailable &&
                automaticAttempts > 0 && automaticAttempts < entries.count
            isLoaded = false
            if retry {
                let effects = advance(automatic: true, retrying: true)
                if phase == .loading { return effects }
            }
            automaticAttempts = 0
            phase = .failed
            failure = issue
            return [.stop]
        default:
            return []
        }
    }

    private enum Scope { case album, artist, genre }

    private var scopedEntries: [QueueEntry] {
        let repeatScope: Scope? = switch repeatMode {
        case .album: .album
        case .artist: .artist
        default: nil
        }
        let shuffleScope: Scope? = switch shuffleMode {
        case .album: .album
        case .artist: .artist
        case .genre: .genre
        case .off, .all: nil
        }
        let filters = [
            scopeFilter(repeatScope, anchor: repeatAnchor ?? active),
            scopeFilter(shuffleScope, anchor: shuffleAnchor ?? active)
        ].compactMap { $0 }
        guard !filters.isEmpty else { return entries }
        return entries.filter { entry in filters.allSatisfy { $0(entry) } }
    }

    private func scopeFilter(_ scope: Scope?, anchor: QueueEntry?) -> ((QueueEntry) -> Bool)? {
        guard let scope, let anchor else { return nil }
        let anchorTags = tags(for: anchor)
        let anchorAlbumArtist = anchorTags.albumArtist ?? anchorTags.artist
        let anchorFolder = anchor.url.deletingLastPathComponent().standardizedFileURL
        return { entry in
            if entry.id == anchor.id { return true }
            let candidate = tags(for: entry)
            switch scope {
            case .album:
                guard let album = anchorTags.album, candidate.album == album else { return false }
                if anchor.cueTrack != nil, entry.cueTrack != nil, anchor.url == entry.url { return true }
                let artist = candidate.albumArtist ?? candidate.artist
                if let anchorAlbumArtist, let artist { return artist == anchorAlbumArtist }
                return entry.url.deletingLastPathComponent().standardizedFileURL == anchorFolder
            case .artist:
                return anchorTags.artist.map { candidate.artist == $0 } ?? false
            case .genre:
                return !candidate.genres.isDisjoint(with: anchorTags.genres)
            }
        }
    }

    private func tags(for entry: QueueEntry) -> PlaybackTags {
        (playbackTags[entry.url] ?? PlaybackTags()).applying(entry.cueTrack)
    }

    private mutating func syncShuffle(reset: Bool = false) {
        guard shuffleEnabled else {
            shuffleIDs = []
            return
        }
        let ids = scopedEntries.map(\.id)
        if reset {
            shuffle.reset(ids, current: active?.id)
        } else if ids != shuffleIDs {
            shuffle.update(ids)
        }
        shuffleIDs = ids
    }

    private mutating func load(_ entry: QueueEntry, autoplay: Bool) -> [Effect] {
        generation &+= 1
        active = entry
        if repeatAnchor == nil || shuffleAnchor == nil {
            if repeatAnchor == nil { repeatAnchor = entry }
            if shuffleAnchor == nil { shuffleAnchor = entry }
            syncShuffle()
        }
        restoredPosition = nil
        detachedFollowers = nil
        position = 0
        failure = nil
        isLoaded = false
        phase = .loading
        resumePhase = autoplay ? .playing : .ready
        return [.load(entry, generation)]
    }

    private mutating func resume() -> [Effect] {
        phase = resumePhase
        return phase == .playing ? [.play] : []
    }

    private mutating func advance(automatic: Bool, retrying: Bool = false) -> [Effect] {
        let next: QueueEntry?
        let wrap = repeatMode == .all || repeatMode == .album || repeatMode == .artist
        if automatic, !retrying, repeatMode == .one, detachedFollowers == nil {
            next = active
        } else if shuffleEnabled {
            let id = shuffle.next(shuffleIDs, wrap: wrap)
            next = entries.first { $0.id == id }
        } else {
            let candidates = scopedEntries
            if let detachedFollowers {
                let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
                next = detachedFollowers.lazy.compactMap { byID[$0] }.first ?? (wrap ? candidates.first : nil)
            } else if let index = candidates.firstIndex(where: { $0.id == active?.id }) {
                next = candidates.dropFirst(index + 1).first ?? (wrap ? candidates.first : nil)
            } else {
                next = candidates.first
            }
        }
        guard let next else { return stop() }
        if automatic { automaticAttempts += 1 }
        return load(next, autoplay: true)
    }
}
