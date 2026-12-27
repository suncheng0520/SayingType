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
/// **It goes up only at a tap**, never by itself and never as the app is left. It comes
/// down at the person's word, here or by the window's own close button, and by itself
/// when no sentence has been said for `StandingBy.longestIdle`.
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

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var beat: Timer?
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private var lastSentence = Date()
    @ObservationIgnored private var sentenceInHand = false
    @ObservationIgnored private var endingBecause: String?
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

    /// The person asked for it, with a tap. Not to be called for any other reason.
    func start() {
        guard let controller, !isUp else { return }
        problem = nil
        endingBecause = nil
        guard controller.isPictureInPicturePossible else {
            problem = "現在叫不出小視窗。等一下再試，或把 SayingType 關掉重開。"
            Self.log.error("asked to stand by, and the system says no window is possible")
            return
        }
        saysWhatItDoes = true
        draw()
        controller.startPictureInPicture()
    }

    func end(_ why: String) {
        guard isUp else { return }
        // Said once for each reason, not at every tick. The window is asked again each
        // second until the system says it has gone, and that is the only other line: a log
        // with nothing here could not tell a window that was never asked to go from one
        // that was asked and stayed.
        if endingBecause != why {
            let stood = Int(Date().timeIntervalSince(since))
            Self.log.notice(
                "asking the window to go after \(stood) s: \(why, privacy: .public)")
        }
        endingBecause = why
        controller?.stopPictureInPicture()
    }

    /// What the button is doing, for the window to say and for the count of idle time.
    func show(_ phase: PhoneDictation.Phase) {
        let wasInHand = sentenceInHand
        sentenceInHand = phase != .idle
        if wasInHand, !sentenceInHand { lastSentence = Date() }
        self.phase = phase
        draw()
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
        saysWhatItDoes = false
        draw()
        onChange()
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
            end("ended by itself after \(Int(StandingBy.longestIdle)) s with no sentence")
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

/// A view whose layer takes frames, and the one kind of frame this app gives it: a dark
/// card with the app's name and a word for what it is doing.
final class CardView: UIView {

    static let size = CGSize(width: 480, height: 180)

    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    /// The layer, as what it is. Never nil: its class is set above.
    var displayLayer: AVSampleBufferDisplayLayer? { layer as? AVSampleBufferDisplayLayer }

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

/// The card, on the app's own screen.
struct StandbyCard: UIViewRepresentable {
    let standby: Standby

    func makeUIView(context: Context) -> CardView { standby.sourceView }
    func updateUIView(_ view: CardView, context: Context) {}
}
