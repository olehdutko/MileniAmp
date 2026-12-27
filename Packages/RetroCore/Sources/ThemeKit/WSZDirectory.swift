import CoreFoundation
import Foundation

enum WSZDirectory {
    static let maxArchiveBytes = 32 * 1024 * 1024
    static let maxEntryBytes = 16 * 1024 * 1024
    static let maxTotalBytes = 64 * 1024 * 1024
    static let maxTextBytes = 64 * 1024

    struct Record {
        let path: String
        let name: String
        let key: String
        let directory: Bool
        let size: Int
        let crc: UInt32
    }

    static func records(in data: Data, modern: Bool = false) throws -> [Record] {
        guard data.count <= maxArchiveBytes else { throw WSZImportError.limitExceeded }
        guard data.count >= 22 else { throw WSZImportError.invalidArchive }
        return try data.withUnsafeBytes { bytes in
            let reader = ZIPBytes(bytes)
            let last = bytes.count - 22
            let earliest = max(0, last - Int(UInt16.max))
            guard let end = stride(from: last, through: earliest, by: -1).first(where: {
                reader.u32($0) == 0x0605_4b50 && $0 + 22 + reader.u16($0 + 20) == bytes.count
            }) else { throw WSZImportError.invalidArchive }
            let count = reader.u16(end + 10)
            let start = reader.u32(end + 16)
            guard reader.u16(end + 4) == 0, reader.u16(end + 6) == 0,
                  reader.u16(end + 8) == count, start + reader.u32(end + 12) == end else {
                throw WSZImportError.invalidArchive
            }
            guard count <= (modern ? 1024 : 256) else { throw WSZImportError.limitExceeded }
            var records: [Record] = []
            var occupied: [Range<Int>] = []
            var names = Set<String>()
            var root: String?
            var hasFlatFile = false
            var total = 0
            var cursor = start
            for _ in 0..<count {
                guard cursor + 46 <= end, reader.u32(cursor) == 0x0201_4b50 else {
                    throw WSZImportError.invalidArchive
                }
                let flags = reader.u16(cursor + 8)
                let method = reader.u16(cursor + 10)
                if flags & 0x2041 != 0 { throw WSZImportError.encrypted }
                guard flags & ~0x080e == 0, method == 0 || method == 8,
                      reader.u16(cursor + 34) == 0 else { throw WSZImportError.invalidArchive }

                let nameLength = reader.u16(cursor + 28)
                let after = cursor + 46 + nameLength + reader.u16(cursor + 30) + reader.u16(cursor + 32)
                guard nameLength > 0, after <= end else { throw WSZImportError.invalidArchive }
                let pathBytes = (cursor + 46)..<(cursor + 46 + nameLength)
                let path = try reader.path(in: pathBytes, utf8: flags & 0x0800 != 0)
                let attributes = reader.u32(cursor + 38)
                let fileType = (attributes >> 16) & 0xf000
                guard [0, 0x4000, 0x8000].contains(fileType) else { throw WSZImportError.unsafePath(path) }
                let directory = path.hasSuffix("/") || fileType == 0x4000 || attributes & 0x10 != 0

                let segments = try components(path, directory: directory, modern: modern)
                let normalized = segments.map { $0.precomposedStringWithCanonicalMapping.uppercased() }
                if !modern && (directory || segments.count == 2) {
                    guard !hasFlatFile, root == nil || root == normalized[0] else {
                        throw WSZImportError.unsafePath(path)
                    }
                    root = normalized[0]
                } else if !modern {
                    guard root == nil else { throw WSZImportError.unsafePath(path) }
                    hasFlatFile = true
                }
                let name = normalized[normalized.count - 1]
                let key = normalized.joined(separator: "/")
                guard names.insert(key).inserted else { throw WSZImportError.duplicateName(path) }

                let crc = reader.u32(cursor + 16)
                let compressed = reader.u32(cursor + 20)
                let size = reader.u32(cursor + 24)
                total += size
                guard size <= maxEntryBytes, total <= maxTotalBytes,
                      !name.hasSuffix(".TXT") || size <= maxTextBytes,
                      !modern || !name.hasSuffix(".XML") || size <= 512 * 1024 else { throw WSZImportError.limitExceeded }
                guard method != 0 || size == compressed,
                      !directory || (size == 0 && compressed == 0 && crc == 0) else {
                    throw WSZImportError.invalidArchive
                }
                occupied.append(try reader.localEntry(
                    offset: reader.u32(cursor + 42), before: start, flags: flags, method: method,
                    path: pathBytes, crc: crc, compressed: compressed, size: size
                ))
                records.append(Record(path: path, name: name, key: key, directory: directory, size: size, crc: UInt32(crc)))
                cursor = after
            }
            guard cursor == end else { throw WSZImportError.invalidArchive }
            let ranges = occupied.sorted(by: { $0.lowerBound < $1.lowerBound })
            guard zip(ranges, ranges.dropFirst()).allSatisfy({ $0.upperBound <= $1.lowerBound }) else {
                throw WSZImportError.invalidArchive
            }
            return records
        }
    }

    private static func components(_ raw: String, directory: Bool, modern: Bool) throws -> [String] {
        let path = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...(modern ? 16 : directory ? 1 : 2)).contains(parts.count), !path.contains("\\"), !path.contains(":"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw WSZImportError.unsafePath(raw)
        }
        return parts
    }
}

private struct ZIPBytes {
    let bytes: UnsafeRawBufferPointer

    init(_ bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

    func u16(_ index: Int) -> Int {
        Int(bytes[index]) | Int(bytes[index + 1]) << 8
    }

    func u32(_ index: Int) -> Int {
        u16(index) | u16(index + 2) << 16
    }

    func path(in range: Range<Int>, utf8: Bool) throws -> String {
        let cp437 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue))
        let encoding = utf8 ? String.Encoding.utf8 : String.Encoding(rawValue: cp437)
        guard let value = String(data: Data(bytes[range]), encoding: encoding) else {
            throw WSZImportError.invalidArchive
        }
        return value
    }

    func localEntry(offset: Int, before limit: Int, flags: Int, method: Int, path: Range<Int>,
                    crc: Int, compressed: Int, size: Int) throws -> Range<Int> {
        guard offset + 30 <= limit, u32(offset) == 0x0403_4b50,
              u16(offset + 6) == flags, u16(offset + 8) == method,
              u16(offset + 26) == path.count else { throw WSZImportError.invalidArchive }
        let nameStart = offset + 30
        let end = nameStart + path.count + u16(offset + 28) + compressed
        guard end <= limit, bytes[nameStart..<(nameStart + path.count)].elementsEqual(bytes[path]) else {
            throw WSZImportError.invalidArchive
        }
        if flags & 0x08 == 0 {
            guard u32(offset + 14) == crc, u32(offset + 18) == compressed, u32(offset + 22) == size else {
                throw WSZImportError.invalidArchive
            }
            return offset..<end
        }
        // A descriptor can omit its signature. Try both layouts, since a CRC
        // can also equal the descriptor signature.
        for start in [end, end + 4] where start + 12 <= limit {
            if start != end, u32(end) != 0x0807_4b50 { continue }
            if u32(start) == crc, u32(start + 4) == compressed, u32(start + 8) == size {
                return offset..<(start + 12)
            }
        }
        throw WSZImportError.invalidArchive
    }
}
