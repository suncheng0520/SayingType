import AVFoundation
import AVKit
import Observation
import SayingTypePhone
import SwiftUI
import UIKit
import os

/// The app standing by: a small window of the system's that stays on the screen over
/// other apps. While it is there the system leaves the app running, so the keyboard's key
/// can ask it to listen without anybody leaving the field they are typing in.
///
/// **The window is the system's picture in picture, which is made for film.** Apple's
/// documents say what it is for and nothing about this use, so it may be refused if the
/// app is ever sent to the store, and it may stop working with a release;
/// `docs/measurements.md` sections 54 and 56. What it is given is a picture the app draws
/// as if it were a frame of film: its name and what it is doing. It is shown for what it
/// is. **The other kind of window, the one for a video call, is not here**: the header
/// keeps it for a call that is active.
///
/// **It goes up at a tap, or for a trip** (`Trip`): a press of the keyboard's button
/// with the app not standing by, which brings the app to the front, and then only once
/// the microphone is listening for that press. Never otherwise, and never as the app is
/// left. It comes down at the person's word, here or by the window's own close button,
/// and by itself when no sentence has been said for `StandingBy.longestIdle`.
///
/// It opens no microphone and reads no request. Whether a request is acted on is
/// `KeyAnswer`'s to say and `DictationModel`'s to carry out; this says only whether the
/// window is up.
@MainActor
@Observable
final class Standby: NSObject {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "standby")

    private(set) var isUp = false
    /// Why the window cannot be put up, for the screen to say. Nil when nothing is wrong.
    private(set) var problem: String?
    /// Whether this device has such windows at all. A simulated iPhone has not.
    let isSupported = AVPictureInPictureController.isPictureInPictureSupported()

    /// The view on the app's screen that the window grows out of.
    let sourceView = CardView()

    /// Once a second while the window is up.
    @ObservationIgnored var onBeat: () -> Void = {}
    /// The window went up or came down.
    @ObservationIgnored var onChange: () -> Void = {}
    /// `stands` changed: the window went up, was asked to go, was no longer asked to
    /// because a sentence began, or went.
    @ObservationIgnored var onStanding: () -> Void = {}

    /// Whether the system says a window could be put up now.
    var isPossible: Bool {
        #if DEBUG && targetEnvironment(simulator)
            if Demo.pretendsWindow { return true }
        #endif
        return controller?.isPictureInPicturePossible ?? false
    }

    /// The window is up and has not been asked to go. Asked is counted as gone by
    /// whatever holds something only for as long as the window stands: the phone took
    /// seven minutes to say that a window it was asked to end had gone.
    var stands: Bool { isUp && endingBecause == nil }

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var beat: Timer?
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private var lastSentence = Date()
    @ObservationIgnored private var sentenceInHand = false
    @ObservationIgnored private var endingBecause: String?
    /// It was asked to go because nothing had been said, and not by a person.
    @ObservationIgnored private var endingByItself = false
    /// How many times this window has been asked to go and has stayed.
    @ObservationIgnored private var askedToGo = 0
    /// The window's picture was taken away, to bring it down from behind another app.
    @ObservationIgnored private var pictureWithdrawn = false
    @ObservationIgnored private var phase = PhoneDictation.Phase.idle
    /// Whether the card says what the app is doing: from the tap that asks for the window
    /// until the window has gone.
    @ObservationIgnored private var saysWhatItDoes = false

    /// The second line on the card, under the app's name.
    private var words: String {
        guard saysWhatItDoes else { return "沒有待命" }
        switch phase {
        // Still standing by, to the eye, until the microphone is in fact listening.
        case .idle, .opening: return "待命中"
        case .listening: return "聆聽中"
        case .recognising: return "辨識中"
        }
    }

    // MARK: - Setting up

    /// Makes what puts the window up. Once, at launch, after the audio session has been
    /// given its kind: the system judges whether a window is possible against that.
    func prepare() {
        guard controller == nil, problem == nil else { return }
        #if DEBUG && targetEnvironment(simulator)
            // A simulated iPhone has no such window. For a photograph of a trip one is
            // said to go up, and nothing is put on the screen.
            if Demo.pretendsWindow { return }
        #endif
        guard isSupported else {
            problem = "這台裝置不支援子母畫面，沒辦法待命。"
            Self.log.notice("picture in picture is not supported on this device")
            return
        }
        guard let layer = sourceView.displayLayer else { return }
        draw()
        let controller = AVPictureInPictureController(
            contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
        controller.delegate = self
        // No buttons to skip with: there is nothing to skip.
        controller.requiresLinearPlayback = true
        self.controller = controller
    }

    // MARK: - Up and down

    /// The person asked for it, with a tap; or a trip did, with its microphone
    /// listening. Not to be called for any other reason.
    ///
    /// - Parameter forATrip: for the log, which is the only thing that will say
    ///   whether the system puts a window up that nobody tapped for.
    func start(forATrip: Bool = false) {
        #if DEBUG && targetEnvironment(simulator)
            if Demo.pretendsWindow, !isUp {
                saysWhatItDoes = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.wentUp() }
                return
            }
        #endif
        guard let controller, !isUp else { return }
        problem = nil
        endingBecause = nil
        endingByItself = false
        askedToGo = 0
        guard controller.isPictureInPicturePossible else {
            problem = "現在叫不出小視窗。等一下再試，或把 SayingType 關掉重開。"
            Self.log.error("asked to stand by, and the system says no window is possible")
            return
        }
        if forATrip { Self.log.notice("asking for the window for a trip, with no tap in the app") }
        saysWhatItDoes = true
        draw()
        controller.startPictureInPicture()
    }

    /// A trip begins: what an earlier try at the window said went wrong is not held
    /// against this one. That the device has no such window stays said.
    func forgetProblem() {
        if isSupported { problem = nil }
    }

    /// - Parameter byItself: nobody asked: the window ran out of time with nothing said.
    func end(_ why: String, byItself: Bool = false) {
        guard isUp else { return }
        #if DEBUG && targetEnvironment(simulator)
            if Demo.pretendsWindow {
                cameDown()
                return
            }
        #endif
        let wasStanding = stands
        // Said once for each reason, not at every tick. The window is asked again each
        // second until the system says it has gone, and that is the only other line: a log
        // with nothing here could not tell a window that was never asked to go from one
        // that was asked and stayed.
        if endingBecause != why {
            let stood = Int(Date().timeIntervalSince(since))
            Self.log.notice(
                "asking the window to go after \(stood) s: \(why, privacy: .public)")
        }
        // By itself only while nobody has asked: a window a person switched off is going,
        // whatever its count of idle time says afterwards.
        endingByItself = endingBecause == nil ? byItself : endingByItself && byItself
        endingBecause = why
        if wasStanding { onStanding() }
        // Once its picture is gone the controller's own word is believed: the system told
        // the delegate when this was tried, and nothing promises that it always will.
        if pictureWithdrawn, controller?.isPictureInPictureActive == false {
            cameDown()
            return
        }
        let inFront = UIApplication.shared.applicationState == .active
        if !pictureWithdrawn,
            StandingBy.asking(inFront: inFront, askedBefore: askedToGo) == .withdrawPicture
        {
            // The system does not obey the call below from behind another app, and says
            // nothing. A window with nothing to show it does take down.
            pictureWithdrawn = true
            Self.log.notice("the window stayed when asked from behind: taking its picture away")
            controller?.contentSource = nil
        }
        askedToGo += 1
        controller?.stopPictureInPicture()
    }

    /// What the button is doing, for the window to say and for the count of idle time.
    func show(_ phase: PhoneDictation.Phase) {
        let wasInHand = sentenceInHand
        sentenceInHand = phase != .idle
        if wasInHand, !sentenceInHand { lastSentence = Date() }
        self.phase = phase
        draw()
        if !wasInHand, sentenceInHand { staysForASentence() }
    }

    /// A sentence began in a window that was asked to go for want of one, and has not
    /// gone. It is no longer asked to, the count of its idle time begins again when the
    /// sentence ends, and it stands, for whatever is held only while it does. Without
    /// this, what was asked of it before would be counted against it the next time, and
    /// the model would be kept away for as long as that window stayed up.
    ///
    /// Not for a window a person switched off, which is going, nor for one whose picture
    /// was taken away, which cannot be given back.
    private func staysForASentence() {
        guard isUp, endingBecause != nil, endingByItself, !pictureWithdrawn else { return }
        Self.log.notice("a sentence began: the window is no longer asked to go")
        endingBecause = nil
        endingByItself = false
        askedToGo = 0
        onStanding()
    }

    /// The sentence in hand waits for the app to be on the screen again (`Absence`). It
    /// is not a reason for the window to stay for ever.
    func sentenceSetAside() {
        sentenceInHand = false
        lastSentence = Date()
    }

    private func draw() {
        guard let renderer = sourceView.displayLayer?.sampleBufferRenderer,
            let frame = CardView.frame("SayingType", words)
        else { return }
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(frame)
    }

    fileprivate func wentUp() {
        isUp = true
        let now = Date()
        since = now
        lastSentence = now
        saysWhatItDoes = true
        draw()
        Self.log.notice("standing by: the window is up")
        beat?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        beat = timer
        onChange()
        onStanding()
    }

    fileprivate func cameDown() {
        guard isUp else { return }
        isUp = false
        beat?.invalidate()
        beat = nil
        let stood = Int(Date().timeIntervalSince(since))
        let why = endingBecause ?? "closed by the person or the system"
        Self.log.notice(
            "no longer standing by: the window went after \(stood) s, \(why, privacy: .public)")
        endingBecause = nil
        endingByItself = false
        askedToGo = 0
        if pictureWithdrawn {
            // A window was possible again as soon as the same layer was given back, and
            // went up, and was black: whatever was drawn on that layer afterwards was not
            // shown, flushed or not, with a new controller or the old one. So the layer is
            // not used again. A new one, and a controller for it, at once, so that the
            // next tap finds a window possible.
            pictureWithdrawn = false
            controller?.delegate = nil
            controller = nil
            sourceView.renew()
            prepare()
        }
        saysWhatItDoes = false
        draw()
        onChange()
        onStanding()
    }

    fileprivate func failed(_ domain: String, _ code: Int) {
        saysWhatItDoes = false
        draw()
        problem = "小視窗叫不出來（\(code)）。"
        Self.log.error(
            "the window did not start: \(domain, privacy: .public) \(code, privacy: .public)")
    }

    private func tick() {
        // The same picture again, each second. It is what the build that stood on a phone
        // did; whether a window given one frame and no more would stay has not been tried.
        draw()
        let idle = Date().timeIntervalSince(lastSentence)
        if StandingBy.endsItself(idle: idle, sentenceInHand: sentenceInHand) {
            end(
                "ended by itself after \(Int(StandingBy.longestIdle)) s with no sentence",
                byItself: true)
        }
        onBeat()
    }
}

// What the system says of the window. It may say it on any thread, so each is carried to
// the main one, in order.
extension Standby: AVPictureInPictureControllerDelegate {

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.wentUp() } }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        let domain = (error as NSError).domain
        let code = (error as NSError).code
        DispatchQueue.main.async { MainActor.assumeIsolated { self.failed(domain, code) } }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.cameDown() } }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
            @escaping (Bool) -> Void
    ) {
        // The window's own button that goes back to the app. There is nothing to restore:
        // the app's one screen is as it was.
        completionHandler(true)
    }
}

// What the system asks of something that plays film. There is no film: the picture is
// said to be live and always playing, and the window's buttons for it do nothing.
extension Standby: AVPictureInPictureSampleBufferPlaybackDelegate {

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, setPlaying playing: Bool
    ) {
        controller.invalidatePlaybackState()
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ controller: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ controller: AVPictureInPictureController
    ) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}

/// The view the window grows out of, and the one kind of frame this app gives it: a dark
/// card with the app's name and a word for what it is doing.
///
/// The layer that takes the frames is in a view of its own inside this one, because a
/// layer whose window was brought down by taking its picture away shows nothing in the
/// next window, and has to be replaced (`renew`). The app's screen holds this view and
/// never sees the change.
final class CardView: UIView {

    static let size = CGSize(width: 480, height: 180)

    private var film = FilmView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        hold(film)
    }

    required init?(coder: NSCoder) { nil }

    /// The layer the picture is drawn on. Never nil: `FilmView` sets its class.
    var displayLayer: AVSampleBufferDisplayLayer? { film.layer as? AVSampleBufferDisplayLayer }

    /// A layer that has never been in a window, in place of the one there was.
    func renew() {
        film.removeFromSuperview()
        film = FilmView()
        hold(film)
    }

    private func hold(_ film: FilmView) {
        film.frame = bounds
        film.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(film)
    }

    static func frame(_ title: String, _ words: String) -> CMSampleBuffer? {
        let width = Int(size.width)
        let height = Int(size.height)
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var made: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            attributes as CFDictionary, &made)
        guard let pixels = made else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        let info =
            CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
        {
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            UIColor(white: 0.12, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let centred = NSMutableParagraphStyle()
            centred.alignment = .center
            (title as NSString).draw(
                in: CGRect(x: 0, y: 28, width: size.width, height: 60),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 44, weight: .semibold),
                    .foregroundColor: UIColor.white, .paragraphStyle: centred,
                ])
            (words as NSString).draw(
                in: CGRect(x: 0, y: 96, width: size.width, height: 60),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 40, weight: .regular),
                    .foregroundColor: UIColor(white: 0.8, alpha: 1), .paragraphStyle: centred,
                ])
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return nil }
        // Shown as it arrives: there is no clock this picture belongs to.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0
        {
            let first = unsafeBitCast(
                CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

/// A view whose layer takes frames.
private final class FilmView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
}

/// The card, on the app's own screen.
struct StandbyCard: UIViewRepresentable {
    let standby: Standby

    func makeUIView(context: Context) -> CardView { standby.sourceView }
    func updateUIView(_ view: CardView, context: Context) {}
}
