/// Which opening of the microphone is the one that is running, and which were given up.
///
/// An opening is asked for in one moment and happens in another: the first time, the
/// system asks the person whether the app may listen, and they answer when they like. A
/// tap that gives the recording up meanwhile has nothing to close yet. Without a count,
/// the opening would arrive afterwards and listen with nobody asking it to; and closing
/// "whatever is open" when a late answer arrives would close the recording begun after
/// it, which is how a screen comes to say it is listening to a microphone that is not.
///
/// So every opening has a number, larger than the one before, and this keeps two: the
/// one that is running, and the latest given up. A value with no microphone in it, so
/// that every order the three can arrive in is tested without a phone.
public struct MicrophoneOpenings: Equatable, Sendable {

    /// The opening the running microphone belongs to, or nil when none is running.
    public private(set) var running: Int?
    /// The latest opening that was given up. It and every one before it never open.
    public private(set) var givenUp = 0

    public init() {}

    /// Whether this opening may still happen. Asked before anything is touched, so that
    /// an opening which may not leaves the one that is running alone.
    public func mayOpen(_ take: Int) -> Bool {
        take > givenUp
    }

    /// The microphone is listening for this opening.
    public mutating func opened(_ take: Int) {
        running = take
    }

    /// The microphone was closed, for whatever reason.
    public mutating func closed() {
        running = nil
    }

    /// Gives up this opening and every one before it.
    ///
    /// - Returns: whether the microphone that is running is one of them and must be
    ///   closed. One begun afterwards is not.
    public mutating func giveUp(_ take: Int) -> Bool {
        givenUp = max(givenUp, take)
        guard let running, running <= take else { return false }
        self.running = nil
        return true
    }
}
