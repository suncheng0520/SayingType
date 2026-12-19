import AVFoundation
import Foundation
import os

/// Captures microphone audio and hands back 16 kHz mono float samples, which is the only
/// format the recognition engine accepts.
///
/// Three things make this the most delicate piece of platform code in the project.
///
/// Audio arrives on Core Audio's realtime thread. What happens there must not allocate more
/// than it has to, must never block, and must never touch Swift concurrency. So it does the
/// smallest possible job: convert the buffer and append it under a lock.
///
/// None of the audio classes is `Sendable`, and that thread is one Swift knows nothing
/// about. The unchecked conformance below is not a shortcut around that. It is a claim that
/// this type does the synchronisation itself, and it does: the samples are behind `lock`,
/// and everything else is behind `control`.
///
/// And the microphone is not a fixed thing. Bluetooth headphones connect, and the system's
/// input moves to them and back several times within a few seconds, at a different sample
/// rate each time. The system stops whatever was listening and says so in a notification
/// and nowhere else. So every recording opens the input afresh (`MicrophoneRun`), and a
/// recording whose device changes under it is carried on with the new device, keeping what
/// it already has.
///
/// A device also takes its time to open: half a second for a display's microphone, and
/// nineteen seconds once for headphones. `start` and `stop` wait for it, which suits a
/// command-line tool. An app that has an indicator to draw uses `begin` and `finish`,
/// which do the same two things on a queue of the recorder's own and say when they are
/// done.
public final class AudioRecorder: @unchecked Sendable {

    public enum RecordingError: Error, CustomStringConvertible {
        case permissionDenied
        case noInputDevice
        case cannotConvert(from: Double, to: Double)
        case engineFailed(String)

        public var description: String {
            switch self {
            case .permissionDenied:
                "microphone access has not been granted"
            case .noInputDevice:
                "no audio input device is available"
            case .cannotConvert(let from, let to):
                "cannot resample from \(from) Hz to \(to) Hz"
            case .engineFailed(let detail):
                "the audio engine failed to start: \(detail)"
            }
        }
    }

    /// What WhisperKit expects: 16 kHz, mono, 32-bit float, non-interleaved.
    public static let sampleRate = 16_000.0

    /// Opens the input. It is told which microphone was chosen, if one was, and given the
    /// two things a run has to say: here is audio, and my device has changed.
    typealias Opening =
        @Sendable (
            _ chosen: String?,
            _ deliver: @escaping @Sendable ([Float]) -> Void,
            _ changed: @escaping @Sendable () -> Void
        ) throws -> any CaptureRun

    /// How many times to try the new device after a change, and how long between tries. A
    /// device that has just appeared is often not ready for the first of them. Two seconds
    /// in all: the change that prompted this took four, and was three changes.
    static let restartAttempts = 10
    private let restartPause: TimeInterval

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "audio")

    private let open: Opening
    /// Held to start, stop or replace a run, and to read or write the six that follow.
    private let control = NSLock()
    private var run: (any CaptureRun)?
    private var isRunning = false
    /// Counts runs opened, or attempted. Tells a run its own audio and news from another's.
    private var serial = 0
    /// Counts recordings, so that a retry left over from one cannot start the next.
    private var session = 0
    private var changes = 0
    private var droppedBefore = 0
    /// Where a change of device is dealt with: never on the thread that announces it.
    private let restarts = DispatchQueue(label: "dev.sayingtype.recorder.restarts")
    /// Where `begin` and `finish` do their waiting, one after the other.
    private let commands = DispatchQueue(
        label: "dev.sayingtype.recorder.commands", qos: .userInteractive)

    /// Its own lock, so that choosing a microphone never waits for one to open. Also
    /// held for the three that follow, which are asked about from the main thread.
    private let choosing = NSLock()
    private var chosen: String?
    /// Counts the times `begin` was called, and the last of them `finish` has ended.
    private var begun = 0
    private var ended = 0
    private var awake = false

    private let lock = NSLock()
    private var samples: [Float] = []
    /// The serial of the run whose audio is being kept, or zero for none.
    private var accepted = 0

    public convenience init() {
        self.init(
            opening: { try Self.openMicrophone(chosen: $0, deliver: $1, changed: $2) },
            restartPause: 0.2
        )
    }

    /// The chosen device listened to directly, if it is connected and will open; the
    /// system's input through an audio engine otherwise.
    ///
    /// Otherwise, and not an error: someone who chose the microphone on their display and
    /// then took the laptop elsewhere still wants to dictate.
    private static func openMicrophone(
        chosen: String?,
        deliver: @escaping @Sendable ([Float]) -> Void,
        changed: @escaping @Sendable () -> Void
    ) throws -> any CaptureRun {
        switch MicrophoneChoice.resolve(uid: chosen, among: InputDevices.all()) {
        case .device(let device):
            do {
                return try DeviceRun(device: device, deliver: deliver, changed: changed)
            } catch {
                log.error(
                    "the chosen microphone did not open, using the system's: \(String(describing: error), privacy: .public)"
                )
            }
        case .missing:
            log.notice("the chosen microphone is not connected, using the system's")
        case .systemDefault:
            break
        }
        return try MicrophoneRun(deliver: deliver, changed: changed)
    }

    init(opening: @escaping Opening, restartPause: TimeInterval) {
        open = opening
        self.restartPause = restartPause
    }

    deinit {
        run?.stop()
    }

    /// Seconds of audio captured so far, for a level meter or a duration readout.
    public var capturedSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return Double(samples.count) / Self.sampleRate
    }

    /// Peak amplitude of the most recent audio, so the interface can show that something is
    /// being heard. A recording indicator that does not move is indistinguishable from a
    /// broken microphone.
    public func recentPeak(overLast seconds: Double = 0.1) -> Float {
        lock.lock()
        defer { lock.unlock() }
        let window = max(1, Int(seconds * Self.sampleRate))
        return samples.suffix(window).reduce(0) { max($0, abs($1)) }
    }

    /// What has been captured so far, from `offset` onwards, while still recording.
    ///
    /// A copy, taken under the lock the audio is appended under, so the caller may keep it.
    /// For showing the words while they are being said: the caller remembers how much it
    /// has already dealt with and asks only for the rest.
    public func samples(from offset: Int) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        guard offset < samples.count else { return [] }
        return Array(samples[max(0, offset)...])
    }

    /// The identifier of the microphone to record from, as `InputDevice.uid`, or nil for
    /// whatever the system's input is. Takes effect at the next recording.
    public var microphoneUID: String? {
        get {
            choosing.lock()
            defer { choosing.unlock() }
            return chosen
        }
        set {
            choosing.lock()
            chosen = newValue
            choosing.unlock()
        }
    }

    /// How many times the input device changed during this recording, or the last one.
    public var inputChanges: Int {
        control.lock()
        defer { control.unlock() }
        return changes
    }

    /// Frames the converter refused, which should be zero. Worth surfacing rather than
    /// hiding, because dropped audio is the kind of fault that is otherwise only noticed as
    /// occasional missing words.
    public var dropped: Int {
        control.lock()
        defer { control.unlock() }
        return droppedBefore + (run?.dropped ?? 0)
    }

    /// Starts a recording on the input device as it is now.
    ///
    /// Tries twice. The failure this was written for is a device that changes its format
    /// because it is being started, and by the time the first attempt has failed the change
    /// has happened, so a second one from nothing sees the device as it now is.
    ///
    /// Throws if the device will not start, and leaves the recorder as it was: the next
    /// call tries again. A microphone that would not start is a fact about one moment,
    /// most often the moment a device was connecting, and not about the recorder.
    public func start() throws {
        control.lock()
        defer { control.unlock() }
        guard !isRunning else { return }

        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
        session += 1
        changes = 0
        droppedBefore = 0

        let began = ProcessInfo.processInfo.systemUptime
        do {
            try openRun()
        } catch {
            Self.log.notice(
                "the input did not open, trying once more: \(String(describing: error), privacy: .public)"
            )
            do {
                try openRun()
            } catch {
                Self.log.error(
                    "recording did not start: \(String(describing: error), privacy: .public)")
                throw error
            }
        }
        isRunning = true
        let took = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
        Self.log.notice(
            "recording started in \(took) ms at \(self.run?.format ?? "", privacy: .public)")
    }

    /// Stops capture and returns everything recorded, leaving the recorder ready to be
    /// started again.
    @discardableResult
    public func stop() -> [Float] {
        control.lock()
        defer { control.unlock() }
        guard isRunning else { return [] }
        closeRun()
        isRunning = false

        lock.lock()
        defer { lock.unlock() }
        let captured = samples
        samples = []
        return captured
    }

    // MARK: - Without waiting

    /// Starts a recording without waiting for the device, and says how it went.
    ///
    /// The same as `start`, done elsewhere. `opened` is called on the recorder's own
    /// queue, when sound is arriving or when the device has refused twice; what was heard
    /// in between is already being kept. Until then `recentPeak` and `samples(from:)`
    /// answer at once with nothing, and never wait.
    ///
    /// `begin` and `finish` are done in the order they were asked for, however long each
    /// takes. So a recording that is ended before its device has opened is opened, closed
    /// at once and has nothing in it, and one begun straight after it waits its turn and
    /// is not mistaken for the first.
    ///
    /// One that is ended before its turn has come is not opened at all, and is told
    /// `Abandoned`. A key tapped five times in a second asks for the microphone five
    /// times; it should be opened once, not five times one after the other with the
    /// sixth press waiting behind them.
    public func begin(_ opened: @escaping @Sendable (Result<Void, any Error>) -> Void) {
        choosing.lock()
        begun += 1
        let number = begun
        choosing.unlock()
        commands.async { [self] in
            choosing.lock()
            let wanted = number > ended
            choosing.unlock()
            opened(wanted ? Result { try start() } : .failure(Abandoned()))
        }
    }

    /// What `begin` answers when `finish` was called before its turn came.
    public struct Abandoned: Error {}

    /// Stops capture without waiting for the device, and hands over everything recorded.
    ///
    /// The same as `stop`, done elsewhere, after whatever `begin` came before it.
    /// `recorded` is called on the recorder's own queue.
    public func finish(_ recorded: @escaping @Sendable ([Float]) -> Void = { _ in }) {
        choosing.lock()
        ended = begun
        choosing.unlock()
        commands.async { [self] in
            recorded(stop())
        }
    }

    /// Forgets what has been captured so far and goes on listening.
    ///
    /// For a microphone that was opened before anyone was asked to speak. What it heard
    /// until then is the room, and whatever sound said "now"; it is nobody's sentence and
    /// is not kept. Never waits.
    public func discardCaptured() {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    /// Wakes the audio system, on the recorder's own queue, so that the first recording
    /// does not wait for it. See `InputDevices.warmUp`. A recording begun meanwhile waits
    /// its turn behind this, which is the wait it would have had anyway.
    public func warmUp() {
        commands.async {
            let began = ProcessInfo.processInfo.systemUptime
            InputDevices.warmUp()
            let took = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
            Self.log.notice("the audio system answered in \(took) ms")
            self.choosing.lock()
            self.awake = true
            self.choosing.unlock()
        }
    }

    /// Whether `warmUp` has finished. Until it has, asking the audio system anything
    /// may wait for seconds, so nothing that must not wait should ask.
    public var hasWarmedUp: Bool {
        choosing.lock()
        defer { choosing.unlock() }
        return awake
    }

    /// Returns once everything asked of `begin` and `finish` so far has been done. For
    /// tests.
    func drain() {
        commands.sync {}
    }

    // MARK: - Runs

    /// Opens the input and begins keeping its audio. `control` must be held.
    private func openRun() throws {
        serial += 1
        let serial = serial
        accept(serial)
        do {
            run = try open(
                microphoneUID,
                { [weak self] samples in self?.keep(samples, from: serial) },
                { [weak self] in self?.inputChanged(under: serial) }
            )
        } catch {
            accept(0)
            throw error
        }
    }

    /// Stops the current run, if there is one. `control` must be held.
    private func closeRun() {
        run?.stop()
        // After stopping it and not before, so the last buffer it delivered is kept, and a
        // straggler that arrives later still is not.
        accept(0)
        droppedBefore += run?.dropped ?? 0
        run = nil
    }

    private func accept(_ serial: Int) {
        lock.lock()
        accepted = serial
        lock.unlock()
    }

    /// Called on Core Audio's realtime thread. Keep it short.
    private func keep(_ heard: [Float], from serial: Int) {
        lock.lock()
        if serial == accepted {
            samples.append(contentsOf: heard)
        }
        lock.unlock()
    }

    // MARK: - A change of device

    /// A run says its device changed. Called on the audio engine's own queue, where the
    /// engine may be neither stopped nor released without waiting on itself for ever. So
    /// nothing is done here but to pass it on.
    private func inputChanged(under serial: Int) {
        restarts.async { [weak self] in
            self?.carryOn(after: serial)
        }
    }

    /// Carries the recording on with whatever the input device is now.
    ///
    /// What was captured is kept and what follows is added to it. The moment of the change
    /// is lost; nothing can be done about sound that no device delivered. If no device
    /// starts within the attempts allowed, the recording simply has no more added to it,
    /// and stopping it returns what it had.
    private func carryOn(after serial: Int) {
        control.lock()
        // News from a run that has already been replaced says nothing about its successor.
        guard isRunning, run != nil, serial == self.serial else {
            control.unlock()
            return
        }
        let session = session
        closeRun()
        changes += 1
        control.unlock()
        Self.log.notice("the input device changed while recording")

        for attempt in 1...Self.restartAttempts {
            control.lock()
            guard isRunning, session == self.session else {
                control.unlock()
                return
            }
            let opened = Result { try openRun() }
            let format = run?.format ?? ""
            control.unlock()

            switch opened {
            case .success:
                Self.log.notice(
                    "carried on at \(format, privacy: .public), attempt \(attempt)")
                return
            case .failure(let error) where attempt == Self.restartAttempts:
                Self.log.error(
                    "no input after the change: \(String(describing: error), privacy: .public)")
            case .failure:
                Thread.sleep(forTimeInterval: restartPause)
            }
        }
    }

    /// Returns once every change of device announced so far has been dealt with. For tests.
    func settle() {
        restarts.sync {}
    }

    // MARK: - Saving

    /// Writes samples to a 16 kHz mono WAV file.
    ///
    /// Not needed for dictation, but needed constantly while working on it: a captured
    /// recording that produced a strange transcript can be listened to, replayed through
    /// `sayingtype transcribe`, and kept as a fixture.
    public static func writeWAV(_ samples: [Float], to url: URL) throws {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: false
            )
        else {
            throw RecordingError.cannotConvert(from: sampleRate, to: sampleRate)
        }

        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
        )

        // In chunks, so that a long recording does not need one enormous buffer.
        let chunk = 16_384
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            guard
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: format,
                    frameCapacity: AVAudioFrameCount(count)
                )
            else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                buffer.floatChannelData?[0].update(
                    from: source.baseAddress! + offset,
                    count: count
                )
            }
            try file.write(from: buffer)
            offset += count
        }
    }
}
