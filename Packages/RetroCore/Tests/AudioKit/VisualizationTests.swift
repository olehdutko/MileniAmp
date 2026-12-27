import AVFAudio
import Testing
@testable import AudioKit

@Test func visualBufferDropsOldFramesAndFlushesAcrossPlaybackChanges() throws {
    let storage = try #require(PCMBuffer())
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(PCMBuffer.size)))
    let channel = try #require(input.floatChannelData?[0])
    input.frameLength = AVAudioFrameCount(PCMBuffer.size)
    storage.setCapture(true)
    for value: Float in [0.1, 0.2, 0.3, 0.4] {
        channel.update(repeating: value, count: PCMBuffer.size)
        storage.write(input)
    }
    var output = [Float](repeating: 0, count: PCMBuffer.size)
    let rate = storage.take(into: &output)
    #expect(rate == 48_000)
    #expect(output.first == 0.4)
    #expect(output.last == 0.4)
    #expect(storage.take(into: &output) == nil)
    storage.write(input)
    storage.setCapture(false)
    storage.setCapture(true)
    #expect(storage.take(into: &output) == nil)
}

@MainActor
@Test func fftShowsSilenceAndNormalizesKnownBin() throws {
    let analyzer = try #require(AudioVisualization())
    let count = PCMBuffer.size
    let silence = analyzer.spectrum(Array(repeating: 0, count: count), rate: 48_000)
    #expect(silence == Array(repeating: 0, count: AudioVisualization.bandCount))
    let probe = (0..<count).map { i in Float(0.5 * sin(2 * Double.pi * 43 * Double(i) / Double(count))) }
    let response = analyzer.spectrum(probe, rate: 48_000)
    let strongest = try #require(response.max())
    #expect(abs(strongest - 0.925) < 0.015)
    #expect(response[1] < 0.25)
    let waveform = AudioVisualization.waveform(probe)
    #expect(waveform.count == 96)
    #expect(waveform.contains { $0 > 0.4 })
    #expect(waveform.contains { $0 < -0.4 })
}
