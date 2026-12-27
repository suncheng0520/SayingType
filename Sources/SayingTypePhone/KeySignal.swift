import Foundation
import notify

/// What the keyboard's key asks of the app that is standing by.
public struct KeyRequest: Codable, Equatable, Sendable {

    public enum What: String, Codable, Equatable, Sendable {
        /// Open the microphone for one sentence.
        case start
        /// Close it and send the sentence back.
        case stop
        /// Close it and keep the sentence: the field is no longer in front of anybody.
        case cancel
    }

    /// Which press of the key this is. A start and the stop or cancel that ends it carry
    /// the same one, and so does the sentence the app leaves in answer.
    public var id: UUID
    public var date: Date
    public var what: What

    public init(id: UUID, date: Date, what: What) {
        self.id = id
        self.date = date
        self.what = what
    }
}

/// What the app says of itself, for the keyboard to read.
public struct StandbyState: Codable, Equatable, Sendable {

    public enum Doing: String, Codable, Equatable, Sendable {
        case idle
        case opening
        case listening
        case recognising
        /// The microphone would not open for the key's request.
        case refused
    }

    public var date: Date
    /// Whether its window is up, so that a request to begin would be listened to.
    public var standing: Bool
    public var doing: Doing
    /// The press of a keyboard's key that what it is doing answers, or nil when it is
    /// doing nothing or the app's own button began it. A keyboard believes `listening`
    /// and `refused` only of its own press.
    public var press: UUID?
    /// While it is recognising: how long, in seconds from the end of the recording, the
    /// sentence may take to come, when that is longer than a keyboard waits by itself.
    /// Nil when it says nothing of it, which is every sentence the built-in recogniser
    /// was given from the start. A keyboard believes it only of its own press, and
    /// never past `KeyDictation.longestWait`.
    public var mayTake: TimeInterval?

    public init(
        date: Date, standing: Bool, doing: Doing, press: UUID? = nil,
        mayTake: TimeInterval? = nil
    ) {
        self.date = date
        self.standing = standing
        self.doing = doing
        self.press = press
        self.mayTake = mayTake
    }

    /// Whether this was said recently enough to be believed, `age` being how long ago.
    /// Said ahead of the clock, it is not believed either.
    public static func isFresh(_ age: TimeInterval) -> Bool {
        age >= -1 && age <= KeySignal.stale
    }
}

/// How the keyboard asks the app that is standing by to listen, and how the app says what
/// it is doing. Three small files in the folder the two share, and a notification that
/// says only "look".
///
/// **A notification carries no authority.** Any program on the phone can post one. What
/// the app acts on is a request in the shared folder, which nobody else can write, and it
/// is removed before it is acted on, so that it is good for once. One that cannot be
/// removed is not acted on. How old a request may be is `KeyAnswer`'s to say: a request to
/// begin has two seconds, and one to stop has as long as there is a recording to stop.
///
/// **A keyboard is not always told that it has gone**: the app it is in can be ended
/// under it. So while the app listens for a keyboard, the keyboard says every second that
/// it is still on the screen (`sayThere`), and the app ends the recording when that stops;
/// see `KeyWatch`.
///
/// None of the three files holds a word that was said. A value with no state of its own:
/// the folder is the state, because two programs use it.
public struct KeySignal: Sendable {

    /// What the app said longer ago than this, it has stopped saying: it is no longer
    /// standing by, or is no longer running. It says it every second while its window is
    /// up, and twice a second while it listens for a key.
    public static let stale: TimeInterval = 2.5

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    var requestFile: URL { directory.appendingPathComponent("key-request.json") }
    var stateFile: URL { directory.appendingPathComponent("standby-state.json") }
    var thereFile: URL { directory.appendingPathComponent("key-there") }

    // MARK: - The keyboard asks

    /// Leaves a request, in place of whatever request was waiting.
    @discardableResult
    public func ask(_ what: KeyRequest.What, id: UUID, at date: Date = Date()) throws
        -> KeyRequest
    {
        let request = KeyRequest(id: id, date: date, what: what)
        try makeFolder()
        try Self.encoder.encode(request).write(to: requestFile, options: [.atomic])
        return request
    }

    public enum Taken: Equatable, Sendable {
        /// The request, which is no longer in the folder, and how old it is.
        case request(KeyRequest, age: TimeInterval)
        case nothing
        /// There is one and it could not be removed, so it is not handed over.
        case stuck
    }

    /// The app takes the request: removed first, then returned. A file that is not a
    /// request is removed and reads as nothing.
    public func take(at date: Date = Date()) -> Taken {
        guard let data = try? Data(contentsOf: requestFile) else { return .nothing }
        do {
            try FileManager.default.removeItem(at: requestFile)
        } catch {
            if FileManager.default.fileExists(atPath: requestFile.path) { return .stuck }
        }
        guard let request = try? Self.decoder.decode(KeyRequest.self, from: data) else {
            return .nothing
        }
        return .request(request, age: date.timeIntervalSince(request.date))
    }

    // MARK: - The keyboard is still on the screen

    /// The keyboard, every second while it asks, is listened for or waits for its
    /// sentence.
    public func sayThere(at date: Date = Date()) {
        try? makeFolder()
        try? Data(String(date.timeIntervalSinceReferenceDate).utf8).write(
            to: thereFile, options: [.atomic])
    }

    /// How long ago the keyboard last said it, or nil when it never did.
    public func thereAge(at date: Date = Date()) -> TimeInterval? {
        guard let data = try? Data(contentsOf: thereFile),
            let stamp = TimeInterval(String(decoding: data, as: UTF8.self))
        else { return nil }
        return date.timeIntervalSinceReferenceDate - stamp
    }

    // MARK: - The app says

    public func say(_ state: StandbyState) {
        try? makeFolder()
        try? Self.encoder.encode(state).write(to: stateFile, options: [.atomic])
    }

    /// What the app last said and how long ago. Whether that is too long ago is the
    /// reader's to say, with `stale`.
    public func state(at date: Date = Date()) -> (state: StandbyState, age: TimeInterval)? {
        guard let data = try? Data(contentsOf: stateFile),
            let state = try? Self.decoder.decode(StandbyState.self, from: data)
        else { return nil }
        return (state, date.timeIntervalSince(state.date))
    }

    /// Removes all three files. The app does this when it starts: nothing a keyboard
    /// asked of an app that was not running is to be acted on by one that is.
    public func clear() {
        for file in [requestFile, stateFile, thereFile] {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func makeFolder() throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: directory.path) else { return }
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
    }

    // MARK: - "Look"

    public enum Look: String, Sendable {
        /// The keyboard left a request.
        case request
        /// The app said something new of itself.
        case state
    }

    /// The notification's name follows the app group, as the folder does.
    static func name(_ look: Look, group: String) -> String {
        "\(group).key.\(look.rawValue)"
    }

    /// Says "look" to the other program. Darwin's notifications, which cross between
    /// programs and carry nothing.
    public static func post(_ look: Look, in bundle: Bundle = .main) {
        guard let group = SharedContainer.group(in: bundle) else { return }
        notify_post(name(look, group: group))
    }

    /// Calls `body` on the main queue whenever that is said, by anybody, for as long as
    /// the program runs.
    public static func watch(
        _ look: Look, in bundle: Bundle = .main, _ body: @escaping @Sendable () -> Void
    ) {
        guard let group = SharedContainer.group(in: bundle) else { return }
        var token: Int32 = 0
        notify_register_dispatch(name(look, group: group), &token, DispatchQueue.main) { _ in
            body()
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }()
}

/// What the app does with a request the keyboard left.
///
/// **A request to stop or to cancel is obeyed whenever a recording is in hand**: whatever
/// its age, whether the window is up or not, and whoever began the recording. It can only
/// close a microphone, or keep a sentence in the app. The fourth trial build obeyed
/// nothing while its window was down, the system took the window down as the microphone
/// opened, and the microphone stayed open for two minutes; `docs/measurements.md`
/// section 56.
///
/// **A request to begin is held to more**: two seconds old at most, which is as long as
/// the keyboard waits for an answer; the app idle; the recogniser ready; and the window
/// up, so that the app opens a microphone for a keyboard only while it can be seen to be
/// standing by.
public enum KeyAnswer {

    /// How old a request to begin may be.
    public static let longestStart: TimeInterval = 2

    public enum Action: Equatable, Sendable {
        /// Open the microphone, for the press the request names.
        case begin
        /// End the recording; its sentence goes back to the keyboard that asked.
        case finish
        /// End the recording; its sentence stays in the app.
        case finishKeeping
        /// The recording is over and its sentence on its way: it stays in the app.
        case keep
        /// Nothing is in hand. A sentence left for that press and not yet taken is
        /// removed from the folder: it is in the app.
        case withdraw
        case nothing(Reason)
    }

    public enum Reason: Equatable, Sendable {
        case tooOld
        case notStandingBy
        case engineNotReady
        /// A sentence is already in hand.
        case busy
        case noRecording
    }

    public static func action(
        for what: KeyRequest.What, age: TimeInterval, phase: PhoneDictation.Phase,
        isStandingBy: Bool, engineIsReady: Bool
    ) -> Action {
        let isRecording = phase == .opening || phase == .listening
        switch what {
        case .stop:
            return isRecording ? .finish : .nothing(.noRecording)
        case .cancel:
            if isRecording { return .finishKeeping }
            return phase == .recognising ? .keep : .withdraw
        case .start:
            // Dated ahead is a clock that was wrong, and is no fresher for it.
            guard age >= -1, age <= longestStart else { return .nothing(.tooOld) }
            guard phase == .idle else { return .nothing(.busy) }
            guard isStandingBy else { return .nothing(.notStandingBy) }
            guard engineIsReady else { return .nothing(.engineNotReady) }
            return .begin
        }
    }
}

/// Whether a recording that the keyboard's key began goes on.
///
/// Asked twice a second by a clock that belongs to nothing else, for as long as such a
/// recording is in hand: not the window's clock and not the button's. In the fourth trial
/// build it was asked from the window's clock, and stopped with the window.
public enum KeyWatch {

    /// How long the app goes on listening with no word from the keyboard that asked.
    public static let longestUnheld: TimeInterval = 3

    public enum Verdict: Equatable, Sendable {
        case goOn
        /// The keyboard has stopped saying it is there. The recording ends and its
        /// sentence stays in the app: there is no field in front of anybody to type into.
        case endForSilence
        /// No recording is in hand: there is nothing to watch.
        case over
    }

    /// - Parameters:
    ///   - isRecording: the microphone is open or being opened.
    ///   - thereAge: how long ago the keyboard last said it is there, or nil if never.
    public static func verdict(isRecording: Bool, thereAge: TimeInterval?) -> Verdict {
        guard isRecording else { return .over }
        return isThere(thereAge) ? .goOn : .endForSilence
    }

    /// Whether the keyboard said it is there recently enough to be believed. A word dated
    /// ahead is not believed either.
    public static func isThere(_ thereAge: TimeInterval?) -> Bool {
        guard let thereAge else { return false }
        return thereAge >= -1 && thereAge <= longestUnheld
    }
}

/// When the app stops standing by, by itself.
public enum StandingBy {

    /// How long the window stays with no sentence said. A window nobody is using is a
    /// program kept running for nothing, and a person who forgot it would find it there
    /// the next morning.
    public static let longestIdle: TimeInterval = 300

    /// - Parameters:
    ///   - idle: how long since the last sentence ended, or since the window went up.
    ///   - sentenceInHand: a recording or a recognition is under way.
    public static func endsItself(idle: TimeInterval, sentenceInHand: Bool) -> Bool {
        !sentenceInHand && idle >= longestIdle
    }

    /// How the window is asked to go.
    public enum Asking: Equatable, Sendable {
        /// By the system's own call, which is obeyed while the app is in front.
        case stop
        /// By taking away what the window shows, which brings it down wherever the app is.
        case withdrawPicture
    }

    /// The system's call to end the window is not obeyed while the app is behind another
    /// app: nothing happens and nothing is said until the app is in front again, when the
    /// window goes within a second. On the phone it was asked at 300 s and gone at 729 s
    /// (`docs/measurements.md` section 62). Behind another app is the one place where a
    /// window that ends itself matters, since with the app in front nobody needs it to.
    ///
    /// So the window is asked the ordinary way first, wherever the app is. One that has
    /// stayed, with the app not in front, has its picture taken away instead: Apple's
    /// page for the picture's source says a window whose source is not ready "ends
    /// immediately", and on a simulated iPad one with no source at all came down in under
    /// a second (section 64). Nobody has seen that on a phone yet.
    ///
    /// **In front nothing is different**: the ordinary way, however often it is asked.
    ///
    /// - Parameters:
    ///   - inFront: the app is the one on the screen and in use.
    ///   - askedBefore: how many times this window has been asked to go and has stayed.
    public static func asking(inFront: Bool, askedBefore: Int) -> Asking {
        inFront || askedBefore < 1 ? .stop : .withdrawPicture
    }
}
