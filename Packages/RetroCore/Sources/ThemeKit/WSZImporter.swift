import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation

public enum WSZImportError: Error, Equatable, Sendable {
    case invalidArchive, encrypted, limitExceeded, unsafePath(String), duplicateName(String)
    case corruptEntry(String), noSupportedResources
}

public struct WSZImportReport: Sendable {
    public enum Diagnostic: Equatable, Sendable {
        case missing(String), unsupported(String), invalidResource(String)
    }

    public let theme: ThemeManifest
    public let diagnostics: [Diagnostic]
}

public enum WSZImporter {
    private static let paletteResources: Set<String> = ["PLEDIT.TXT", "VISCOLOR.TXT", "MAIN.BMP"]
    private static let graphicDimensions: [String: (Int, Int)] = [
        "MAIN.BMP": (275, 116), "CBUTTONS.BMP": (136, 36), "TITLEBAR.BMP": (302, 29),
        "SHUFREP.BMP": (92, 85), "POSBAR.BMP": (307, 10), "VOLUME.BMP": (65, 433),
        "BALANCE.BMP": (47, 433), "NUMBERS.BMP": (99, 13), "NUMS_EX.BMP": (108, 13),
        "TEXT.BMP": (155, 18), "PLAYPAUS.BMP": (27, 9), "MONOSTER.BMP": (56, 24),
        "EQMAIN.BMP": (275, 315), "PLEDIT.BMP": (276, 110)
    ]

    public static func read(file url: URL) throws -> WSZImportReport {
        guard url.isFileURL else { throw WSZImportError.invalidArchive }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: WSZDirectory.maxArchiveBytes + 1) ?? Data()
        let ext = url.pathExtension.lowercased()
        return try read(bytes, name: url.deletingPathExtension().lastPathComponent,
                        modern: ext == "wal", detectModern: ext == "zip")
    }

    public static func read(_ bytes: Data, name: String) throws -> WSZImportReport {
        try read(bytes, name: name, modern: false, detectModern: false)
    }

    public static func readModern(_ bytes: Data, name: String) throws -> WSZImportReport {
        try read(bytes, name: name, modern: true, detectModern: false)
    }

    private static func read(_ bytes: Data, name: String, modern: Bool, detectModern: Bool) throws -> WSZImportReport {
        let candidate = detectModern ? try? WSZDirectory.records(in: bytes, modern: true) : nil
        let modern = modern || candidate.map { ModernSkinImporter.hasManifest($0) } == true
        let records = modern ? try candidate ?? WSZDirectory.records(in: bytes, modern: true)
            : try WSZDirectory.records(in: bytes)
        let archive: Archive
        do { archive = try Archive(data: bytes, accessMode: .read) }
        catch { throw WSZImportError.invalidArchive }
        let iterator = archive.makeIterator()
        var diagnostics: [WSZImportReport.Diagnostic] = []
        var resources: [String: Data] = [:]
        for record in records {
            try Task.checkCancellation()
            guard let entry = iterator.next(), entry.path == record.path,
                  entry.type == (record.directory ? .directory : .file),
                  entry.uncompressedSize == record.size, entry.checksum == record.crc else {
                throw WSZImportError.invalidArchive
            }
            if record.directory { continue }
            let isPaletteResource = paletteResources.contains(record.name)
            let isGraphic = graphicDimensions[record.name] != nil
            let wanted = modern ? ModernSkinImporter.accepts(record.name)
                : isPaletteResource || (isGraphic && record.size <= 512 * 1024)
            var resource = Data()
            var actual = 0
            do {
                let crc = try archive.extract(entry) { chunk in
                    try Task.checkCancellation()
                    actual += chunk.count
                    guard actual <= record.size else { throw WSZImportError.corruptEntry(record.name) }
                    if wanted { resource.append(chunk) }
                }
                guard actual == record.size, crc == record.crc else {
                    throw WSZImportError.corruptEntry(record.name)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw WSZImportError.corruptEntry(record.name)
            }
            if wanted { resources[modern ? record.key : record.name] = resource }
            else if modern && !record.name.hasSuffix(".MAKI") && !record.name.hasSuffix(".M") { continue }
            else if !modern && isGraphic { diagnostics.append(.invalidResource(record.name)) }
            else { diagnostics.append(.unsupported(record.name)) }
        }
        guard iterator.next() == nil else { throw WSZImportError.invalidArchive }

        let title = String(name.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
            .trimmingCharacters(in: .whitespaces).prefix(80))
        if modern { return try ModernSkinImporter.read(resources, title: title, diagnostics: diagnostics) }

        var palette = ThemePalette.graphite
        var applied = false
        var graphics: [String: Data] = [:]
        for name in graphicDimensions.keys.sorted() {
            guard let data = resources[name], data.count <= 512 * 1024 else { continue }
            guard let image = bitmap(data, maxDimension: 1024, maxPixels: 262_144),
                  let (width, height) = graphicDimensions[name],
                  image.width >= width, image.height >= height else {
                if name != "MAIN.BMP" { diagnostics.append(.invalidResource(name)) }
                continue
            }
            graphics[name] = data
        }
        for name in paletteResources.sorted() {
            guard let data = resources[name] else {
                diagnostics.append(.missing(name))
                continue
            }
            if apply(data, named: name, palette: &palette) { applied = true }
            else { diagnostics.append(.invalidResource(name)) }
        }
        let hasPlayer = graphics["MAIN.BMP"] != nil && graphics["CBUTTONS.BMP"] != nil
        let hasGraphics = hasPlayer || graphics["PLEDIT.BMP"] != nil || graphics["EQMAIN.BMP"] != nil
        guard applied || hasGraphics else { throw WSZImportError.noSupportedResources }
        let theme = ThemeManifest(name: title.isEmpty ? "WSZ" : title, palette: palette,
                                  classicBitmaps: hasGraphics ? graphics : nil)
        return WSZImportReport(theme: theme, diagnostics: diagnostics)
    }

    private static func apply(_ data: Data, named name: String, palette: inout ThemePalette) -> Bool {
        if name == "MAIN.BMP" {
            guard let color = bitmapColor(data) else { return false }
            palette.accent = color
            return true
        }

        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252),
              !text.utf8.contains(0) else { return false }
        let lines = text.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
        }
        guard lines.allSatisfy({ $0.utf8.count <= 4096 }) else { return false }
        if name == "VISCOLOR.TXT" {
            let colors = lines.filter { !$0.isEmpty && !$0.hasPrefix("//") }.map(rgbLine)
            let values = colors.compactMap { $0 }
            guard (1...24).contains(values.count), values.count == colors.count else { return false }
            palette.visualizer = values
            return true
        }

        var found = false
        for line in lines {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if key == "font", !value.isEmpty, value.count <= 80,
               !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
                palette.playlistFontName = value
            }
            guard let color = hexColor(value) else { continue }
            switch key {
            case "normalbg": palette.background = color; palette.panel = color
            case "normal": palette.foreground = color
            case "current": palette.playing = color
            case "selectedbg": palette.accent = color; palette.playlistSelection = color
            default: continue
            }
            found = true
        }
        return found
    }

    private static func rgbLine(_ line: String) -> ThemeColor? {
        var fields = line.components(separatedBy: "//")[0].trimmingCharacters(in: .whitespaces)
        if fields.hasSuffix(",") { fields.removeLast() }
        let parts = fields.split(separator: ",", omittingEmptySubsequences: false)
        let rgb = parts.compactMap { UInt8($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3, rgb.count == 3 else { return nil }
        return ThemeColor(rgb[0], rgb[1], rgb[2])
    }

    private static func hexColor(_ text: String) -> ThemeColor? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let hex = trimmed.hasPrefix("#") ? trimmed.dropFirst() : trimmed[...]
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(hex, radix: 16) else { return nil }
        return ThemeColor(UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8),
                          UInt8(truncatingIfNeeded: value))
    }

    private static func bitmap(_ data: Data, maxDimension: Int, maxPixels: Int) -> CGImage? {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(imageSource) as String? == UTType.bmp.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...maxDimension).contains(width), (1...maxDimension).contains(height), width * height <= maxPixels,
              let image = CGImageSourceCreateImageAtIndex(
                imageSource, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ), CGImageSourceGetStatusAtIndex(imageSource, 0) == .statusComplete else { return nil }
        return image
    }

    private static func bitmapColor(_ data: Data) -> ThemeColor? {
        guard let image = bitmap(data, maxDimension: 4096, maxPixels: 16_000_000) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        return pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                         bytesPerRow: 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            guard bytes[3] > 0 else { return nil }
            return ThemeColor(bytes[0], bytes[1], bytes[2])
        }
    }
}
