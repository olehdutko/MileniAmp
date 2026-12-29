import Foundation

public struct CueTrack: Codable, Equatable, Sendable {
    public let index: Int
    public let startFrame: Int64
    public let endFrame: Int64?
    public let performer: String?
    public let albumPerformer: String?
    public let album: String?
    public let genre: String?

    public init(index: Int, startFrame: Int64, endFrame: Int64?, performer: String? = nil, album: String? = nil,
                genre: String? = nil, albumPerformer: String? = nil) {
        self.index = index
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.performer = performer
        self.albumPerformer = albumPerformer
        self.album = album
        self.genre = genre
    }

    public var duration: TimeInterval? { isValid ? endFrame.map { Double($0 - startFrame) / 75 } : nil }

    public var isValid: Bool {
        (1...99).contains(index) && (0...Int64(Int32.max) * 75).contains(startFrame) &&
            (endFrame.map { $0 > startFrame && $0 <= Int64(Int32.max) * 75 } ?? true)
    }
}

enum CueSheet {
    private struct Track {
        let number: Int
        let file: Int
        let isAudio: Bool
        var title: String?
        var performer: String?
        var start: Int64?
    }

    static func parse(_ lines: [Substring], from source: URL) throws -> [PlaylistFile.Record] {
        var files: [String] = []
        var tracks: [Track] = []
        var album: String?
        var genre: String?
        var performer: String?
        var current: Track?
        func finishTrack() throws {
            if let current {
                guard let start = current.start, tracks.count < 99 else { throw PlaylistFile.ReadError.malformed }
                if let previous = tracks.last, let previousStart = previous.start {
                    guard previous.number < current.number,
                          previous.file != current.file || previousStart < start else {
                        throw PlaylistFile.ReadError.malformed
                    }
                }
                tracks.append(current)
            }
            current = nil
        }

        for raw in lines {
            try Task.checkCancellation()
            let line = raw.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let command = line.first else { continue }
            let argument = line.count == 2 ? line[1].trimmingCharacters(in: .whitespaces) : ""
            switch command.uppercased() {
            case "FILE":
                try finishTrack()
                guard let path = filePath(argument), !path.isEmpty, files.count < 99 else {
                    throw PlaylistFile.ReadError.malformed
                }
                files.append(path)
            case "TRACK":
                try finishTrack()
                let fields = argument.split(whereSeparator: \.isWhitespace)
                guard !files.isEmpty, fields.count == 2, let number = Int(fields[0]), (1...99).contains(number) else {
                    throw PlaylistFile.ReadError.malformed
                }
                current = Track(number: number, file: files.count - 1, isAudio: fields[1].uppercased() == "AUDIO")
            case "TITLE":
                if current == nil { album = unquote(argument) }
                else { current?.title = unquote(argument) }
            case "PERFORMER":
                if current == nil { performer = unquote(argument) }
                else { current?.performer = unquote(argument) }
            case "REM" where current == nil:
                let fields = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
                if fields.count == 2, fields[0].uppercased() == "GENRE" {
                    genre = unquote(String(fields[1]))
                }
            case "INDEX":
                let fields = argument.split(whereSeparator: \.isWhitespace)
                if fields.first == "01" {
                    guard current != nil, current?.start == nil, fields.count == 2, let start = time(fields[1]) else {
                        throw PlaylistFile.ReadError.malformed
                    }
                    current?.start = start
                }
            default:
                break
            }
        }
        try finishTrack()
        guard tracks.contains(where: \.isAudio) else { throw PlaylistFile.ReadError.malformed }
        let directory = source.deletingLastPathComponent().standardizedFileURL
        return tracks.enumerated().compactMap { offset, track in
            guard track.isAudio, let start = track.start else { return nil }
            let next = tracks.indices.contains(offset + 1) ? tracks[offset + 1] : nil
            let cue = CueTrack(index: track.number, startFrame: start,
                               endFrame: next?.file == track.file ? next?.start : nil,
                               performer: track.performer ?? performer, album: album, genre: genre, albumPerformer: performer)
            let path = files[track.file]
            let sibling = PlaylistFile.resolve(path, from: source).flatMap { candidate in
                candidate.deletingLastPathComponent().path == directory.path ? candidate : nil
            }
            return PlaylistFile.Record(path: path, url: sibling, title: track.title ?? String(format: "%02d", track.number),
                                       duration: cue.duration, cueTrack: cue)
        }
    }

    private static func filePath(_ value: String) -> String? {
        if value.hasPrefix("\""), let end = value.dropFirst().firstIndex(of: "\"") {
            let type = value[value.index(after: end)...].trimmingCharacters(in: .whitespaces)
            guard !type.isEmpty else { return nil }
            return String(value[value.index(after: value.startIndex)..<end])
        }
        let parts = value.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2 else { return nil }
        return parts.dropLast().joined(separator: " ")
    }

    private static func unquote(_ value: String) -> String? {
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            let contents = String(value.dropFirst().dropLast())
            return contents.isEmpty ? nil : contents
        }
        return value.isEmpty ? nil : value
    }

    private static func time(_ value: Substring) -> Int64? {
        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, let minutes = Int64(fields[0]), (0...35_791_394).contains(minutes),
              let seconds = Int64(fields[1]), (0..<60).contains(seconds),
              let frames = Int64(fields[2]), (0..<75).contains(frames) else { return nil }
        let time = (minutes * 60 + seconds) * 75 + frames
        return time <= Int64(Int32.max) * 75 ? time : nil
    }
}
