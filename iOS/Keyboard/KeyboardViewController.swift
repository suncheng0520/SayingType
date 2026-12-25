import SwiftUI
import UIKit

/// The keyboard's one view controller, which the system makes when the keyboard comes up.
///
/// It is the only thing that can reach the text field being typed into, through
/// `textDocumentProxy`, so the three things the keys do to it are handed to the model as
/// closures and nothing else of UIKit goes further in.
final class KeyboardViewController: UIInputViewController {

    private let model = KeyboardModel()
    private static let height: CGFloat = 216

    override func viewDidLoad() {
        super.viewDidLoad()
        model.insert = { [weak self] text in self?.textDocumentProxy.insertText(text) }
        model.deleteBackward = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        model.nextKeyboard = { [weak self] in self?.advanceToNextInputMode() }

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
    }
}
