import CoreAudio
import Foundation

@MainActor
public final class OutputDeviceMonitor {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static var defaultOutput = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private var listener: AudioObjectPropertyListenerBlock?

    public init() {}

    public var currentUID: String? {
        var address = Self.defaultOutput
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(Self.system, &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }

        address.mSelector = kAudioDevicePropertyDeviceUID
        var identifier: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: identifier))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &identifier) == noErr,
              let identifier else { return nil }
        return identifier.takeRetainedValue() as String
    }

    public func start(onChange: @escaping @MainActor (String?) -> Void) {
        stop()
        var address = Self.defaultOutput
        let callback: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                onChange(self.currentUID)
            }
        }
        if AudioObjectAddPropertyListenerBlock(Self.system, &address, .main, callback) == noErr {
            listener = callback
        }
    }

    public func stop() {
        guard let listener else { return }
        var address = Self.defaultOutput
        AudioObjectRemovePropertyListenerBlock(Self.system, &address, .main, listener)
        self.listener = nil
    }
}
