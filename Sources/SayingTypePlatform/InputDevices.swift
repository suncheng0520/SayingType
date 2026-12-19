import CoreAudio
import Foundation

/// One device the system can record from.
public struct InputDevice: Equatable, Sendable, Identifiable {

    public enum Transport: Equatable, Sendable {
        case builtIn
        case usb
        case bluetooth
        /// A phone or tablet lending its microphone.
        case continuity
        case virtual
        case other
    }

    /// Core Audio's number for the device. It changes when the device is reconnected.
    public let deviceID: AudioDeviceID
    /// The device's own identifier, which does not change, and is what a choice is kept by.
    public let uid: String
    public let name: String
    public let transport: Transport

    public var id: String { uid }

    /// Whether opening it is something its owner notices: headphones leave their music
    /// mode to become a microphone, and a phone chimes. Such a device is opened when
    /// someone has asked to dictate and not a moment before.
    public var isDisturbedByOpening: Bool {
        transport == .bluetooth || transport == .continuity
    }

    public init(deviceID: AudioDeviceID, uid: String, name: String, transport: Transport) {
        self.deviceID = deviceID
        self.uid = uid
        self.name = name
        self.transport = transport
    }
}

/// Which microphone a recording should use, given what was chosen and what is connected.
///
/// The system's own choice of input is whatever connected last. Headphones become the
/// microphone the moment they are put on, and headphones in their call mode are slow to
/// wake, poor to listen through, and lower the quality of whatever is playing in them. So
/// a person can name the microphone they mean, and it is used whenever it is there.
public enum MicrophoneChoice: Equatable, Sendable {
    /// Nothing was chosen: whatever the system's input is.
    case systemDefault
    /// The chosen device, and it is connected.
    case device(InputDevice)
    /// A device was chosen and is not connected, so the system's input stands in. The
    /// choice is kept: it applies again when the device comes back.
    case missing(uid: String)

    public static func resolve(uid: String?, among devices: [InputDevice]) -> MicrophoneChoice {
        guard let uid, !uid.isEmpty else { return .systemDefault }
        if let device = devices.first(where: { $0.uid == uid }) { return .device(device) }
        return .missing(uid: uid)
    }

    /// The device a recording would be made from: the chosen one when it is connected,
    /// the system's otherwise.
    public static func device(
        uid: String?, among devices: [InputDevice], systemDefault: InputDevice?
    ) -> InputDevice? {
        if case .device(let device) = resolve(uid: uid, among: devices) { return device }
        return systemDefault
    }
}

/// The input devices connected now.
public enum InputDevices {

    public static func all() -> [InputDevice] {
        let ids: [AudioDeviceID] = HAL.array(
            of: AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        return ids.compactMap(device)
    }

    /// The device a recording made now would use, given which was chosen.
    public static func current(chosen uid: String?) -> InputDevice? {
        MicrophoneChoice.device(uid: uid, among: all(), systemDefault: systemDefault())
    }

    /// Asks the audio system the questions every recording begins with, and opens nothing.
    ///
    /// The first of them a process asks takes seconds to be answered: 2.7 s was measured,
    /// while the system sets up its side of things, and it was the first recording after
    /// each launch that waited for it. Asked at launch, on a thread nobody is waiting on,
    /// they are answered before any key is pressed. No device is started, so the
    /// microphone's light stays off.
    public static func warmUp() {
        for device in all() {
            let streams: [AudioStreamID] = HAL.array(
                of: device.deviceID, kAudioDevicePropertyStreams,
                scope: kAudioObjectPropertyScopeInput)
            if let stream = streams.first {
                let _: AudioStreamBasicDescription? = HAL.value(
                    of: stream, kAudioStreamPropertyVirtualFormat)
            }
        }
        _ = systemDefault()
    }

    /// The device the system records from when nothing else is said.
    public static func systemDefault() -> InputDevice? {
        let id: AudioDeviceID? = HAL.value(
            of: AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
        return id.flatMap(device)
    }

    private static func device(_ id: AudioDeviceID) -> InputDevice? {
        let streams: [AudioStreamID] = HAL.array(
            of: id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        guard !streams.isEmpty,
            let uid = HAL.string(of: id, kAudioDevicePropertyDeviceUID),
            // `AVAudioEngine` makes aggregates of the default devices for itself, and they
            // are visible from inside the process that made them. Nobody chose those.
            !uid.hasPrefix("CADefaultDeviceAggregate")
        else { return nil }
        let code: UInt32 = HAL.value(of: id, kAudioDevicePropertyTransportType) ?? 0
        return InputDevice(
            deviceID: id,
            uid: uid,
            name: HAL.string(of: id, kAudioObjectPropertyName) ?? uid,
            transport: transport(code)
        )
    }

    private static func transport(_ code: UInt32) -> InputDevice.Transport {
        switch code {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeUSB: .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeContinuityCaptureWired,
            kAudioDeviceTransportTypeContinuityCaptureWireless:
            .continuity
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: .virtual
        default: .other
        }
    }
}

/// Core Audio's property calls, which are all the same call with different sizes.
enum HAL {

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T>(
        of object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> T? {
        var address = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr,
            size == UInt32(MemoryLayout<T>.size)
        else { return nil }
        return pointer.pointee
    }

    static func array<T>(
        of object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [T] {
        var address = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0
        else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        return [T](unsafeUninitializedCapacity: count) { buffer, initialized in
            var size = size
            let status = AudioObjectGetPropertyData(
                object, &address, 0, nil, &size, buffer.baseAddress!)
            initialized = status == noErr ? Int(size) / MemoryLayout<T>.stride : 0
        }
    }

    static func string(of object: AudioObjectID, _ selector: AudioObjectPropertySelector)
        -> String?
    {
        var address = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
