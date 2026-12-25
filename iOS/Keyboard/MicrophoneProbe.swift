import AVFoundation
import os

/// The experiment this build exists for: whether a keyboard may listen.
///
/// Apple's documentation says a custom keyboard has no microphone. Products on sale say
/// theirs has. Nobody here has tried, so this tries, one step at a time, and says how far
/// it got and what the system answered at the step that stopped it. It listens for two
/// seconds and keeps nothing: only how many samples came and how loud the loudest was,
/// because a microphone that opens and hears only zeros has not been given to us either.
enum MicrophoneProbe {

    /// How far the attempt got.
    enum Stage: String, Sendable {
        case permission = "asking permission"
        case category = "setting the session's category"
        case activation = "activating the session"
        case input = "finding an input"
        case engine = "starting the audio engine"
        case heard = "listening"
    }

    struct Finding: Sendable, Equatable {
        /// The last step reached. `.heard` means every step before it was allowed.
        var stage: Stage
        /// The system's error code at the step that stopped it, if one did.
        var code: Int?
        /// What the system says about permission: undetermined, denied or granted.
        var permission: String
        var frames = 0
        var peak: Float = 0

        /// Whether sound, and not only silence, reached the keyboard.
        var heardSound: Bool { stage == .heard && frames > 0 && peak > 0.001 }
    }

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "keyboard")

    static func run(seconds: Double = 2) async -> Finding {
        let finding = await attempt(seconds: seconds)
        let peak = String(format: "%.4f", finding.peak)
        log.notice(
            """
            microphone probe: reached \(finding.stage.rawValue, privacy: .public), \
            code \(finding.code ?? 0), permission \(finding.permission, privacy: .public), \
            \(finding.frames) frames, peak \(peak, privacy: .public)
            """)
        return finding
    }

    private static func attempt(seconds: Double) async -> Finding {
        var finding = Finding(stage: .permission, permission: permission)
        if AVAudioApplication.shared.recordPermission == .undetermined {
            // A keyboard may not be able to put the question at all. Whatever it answers
            // is part of the finding.
            _ = await AVAudioApplication.requestRecordPermission()
            finding.permission = permission
        }
        guard AVAudioApplication.shared.recordPermission == .granted else { return finding }

        let session = AVAudioSession.sharedInstance()
        finding.stage = .category
        do {
            try session.setCategory(.record, mode: .measurement)
        } catch {
            finding.code = (error as NSError).code
            return finding
        }
        finding.stage = .activation
        do {
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            finding.code = (error as NSError).code
            return finding
        }
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }

        finding.stage = .input
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return finding }

        finding.stage = .engine
        let tally = Tally()
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            var loudest: Float = 0
            for index in 0..<Int(buffer.frameLength) { loudest = max(loudest, abs(channel[index])) }
            tally.add(frames: Int(buffer.frameLength), peak: loudest)
        }
        defer {
            input.removeTap(onBus: 0)
            engine.stop()
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            finding.code = (error as NSError).code
            return finding
        }

        finding.stage = .heard
        try? await Task.sleep(for: .seconds(seconds))
        (finding.frames, finding.peak) = tally.result
        return finding
    }

    private static var permission: String {
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: "undetermined"
        case .denied: "denied"
        case .granted: "granted"
        @unknown default: "unknown"
        }
    }

    /// How much was heard and how loud, counted on the audio system's thread.
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var frames = 0
        private var peak: Float = 0

        func add(frames: Int, peak: Float) {
            lock.withLock {
                self.frames += frames
                self.peak = max(self.peak, peak)
            }
        }

        var result: (Int, Float) { lock.withLock { (frames, peak) } }
    }
}
