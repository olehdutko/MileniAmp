import AVFAudio
import Foundation

public struct EqualizerSettings: Equatable, Codable, Sendable {
    public static let frequencies: [Float] = [60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000]
    public static let gainRange: ClosedRange<Float> = -12...12
    public static let flat = EqualizerSettings(preamp: 0, gains: Array(repeating: 0, count: frequencies.count))!

    public let preamp: Float
    public let gains: [Float]

    public init?(preamp: Float, gains: [Float]) {
        guard preamp.isFinite, gains.count == Self.frequencies.count, gains.allSatisfy({ $0.isFinite }) else {
            return nil
        }
        self.preamp = Self.clamp(preamp)
        self.gains = gains.map(Self.clamp)
    }

    public init(from decoder: any Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        guard let settings = Self(preamp: try data.decode(Float.self, forKey: .preamp),
                                  gains: try data.decode([Float].self, forKey: .gains)) else {
            throw DecodingError.dataCorruptedError(forKey: .gains, in: data, debugDescription: "Invalid EQ settings")
        }
        self = settings
    }

    static func availableBands(at sampleRate: Double) -> [Bool] {
        bandwidths(at: sampleRate).map { $0 != nil }
    }

    static func bandwidths(at sampleRate: Double) -> [Float?] {
        // Leave headroom below Nyquist and narrow the upper bands when needed.
        let limit = sampleRate * 0.475
        return frequencies.map { frequency in
            let bandwidth = 2 * log2(limit / Double(frequency))
            guard bandwidth.isFinite, bandwidth >= 0.05 else { return nil }
            return Float(min(1, bandwidth))
        }
    }

    static func configure(_ equalizer: AVAudioUnitEQ) {
        for (band, frequency) in zip(equalizer.bands, frequencies) {
            band.filterType = .parametric
            band.bandwidth = 1
            band.frequency = frequency
        }
    }

    func apply(to equalizer: AVAudioUnitEQ, enabled: Bool, sampleRate: Double) {
        equalizer.globalGain = preamp
        let bandwidths = Self.bandwidths(at: sampleRate)
        for (index, band) in equalizer.bands.enumerated() {
            if let bandwidth = bandwidths[index] {
                band.bandwidth = bandwidth
                band.gain = gains[index]
                band.bypass = false
            } else {
                band.bypass = true
            }
        }
        equalizer.bypass = !enabled
    }

    private static func clamp(_ value: Float) -> Float {
        min(max(value, gainRange.lowerBound), gainRange.upperBound)
    }
}

public enum GenreEQPreset: String, CaseIterable, Sendable {
    case classical, jazz, rock, metal, pop, electronic, hipHop, reggae, acoustic

    public var settings: EqualizerSettings {
        // Original curves for MileniAmp's band centers. Leave room for boosted bands.
        let bands: [Float] = switch self {
        case .classical: [2, 1, 0, 0, 0, 0, 1, 2, 2, 1]
        case .jazz: [2, 1, 0, 0, 1, 1, 1, 2, 1, 0]
        case .rock: [3, 2, 0, -1, 0, 2, 3, 2, 1, 0]
        case .metal: [3, 2, -1, -2, 0, 2, 3, 1, 0, -1]
        case .pop: [-1, 1, 1, 2, 3, 2, 0, -1, 0, 0]
        case .electronic: [4, 2, 0, -2, -1, 0, 2, 3, 2, 1]
        case .hipHop: [4, 3, 0, -1, 1, 2, 1, 0, 0, -1]
        case .reggae: [3, 3, 1, 0, -1, 1, 2, 0, -1, -1]
        case .acoustic: [0, 1, 1, 0, 1, 2, 1, 1, 0, 0]
        }
        return EqualizerSettings(preamp: -(bands.max() ?? 0), gains: bands)!
    }

    public static func matching(_ genre: String) -> Self? {
        let words = Set(genre.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        func includes(_ names: String...) -> Bool { names.contains { words.contains($0) } }
        if includes("metal", "метал") { return .metal }
        if includes("hiphop", "rap", "реп") || (words.contains("hip") && words.contains("hop")) { return .hipHop }
        if includes("reggae", "ska", "регі", "реггі") { return .reggae }
        if includes("electronic", "electronica", "edm", "techno", "house", "trance", "dance", "electro", "електроніка") { return .electronic }
        if includes("classical", "baroque", "opera", "класика", "класична") { return .classical }
        if includes("jazz", "swing", "джаз") { return .jazz }
        if includes("rock", "punk", "grunge", "рок", "панк") { return .rock }
        if includes("acoustic", "folk", "country", "акустика", "фолк") { return .acoustic }
        if includes("pop", "поп") { return .pop }
        return nil
    }
}

public struct EqualizerPresets {
    public struct Preset: Codable, Equatable, Sendable {
        public let name: String
        public let settings: EqualizerSettings
    }

    public enum StoreError: Error {
        case invalidName, duplicateName
    }

    public private(set) var items: [Preset]
    private let url: URL

    public init(url: URL) throws {
        self.url = url
        do {
            items = try JSONDecoder().decode([Preset].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            items = []
        }
    }

    public mutating func save(_ settings: EqualizerSettings, named input: String) throws {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60, !name.contains(where: \.isNewline) else {
            throw StoreError.invalidName
        }
        guard !items.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw StoreError.duplicateName
        }
        try write(items + [Preset(name: name, settings: settings)])
    }

    public mutating func remove(at index: Int) throws {
        guard items.indices.contains(index) else { return }
        var updated = items
        updated.remove(at: index)
        try write(updated)
    }

    private mutating func write(_ updated: [Preset]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        items = updated
    }
}
