import Foundation

/// How loud the voice was at one moment, for the ring round the keyboard's button to
/// follow.
///
/// **A number and when it was read, and nothing else.** The loudest sample of the last
/// twentieth of a second, between 0 and 1, and the moment the app read it. Twenty of
/// them a second say when a person is speaking and how loudly, and not what they say:
/// no sound crosses to the keyboard, and none can be made from this.
///
/// The moment is on the device's own clock, the one that counts from when it was
/// started (`ProcessInfo.systemUptime`): it is the same in every program on the device
/// and nobody can set it, so the keyboard can tell how old a number is without either
/// program trusting the other's idea of the time of day.
///
/// It crosses as one word of sixty-four bits, `word`: the moment in thousandths of a
/// second and the loudness in 65,535 steps. **A word of nothing but zeros is nothing
/// said.**
public struct Loudness: Equatable, Sendable {

    /// The loudest sample, 0 to 1, in the steps it crosses in.
    public let level: Float
    /// When the app read it, in seconds since the device started, to the thousandth.
    public let stamp: TimeInterval

    private static let steps: Float = 65_535
    private static let stampBits: UInt64 = 0xFFFF_FFFF_FFFF

    /// - Parameters:
    ///   - level: what the recorder said. Anything that is not a number between 0 and 1
    ///     is brought to the nearer end, and what is no number at all to 0.
    ///   - stamp: the device's clock when it was read.
    public init(_ level: Float, at stamp: TimeInterval) {
        self.init(step: Self.step(of: level), thousandths: Self.thousandths(of: stamp))
    }

    private init(step: UInt16, thousandths: UInt64) {
        level = Float(step) / Self.steps
        stamp = TimeInterval(thousandths) / 1000
    }

    private static func step(of level: Float) -> UInt16 {
        guard level.isFinite || level == .infinity else { return 0 }
        return UInt16((min(1, max(0, level)) * steps).rounded())
    }

    private static func thousandths(of stamp: TimeInterval) -> UInt64 {
        guard stamp.isFinite, stamp > 0 else { return 0 }
        // Past 8,900 years of running, the count begins again.
        return UInt64(min(stamp * 1000, 9e18).rounded()) & stampBits
    }

    /// The sixty-four bits that cross.
    public var word: UInt64 {
        Self.thousandths(of: stamp) << 16 | UInt64(Self.step(of: level))
    }

    /// Nil for the word that is nothing said.
    public init?(word: UInt64) {
        guard word != 0 else { return nil }
        self.init(step: UInt16(truncatingIfNeeded: word), thousandths: word >> 16)
    }
}

/// The eight bytes the app and the keyboard both have in their memory, in which the app
/// says how loud the voice is and the keyboard reads it.
///
/// What the app is doing crosses in a file written whole and a notification that says
/// "look" (`KeySignal`), which is right for something that changes a few times a
/// sentence and wrong for twenty times a second. So this is one small file in the folder
/// the two share, which each of them maps into its own memory: the app stores a word
/// there and the keyboard loads it, and neither asks the system for anything to do so.
///
/// **Why not the state of a notification**, which carries sixty-four bits and needs no
/// file: Darwin's notifications belong to the whole phone. Any program on it that knows
/// the name could read how loudly somebody is speaking, twenty times a second, and any
/// could write a number there and move the ring with nobody speaking. This file is in
/// the folder nobody but the two can open.
///
/// **What it costs**: one page of memory in each program while a recording the keyboard
/// asked for is in hand, a file of eight bytes for that long, and the keyboard needing
/// Full Access to read it, which it needs already to know that the app is listening.
///
/// **One word, stored and loaded whole.** It lies at the start of a page, so the
/// processor writes and reads it in one piece and a reader never has half of one.
///
/// **The file is made anew for every recording and never cut short.** A program that has
/// a file mapped and reads past its end is stopped by the system, so the app makes the
/// new one at its full length under another name and then gives it this one, and a
/// keyboard maps nothing that is shorter than a word. A keyboard that still has the last
/// recording's file mapped keeps that one, which says nothing any more.
///
/// **It is not locked with the phone.** A file the system locks would be taken from
/// under a program that has it mapped. It holds a loudness and a moment.
///
/// **Nothing of it is kept.** The app says nothing in it and removes it when the
/// recording ends, however that is, and removes whatever an earlier run left when it
/// starts. A number that stopped being renewed because the app was stopped stays where
/// it is, and is too old to be believed a quarter of a second later (`VoiceRing`).
///
/// Used from one thread in each program. `end` and the end of its life undo the mapping.
public final class LoudnessLine {

    public static let fileName = "loudness"
    static let newFileName = "loudness.new"
    static let length = MemoryLayout<UInt64>.size

    private let place: UnsafeMutablePointer<UInt64>
    /// Nil for the keyboard's end, which only reads.
    private let file: URL?
    private var hasEnded = false

    private init(place: UnsafeMutablePointer<UInt64>, file: URL?) {
        self.place = place
        self.file = file
    }

    deinit {
        if file != nil, !hasEnded { place.pointee = 0 }
        munmap(place, Self.length)
    }

    /// The app's end: makes the file anew, saying nothing. Nil when it cannot be made,
    /// and then the ring stays at rest and nothing else is different.
    public static func speaker(in directory: URL) -> LoudnessLine? {
        let manager = FileManager.default
        if !manager.fileExists(atPath: directory.path) {
            try? manager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        let new = directory.appendingPathComponent(newFileName)
        let file = directory.appendingPathComponent(fileName)
        try? manager.removeItem(at: new)
        do {
            try Data(count: length).write(
                to: new, options: [.completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return nil
        }
        chmod(new.path, 0o600)
        guard let place = map(new, writing: true), rename(new.path, file.path) == 0 else {
            try? manager.removeItem(at: new)
            return nil
        }
        return LoudnessLine(place: place, file: file)
    }

    /// The keyboard's end: maps what the app made, to read it. Nil when there is none,
    /// or it is not a whole word long.
    public static func listener(in directory: URL) -> LoudnessLine? {
        map(directory.appendingPathComponent(fileName), writing: false).map {
            LoudnessLine(place: $0, file: nil)
        }
    }

    private static func map(_ file: URL, writing: Bool) -> UnsafeMutablePointer<UInt64>? {
        let descriptor = open(file.path, writing ? O_RDWR : O_RDONLY)
        guard descriptor >= 0 else { return nil }
        // The mapping stays when the descriptor is closed.
        defer { close(descriptor) }
        var facts = stat()
        guard fstat(descriptor, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG,
            facts.st_size >= off_t(length)
        else { return nil }
        let protection = writing ? PROT_READ | PROT_WRITE : PROT_READ
        guard let memory = mmap(nil, length, protection, MAP_SHARED, descriptor, 0),
            memory != UnsafeMutableRawPointer(bitPattern: -1)
        else { return nil }
        return memory.bindMemory(to: UInt64.self, capacity: 1)
    }

    /// The app says how loud it is. Nothing happens at the keyboard's end, and nothing
    /// after `end`.
    public func say(_ loudness: Loudness) {
        guard file != nil, !hasEnded else { return }
        place.pointee = loudness.word
    }

    /// What the app last said, or nil when it says nothing.
    public func heard() -> Loudness? {
        Loudness(word: place.pointee)
    }

    /// The recording is over: the app says nothing, for a keyboard that still has this
    /// mapped, and removes the file.
    public func end() {
        guard let file, !hasEnded else { return }
        hasEnded = true
        place.pointee = 0
        try? FileManager.default.removeItem(at: file)
    }

    /// Removes whatever a run that was stopped left. The app does this when it starts.
    public static func clear(in directory: URL) {
        for name in [fileName, newFileName] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}
