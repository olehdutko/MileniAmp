import Foundation

public enum PlaylistFile {
    public enum Format: String, Sendable {
        case m3u, m3u8, pls, cue
    }

    public enum ReadError: Error {
        case limitExceeded, invalidEncoding, malformed, unsupportedExport
    }

    public struct Record: Sendable {
        public let path: String
        public let url: URL?
        public let title: String?
        public let duration: TimeInterval?
        public let cueTrack: CueTrack?

        init(path: String, url: URL?, title: String?, duration: TimeInterval?, cueTrack: CueTrack? = nil) {
            self.path = path
            self.url = url
            self.title = title
            self.duration = duration
            self.cueTrack = cueTrack
        }
    }

    private struct Fields {
        var path: String?
        var title: String?
        var duration: TimeInterval?
    }

    public static let maxBytes = 4 * 1024 * 1024
    private static let maxEntries = 10_000
    private static let maxLineBytes = 16 * 1024

    public static func parse(_ data: Data, from source: URL, format: Format,
                             legacyEncoding: String.Encoding? = nil) throws -> [Record] {
        try Task.checkCancellation()
        guard data.count <= maxBytes else { throw ReadError.limitExceeded }
        let utf8 = String(data: data, encoding: .utf8)
        let encoding = legacyEncoding.flatMap {
            [.windowsCP1251, .windowsCP1252].contains($0) ? $0 : nil
        }
        let fallback = format == .m3u || format == .cue ? encoding : nil
        let hasUTF16BOM = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        let decodedCue = format == .cue && hasUTF16BOM ? String(data: data, encoding: .utf16) : nil
        guard var text = decodedCue ?? utf8 ?? fallback.flatMap({ String(data: data, encoding: $0) }) else {
            throw ReadError.invalidEncoding
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard !text.utf8.contains(0) else { throw ReadError.malformed }
        let lines = text.split(whereSeparator: \.isNewline)
        guard lines.allSatisfy({ $0.utf8.count <= maxLineBytes }) else {
            throw ReadError.limitExceeded
        }
        if format == .cue { return try CueSheet.parse(lines, from: source) }
        let fields = try format == .pls ? parsePLS(lines) : parseM3U(lines)
        return try fields.compactMap { field in
            try Task.checkCancellation()
            guard let path = field.path else { return nil }
            return Record(path: path, url: resolve(path, from: source),
                          title: field.title, duration: field.duration)
        }
    }

    public static func export(_ entries: [QueueEntry], format: Format) throws -> Data {
        guard format != .cue, entries.allSatisfy({ $0.cueTrack == nil }) else { throw ReadError.unsupportedExport }
        guard entries.count <= maxEntries else { throw ReadError.limitExceeded }
        guard entries.allSatisfy({ $0.url.isFileURL }) else { throw ReadError.malformed }
        var lines = format == .pls ? ["[playlist]", "NumberOfEntries=\(entries.count)"] : ["#EXTM3U"]
        for (offset, entry) in entries.enumerated() {
            let index = offset + 1
            let title = (entry.title ?? entry.url.deletingPathExtension().lastPathComponent)
                .split(whereSeparator: \.isNewline).joined(separator: " ")
                .replacingOccurrences(of: "\0", with: "")
            let duration = entry.duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let length = duration.map { String($0) } ?? "-1"
            let path = entry.url.absoluteURL.absoluteString
            if format == .pls {
                lines.append(contentsOf: ["File\(index)=\(path)", "Title\(index)=\(title)", "Length\(index)=\(length)"])
            } else {
                lines.append(contentsOf: ["#EXTINF:\(length),\(title)", path])
            }
        }
        if format == .pls { lines.append("Version=2") }
        guard lines.allSatisfy({ $0.utf8.count <= maxLineBytes }) else { throw ReadError.limitExceeded }
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        guard data.count <= maxBytes else { throw ReadError.limitExceeded }
        return data
    }

    private static func parseM3U(_ lines: [Substring]) throws -> [Fields] {
        var result: [Fields] = []
        var pending = Fields()
        for line in lines {
            try Task.checkCancellation()
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("#EXTINF:"), let comma = value.firstIndex(of: ",") {
                pending.duration = duration(from: value.dropFirst(8).prefix(while: { $0 != "," }))
                pending.title = String(value[value.index(after: comma)...])
            } else if !value.hasPrefix("#"), !value.isEmpty {
                guard result.count < maxEntries else { throw ReadError.limitExceeded }
                pending.path = value
                result.append(pending)
                pending = Fields()
            }
        }
        return result
    }

    private static func parsePLS(_ lines: [Substring]) throws -> [Fields] {
        var fields: [Int: Fields] = [:]
        for line in lines {
            try Task.checkCancellation()
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            if key == "numberofentries" {
                guard let count = Int(value), count >= 0, count <= maxEntries else { throw ReadError.limitExceeded }
                continue
            }
            guard let prefix = ["file", "title", "length"].first(where: { key.hasPrefix($0) }) else { continue }
            let suffix = key.dropFirst(prefix.count)
            guard let index = Int(suffix), (1...maxEntries).contains(index) else {
                throw ReadError.limitExceeded
            }
            switch prefix {
            case "file":
                guard fields[index]?.path == nil, !value.isEmpty else { throw ReadError.malformed }
                fields[index, default: Fields()].path = value
            case "title":
                fields[index, default: Fields()].title = value
            default:
                fields[index, default: Fields()].duration = duration(from: value)
            }
        }
        return fields.keys.sorted().compactMap { fields[$0] }
    }

    static func resolve(_ path: String, from source: URL) -> URL? {
        guard !path.hasPrefix("//"), !path.contains("\\") else { return nil }
        if let parsed = URLComponents(string: path), parsed.scheme != nil {
            guard parsed.scheme?.lowercased() == "file", parsed.user == nil, parsed.password == nil,
                  parsed.host == nil || parsed.host == "" || parsed.host?.lowercased() == "localhost",
                  parsed.path.hasPrefix("/"), !parsed.path.hasPrefix("//"), !parsed.path.utf8.contains(0),
                  parsed.query == nil, parsed.fragment == nil else { return nil }
            return URL(fileURLWithPath: parsed.path).standardizedFileURL
        }
        let parent = source.deletingLastPathComponent()
        return URL(fileURLWithPath: path, relativeTo: parent).standardizedFileURL
    }

    private static func duration<S: StringProtocol>(from value: S) -> TimeInterval? {
        guard let result = Double(value.trimmingCharacters(in: .whitespaces)), result.isFinite, (0...Double(Int32.max)).contains(result) else { return nil }
        return result
    }
}
