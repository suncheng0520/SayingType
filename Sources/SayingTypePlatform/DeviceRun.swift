import AVFoundation
import CoreAudio
import Foundation
import SayingTypeAudio

/// One named device, listened to directly.
///
/// `MicrophoneRun` cannot do this. An `AVAudioEngine` begins, before anything can be said
/// to it, by making an aggregate of the system's default output and input, and that is
/// where the eight seconds went when the defaults were Bluetooth headphones: the
/// headphones were woken into their call mode to be the microphone, whichever microphone
/// was wanted. Pointing the engine at another device afterwards is too late.
///
/// So this asks Core Audio for the device's input and nothing else. The device calls back
/// on its own realtime thread with what it heard, in its own format, and that is converted
/// and handed on exactly as the engine's tap does it.
final class DeviceRun: CaptureRun, @unchecked Sendable {

    /// Touched only from the device's realtime thread.
    private final class FirstBuffer: @unchecked Sendable {
        var arrived = false
    }

    private typealias Listener = (
        object: AudioObjectID, address: AudioObjectPropertyAddress,
        block: AudioObjectPropertyListenerBlock
    )

    private let device: AudioDeviceID
    private let procedure: AudioDeviceIOProcID
    private let resampler: AudioResampler
    private let queue = DispatchQueue(label: "dev.sayingtype.recorder.device")
    private var listeners: [Listener] = []
    let format: String

    /// How long to wait for the device to deliver anything before calling it dead.
    private static let patience = 2.0

    init(
        device chosen: InputDevice,
        deliver: @escaping @Sendable ([Float]) -> Void,
        changed: @escaping @Sendable () -> Void
    ) throws {
        let device = chosen.deviceID
        let streams: [AudioStreamID] = HAL.array(
            of: device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        guard let stream = streams.first,
            var description: AudioStreamBasicDescription = HAL.value(
                of: stream, kAudioStreamPropertyVirtualFormat)
        else { throw AudioRecorder.RecordingError.noInputDevice }

        // What Core Audio hands every client of a device: 32-bit float, the channels of a
        // stream interleaved. Anything else is left to the engine, which copes.
        guard description.mFormatID == kAudioFormatLinearPCM,
            description.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            description.mBitsPerChannel == 32,
            description.mBytesPerFrame > 0,
            let inputFormat = AVAudioFormat(streamDescription: &description),
            let resampler = AudioResampler(from: inputFormat)
        else {
            throw AudioRecorder.RecordingError.cannotConvert(
                from: description.mSampleRate, to: AudioRecorder.sampleRate)
        }
        let bytesPerFrame = description.mBytesPerFrame

        let first = FirstBuffer()
        let listening = DispatchSemaphore(value: 0)
        var procedure: AudioDeviceIOProcID?
        let created = AudioDeviceCreateIOProcIDWithBlock(&procedure, device, nil) {
            _, input, _, _, _ in
            // The first buffer is the first input stream's, which is the one described.
            let heard = input.pointee.mBuffers
            guard heard.mData != nil, heard.mDataByteSize >= bytesPerFrame else { return }
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: heard)
            guard
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: inputFormat, bufferListNoCopy: &list, deallocator: nil)
            else { return }
            buffer.frameLength = heard.mDataByteSize / bytesPerFrame
            let converted = resampler.resample(buffer)
            if !converted.isEmpty { deliver(converted) }
            if !first.arrived {
                first.arrived = true
                listening.signal()
            }
        }
        guard created == noErr, let procedure else {
            throw AudioRecorder.RecordingError.engineFailed(
                "the device would not be listened to (\(created))")
        }
        let started = AudioDeviceStart(device, procedure)
        guard started == noErr else {
            AudioDeviceDestroyIOProcID(device, procedure)
            throw AudioRecorder.RecordingError.engineFailed(
                "the device would not start (\(started))")
        }
        // Started is not yet listening. The indicator appears when this returns, and
        // whoever sees it starts to speak, so it returns when sound is arriving.
        guard listening.wait(timeout: .now() + Self.patience) == .success else {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
            throw AudioRecorder.RecordingError.engineFailed("the device delivered nothing")
        }

        self.device = device
        self.procedure = procedure
        self.resampler = resampler
        format =
            "\(Int(description.mSampleRate)) Hz, \(description.mChannelsPerFrame) ch, direct"

        // Unplugged, or its format changed under the conversion set up above. Either way
        // this run is over, and the recorder opens another on whatever is there now.
        listen(to: device, kAudioDevicePropertyDeviceIsAlive, changed)
        listen(to: device, kAudioDevicePropertyNominalSampleRate, changed)
        listen(to: stream, kAudioStreamPropertyVirtualFormat, changed)
    }

    private func listen(
        to object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        _ changed: @escaping @Sendable () -> Void
    ) {
        var address = HAL.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
        guard AudioObjectAddPropertyListenerBlock(object, &address, queue, block) == noErr
        else { return }
        listeners.append((object, address, block))
    }

    var dropped: Int { resampler.droppedFrames }

    func stop() {
        for listener in listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(
                listener.object, &address, queue, listener.block)
        }
        listeners = []
        AudioDeviceStop(device, procedure)
        AudioDeviceDestroyIOProcID(device, procedure)
    }
}
