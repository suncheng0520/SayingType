import Foundation

/// How far out the ring round the keyboard's button stands, from how loud the voice is.
///
/// The user asked for it on 2026-12-28, the day the round button reached their phone:
/// the ring should move with their own voice while the app listens, so that they know
/// they are heard.
///
/// **It has to be their voice, so it never moves by itself.** It stands out by what the
/// app last said of the loudness and by nothing else. With no sound it is at rest; and
/// a number that has not been renewed for `longestUnrenewed` counts as no sound, so that
/// a ring never stands wide because the app was stopped or ended with a loud number as
/// its last word.
///
/// **From loudness to how far out is a scale in decibels**, which is how loudness is
/// heard: under `floor` nothing, at `full` and over as wide as it goes, and each
/// doubling between them the same step. **Both numbers are guesses**; see them.
///
/// **Out quickly and back slowly**, `rise` and `fall`: a voice is seen at once, the
/// ring does not shiver between one syllable and the next, and half a second after the
/// voice has stopped it is within a point of rest.
///
/// **A reading of exactly nothing, straight after one with sound in it, is no news.**
/// The recorder answers with the loudest sample since it was last asked, and the app
/// asks every twentieth of a second, more often than the microphone hands sound over;
/// so about two readings in five are 0 for want of anything new, in the middle of a
/// word. Such a one is passed over for `hold`. A microphone that is open never hears
/// exactly nothing, so a real silence is not held: it reads as a small number, under
/// the floor.
///
/// A value with no clock, no file and no screen, so that it is tested without a voice.
/// The keyboard gives it what the app last said at every frame of the screen, and draws
/// what `shown` says.
public struct VoiceRing: Equatable, Sendable {

    /// The loudest sample under which the ring does not move: a quiet room.
    ///
    /// **A guess.** The one measurement there is was made on a Mac, through a display's
    /// microphone: the quietest quarter second of each of 25 recordings had its loudest
    /// sample between 0.0043 and 0.0070 (`docs/measurements.md` section 45). This is
    /// somewhat over the most of those, 40 dB under the loudest a sample can be. Nobody
    /// has measured a phone's microphone in a quiet room. A ring that moves when nobody
    /// speaks means this is too low for the phone.
    public static let floor: Float = 0.01

    /// The loudest sample at which the ring is as wide as it goes.
    ///
    /// **A guess as well**: a quarter of the loudest a sample can be, 12 dB under it,
    /// for somebody speaking to a phone held at arm's length. Nobody has measured that
    /// either. A ring that hardly moves for an ordinary voice means this is too high.
    public static let full: Float = 0.25

    /// How quickly it goes out and comes back: the time it takes to go about two thirds
    /// of the way.
    public static let rise: TimeInterval = 0.04
    public static let fall: TimeInterval = 0.15

    /// How long a reading of exactly nothing is passed over after one with sound in it:
    /// longer than the microphone takes to hand over its next piece, a tenth of a second
    /// at the most by what is known of it, and two of the app's readings.
    public static let hold: TimeInterval = 0.12

    /// How old the app's last word may be. It says one every twentieth of a second, so
    /// this is five that did not come.
    public static let longestUnrenewed: TimeInterval = 0.25

    /// How far out the ring stands now: 0 at rest, 1 as wide as it goes.
    public private(set) var reach: Double = 0
    /// Where the last word that was believed puts it.
    private var aim: Double = 0
    /// When the app read the last loudness that had sound in it.
    private var heardAt: TimeInterval?
    /// When the ring was last moved.
    private var movedAt: TimeInterval?

    public init() {}

    /// How far out a loudness puts the ring, 0 to 1.
    public static func reach(of level: Float) -> Double {
        guard level.isFinite, level > floor else { return level == .infinity ? 1 : 0 }
        guard level < full else { return 1 }
        return Double(log(level / floor) / log(full / floor))
    }

    /// One frame of the screen.
    ///
    /// - Parameters:
    ///   - loudness: what the app last said, or nil when it says nothing or cannot be
    ///     read.
    ///   - now: the device's clock, the one `Loudness.stamp` is on.
    public mutating func follow(_ loudness: Loudness?, at now: TimeInterval) {
        takeIn(loudness, at: now)
        let passed = movedAt.map { max(0, now - $0) } ?? 0
        movedAt = now
        guard reach != aim else { return }
        let pace = aim > reach ? Self.rise : Self.fall
        reach += (aim - reach) * (1 - exp(-passed / pace))
        // Close enough is there, so that a ring at rest is at rest and not for ever
        // arriving.
        if abs(aim - reach) < 0.002 { reach = aim }
    }

    private mutating func takeIn(_ loudness: Loudness?, at now: TimeInterval) {
        guard let loudness else {
            aim = 0
            return
        }
        let age = now - loudness.stamp
        // Dated ahead of the clock, it is not believed either.
        guard age >= -0.05, age <= Self.longestUnrenewed else {
            aim = 0
            return
        }
        if loudness.level > 0 {
            heardAt = loudness.stamp
        } else if let heardAt {
            let since = loudness.stamp - heardAt
            // Nothing new from the microphone since the app last asked: where it was.
            if since >= 0, since <= Self.hold { return }
        }
        aim = Self.reach(of: loudness.level)
    }

    // MARK: - As it is drawn

    /// The ring as it is drawn: a pale disc behind the button.
    public struct Shown: Equatable, Sendable {
        /// How wide, in points.
        public var diameter: Double
        /// How much of its colour, 0 to 1.
        public var opacity: Double
    }

    /// The button it stands round, in points across.
    public static let button: Double = 112
    /// At rest: a narrow band round the button, which says the microphone is open and
    /// nothing is heard.
    public static let rest: Double = 122
    /// As wide as it goes. On the narrowest phone there are 152 points between the two
    /// columns of keys (`KeyboardRoom`), and under the button's place the clock begins
    /// some ten points down.
    public static let widest: Double = 146
    /// Where it stands for somebody who asked the phone for less motion, and does not
    /// move: where it stood before it followed the voice.
    public static let still: Double = 138

    /// How much more colour it has on a dark keyboard, where a pale red is nearly the
    /// keyboard's own grey and the ring at rest could hardly be seen.
    public static let onDark: Double = 1.75

    /// - Parameters:
    ///   - reach: how far out, 0 to 1.
    ///   - reducesMotion: the person asked the phone for less motion. The ring keeps one
    ///     size then, and shows that they are heard by how much colour it has.
    ///   - isDark: the keyboard is drawn dark.
    public static func shown(reach: Double, reducesMotion: Bool, isDark: Bool = false) -> Shown {
        let reach = reach.isNaN ? 0 : min(1, max(0, reach))
        let more = isDark ? onDark : 1
        if reducesMotion {
            return Shown(diameter: still, opacity: (0.1 + 0.26 * reach) * more)
        }
        return Shown(
            diameter: rest + (widest - rest) * reach, opacity: (0.16 + 0.08 * reach) * more)
    }
}

/// How much room the keyboard's keys leave the round button, by how wide the keyboard
/// is.
///
/// Three columns: marks, the button, and the delete, space and return. The two outer
/// ones have a stated width and the button has what is left, so what is left is what the
/// ring may not outgrow.
public enum KeyboardRoom {

    /// Between two keys, and between a column and the button's place.
    public static let gap: Double = 8
    /// Between the outer columns and the edge of the screen.
    public static let edge: Double = 6
    /// The narrowest a phone's screen is, in points: an older, smaller phone with its
    /// display set to show everything larger.
    public static let narrowest: Double = 320

    /// How wide a column of keys is. Narrower on the narrowest displays, where the ring
    /// would otherwise have no room between them.
    public static func column(width: Double) -> Double {
        width < 360 ? 70 : 82
    }

    /// How many points lie between the two columns of keys.
    public static func between(width: Double) -> Double {
        width - 2 * edge - 2 * column(width: width) - 2 * gap
    }
}
