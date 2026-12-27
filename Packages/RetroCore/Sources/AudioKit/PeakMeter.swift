import Accelerate
import AudioMeter
import AVFAudio

// The pointer is immutable. Only the C atomic functions read or change its value.
final class PeakMeter: @unchecked Sendable {
    private let storage: OpaquePointer

    init?() {
        guard let storage = RetroPeakCreate() else { return nil }
        self.storage = storage
    }

    deinit { RetroPeakDestroy(storage) }

    func record(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { return }
        let stride = vDSP_Stride(buffer.stride)
        for channel in 0..<Int(buffer.format.channelCount) {
            var maximum: Float = 0
            vDSP_maxmgv(channels[channel], stride, &maximum, vDSP_Length(buffer.frameLength))
            RetroPeakRecord(storage, maximum)
        }
    }

    func take() -> Float { RetroPeakTake(storage) }
}
