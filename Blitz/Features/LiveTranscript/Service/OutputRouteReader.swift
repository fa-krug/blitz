import CoreAudio

/// The default output device, read from Core Audio as an `OutputRoute`.
enum OutputRouteReader {
    /// The jack's data source when a headphone is plugged in: 'hdpn'.
    private static let headphoneSource: UInt32 = 0x6864_706E

    static func current() -> OutputRoute? {
        guard
            let device = uint32(
                AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice),
            device != kAudioObjectUnknown
        else { return nil }
        let transport: OutputRoute.Transport =
            switch uint32(device, kAudioDevicePropertyTransportType) {
            case kAudioDeviceTransportTypeBuiltIn: .builtIn
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
            case kAudioDeviceTransportTypeUSB: .usb
            default: .other
            }
        let source = uint32(device, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
        return OutputRoute(
            name: string(device, kAudioObjectPropertyName) ?? "",
            uid: string(device, kAudioDevicePropertyDeviceUID) ?? "",
            transport: transport, jackHeadphones: source == headphoneSource)
    }

    private static func uint32(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value?.takeRetainedValue() as String?
    }
}
