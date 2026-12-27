import Accelerate
import AudioMeter
import AVFAudio

// The tap is the sole producer; the main actor is the sole consumer. C owns
// three fixed buffers and synchronizes the handoff with lock-free atomics.
final class PCMBuffer: @unchecked Sendable {
    static let size = Int(RetroPCMFrameCount)
    private let storage: OpaquePointer

    init?() {
        guard let storage = RetroPCMCreate() else { return nil }
        self.storage = storage
    }

    deinit { RetroPCMDestroy(storage) }

    func setCapture(_ enabled: Bool) { RetroPCMSetCapture(storage, enabled) }

    func write(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?.pointee else { return }
        RetroPCMWrite(storage, channel, Int(buffer.frameLength), buffer.stride, buffer.format.sampleRate)
    }

    func take(into samples: inout [Float]) -> Double? {
        var rate = 0.0
        return RetroPCMTake(storage, &samples, &rate) ? rate : nil
    }
}

public enum VisualizationMode: String, CaseIterable, Sendable {
    case off, spectrum, waveform
}

final class AudioVisualization {
    static let bandCount = 28
    private static let floorDB: Float = -80
    private let setup: FFTSetup
    private let fftOrder = vDSP_Length(11)
    private let window: [Float]
    private let windowSum: Float
    private var samples = [Float](repeating: 0, count: PCMBuffer.size)
    private var real = [Float](repeating: 0, count: PCMBuffer.size / 2)
    private var imag = [Float](repeating: 0, count: PCMBuffer.size / 2)

    init?() {
        guard let setup = vDSP_create_fftsetup(vDSP_Length(11), FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        var window = [Float](repeating: 0, count: PCMBuffer.size)
        vDSP_hann_window(&window, vDSP_Length(window.count), Int32(vDSP_HANN_NORM))
        self.window = window
        windowSum = window.reduce(0, +)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func frame(from source: PCMBuffer, mode: VisualizationMode) -> [Float]? {
        guard mode != .off, let rate = source.take(into: &samples) else { return nil }
        switch mode {
        case .off: return nil
        case .spectrum: return spectrum(samples, rate: rate)
        case .waveform: return Self.waveform(samples)
        }
    }

    func spectrum(_ values: [Float], rate: Double) -> [Float] {
        guard values.count == PCMBuffer.size, rate.isFinite, rate > 40 else { return [] }
        for index in real.indices {
            let sample = index * 2
            real[index] = values[sample] * window[sample]
            imag[index] = values[sample + 1] * window[sample + 1]
        }
        real.withUnsafeMutableBufferPointer { real in
            imag.withUnsafeMutableBufferPointer { imag in
                guard let realValues = real.baseAddress, let imaginaryValues = imag.baseAddress else { return }
                var split = DSPSplitComplex(realp: realValues, imagp: imaginaryValues)
                vDSP_fft_zrip(setup, &split, 1, fftOrder, FFTDirection(FFT_FORWARD))
            }
        }
        let hzPerBin = rate / Double(PCMBuffer.size)
        let upper = min(20_000, rate / 2)
        return (0..<Self.bandCount).map { index in
            let lowerHz = 20 * pow(upper / 20, Double(index) / Double(Self.bandCount))
            let upperHz = 20 * pow(upper / 20, Double(index + 1) / Double(Self.bandCount))
            let first = min(real.count - 1, max(1, Int(lowerHz / hzPerBin)))
            let end = min(real.count, max(first + 1, Int((upperHz / hzPerBin).rounded(.up))))
            var magnitude: Float = 0
            for bin in first..<end { magnitude = max(magnitude, hypot(real[bin], imag[bin])) }
            let amplitude = max(magnitude / windowSum, 0.0001)
            let db = 20 * log10(amplitude)
            return min(1, max(0, (db - Self.floorDB) / -Self.floorDB))
        }
    }

    static func waveform(_ samples: [Float]) -> [Float] {
        let width = 96
        guard samples.count >= width else { return [] }
        return (0..<width).map { column in
            let start = column * samples.count / width
            let end = (column + 1) * samples.count / width
            let sample = samples[start..<end].max { abs($0) < abs($1) } ?? 0
            return min(1, max(-1, sample))
        }
    }
}
