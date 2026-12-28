import AVFAudio
import Foundation
import Testing
@testable import AudioKit

@Test func gainValidationAndNyquist() throws {
    var gains = EqualizerSettings.flat.gains
    gains[0] = 100
    gains[9] = -100
    let valid = try #require(EqualizerSettings(preamp: 20, gains: gains))
    #expect(valid.preamp == 12)
    #expect(valid.gains[0] == 12)
    #expect(valid.gains[9] == -12)
    #expect(EqualizerSettings(preamp: .infinity, gains: gains) == nil)
    gains[4] = .nan
    #expect(EqualizerSettings(preamp: 0, gains: gains) == nil)
    #expect(EqualizerSettings(preamp: 0, gains: []) == nil)
    let at44100 = EqualizerSettings.availableBands(at: 44_100)
    #expect(at44100[8])
    #expect(at44100[9])
    #expect((EqualizerSettings.bandwidths(at: 44_100)[9] ?? 1) < 1)
    #expect(!EqualizerSettings.availableBands(at: 32_000)[9])
    #expect(EqualizerSettings.availableBands(at: 48_000)[9])
    #expect(EqualizerSettings.availableBands(at: 8_000).filter { $0 }.count == 6)
}

@Test func presetSaveRestoreDeleteIsAtomic() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("EQPresets.json")
    var store = try EqualizerPresets(url: url)
    let settings = try #require(EqualizerSettings(preamp: -6, gains: EqualizerSettings.flat.gains))
    try store.save(settings, named: "  Моє EQ  ")
    #expect(throws: EqualizerPresets.StoreError.duplicateName) {
        try store.save(.flat, named: "Моє eq")
    }
    let restored = try EqualizerPresets(url: url)
    #expect(restored.items.first?.settings == settings)
    #expect(restored.items.first?.name == "Моє EQ")
    try store.remove(at: 0)
    let afterRemoval = try EqualizerPresets(url: url)
    #expect(afterRemoval.items.isEmpty)
}

@Test func peakMeterMeasuresBothChannelsAndResetsOnRead() throws {
    let meter = try #require(PeakMeter())
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
    buffer.frameLength = 2
    let channels = try #require(buffer.floatChannelData)
    channels[0][0] = -0.8
    channels[0][1] = 0.25
    channels[1][0] = -1.25
    channels[1][1] = 0.5
    meter.record(buffer)
    #expect(meter.take() == 1.25)
    #expect(meter.take() == 0)
}

@Test func offlineRenderMeasuresPreampAndBypass() throws {
    let settings = try #require(EqualizerSettings(preamp: 6, gains: EqualizerSettings.flat.gains))
    let dry = try renderImpulseWithEqualizer(settings, enabled: false)
    let wet = try renderImpulseWithEqualizer(settings, enabled: true)
    #expect(abs(dry - 0.25) < 0.005)
    #expect(abs(wet / dry - pow(10, 6.0 / 20)) < 0.015)
}

private func renderImpulseWithEqualizer(_ settings: EqualizerSettings, enabled: Bool) throws -> Float {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let equalizer = AVAudioUnitEQ(numberOfBands: EqualizerSettings.frequencies.count)
    EqualizerSettings.configure(equalizer)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let frames: AVAudioFrameCount = 1024
    engine.attach(player)
    engine.attach(equalizer)
    engine.connect(player, to: equalizer, format: format)
    engine.connect(equalizer, to: engine.mainMixerNode, format: format)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: frames)
    settings.apply(to: equalizer, enabled: enabled, sampleRate: format.sampleRate)

    let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    let inputSamples = try #require(input.floatChannelData?[0])
    inputSamples.initialize(repeating: 0, count: Int(frames))
    inputSamples[0] = 0.25
    input.frameLength = frames

    let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    let meter = try #require(PeakMeter())
    try engine.start()
    defer { engine.stop() }
    player.scheduleBuffer(input)
    player.play()
    let result = try engine.renderOffline(frames, to: output)
    try #require(result == .success)
    meter.record(output)
    return meter.take()
}

@MainActor
@Test func genrePresetsKeepManualProfileAndPreamp() {
    let backend = LocalAudioBackend()
    let manual = EqualizerSettings(preamp: -3, gains: EqualizerSettings.flat.gains)!
    backend.setEqualizer(manual, enabled: true)
    backend.setInputGain(5)
    backend.setGenrePreset(GenreEQPreset.matching("Symphonic Black Metal"))
    #expect(backend.eqSettings == GenreEQPreset.metal.settings)
    #expect(backend.manualEQSettings == manual)
    #expect(backend.inputGain == 5)

    backend.setGenrePreset(GenreEQPreset.matching("Jazz / Swing"))
    #expect(backend.eqSettings == GenreEQPreset.jazz.settings)
    backend.setGenrePreset(GenreEQPreset.matching("Uncategorized"))
    #expect(backend.eqSettings == manual)
    backend.automaticGenreEQ = false
    backend.setGenrePreset(.classical)
    #expect(backend.eqSettings == manual)
    #expect(backend.inputGain == 5)
}
