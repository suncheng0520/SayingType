import SwiftUI
import UIKit

/// The keyboard's one view controller, which the system makes when the keyboard comes up.
///
/// It is the only thing that can reach the text field being typed into, through
/// `textDocumentProxy`, so the three things the keys do to it are handed to the model as
/// closures and nothing else of UIKit goes further in. It also tells the model when the
/// keyboard is no longer in front of anybody: when it goes, and when the app it is in
/// leaves the front, which a keyboard is told only by these two notifications.
///
/// **The tap in the hand when the button turns red is made here**, by the keyboard and
/// not by the app: the app is behind another app then, and the system plays no tap for
/// a program that is not in front. The app's audio session allows taps while it
/// records (`PhoneRecorder`), which Apple's pages describe for the program that
/// records and say nothing of for another; whether this one is felt, only a phone can
/// say.
final class KeyboardViewController: UIInputViewController {

    private let model = KeyboardModel()
    private let tapFeel = UIImpactFeedbackGenerator(style: .light)
    private static let height: CGFloat = 216
    private var hostWatches: [any NSObjectProtocol] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        model.insert = { [weak self] text in self?.textDocumentProxy.insertText(text) }
        model.deleteBackward = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        model.nextKeyboard = { [weak self] in self?.advanceToNextInputMode() }
        model.isOnScreen = { [weak self] in self?.viewIfLoaded?.window != nil }
        model.readyTap = { [weak self] in self?.tapFeel.prepare() }
        model.tap = { [weak self] in self?.tapFeel.impactOccurred() }

        let host = UIHostingController(rootView: KeyboardView(model: model))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        // Just under required, so that the system's own idea of a keyboard's height while
        // it rotates or first appears is not a conflict.
        let height = view.heightAnchor.constraint(equalToConstant: Self.height)
        height.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.hasFullAccess = hasFullAccess
        model.needsGlobe = needsInputModeSwitchKey
        model.appeared()
        watchTheHost()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        for watch in hostWatches { NotificationCenter.default.removeObserver(watch) }
        hostWatches = []
        model.disappeared()
    }

    /// The app being typed into leaving the front: a recording in hand is cancelled and
    /// a sentence on its way is no longer this keyboard's to type. Watched only while the
    /// keyboard is up.
    private func watchTheHost() {
        guard hostWatches.isEmpty else { return }
        let names: [Notification.Name] = [
            .NSExtensionHostWillResignActive, .NSExtensionHostDidEnterBackground,
        ]
        hostWatches = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.model.leftTheField() }
            }
        }
    }
}
