import Foundation
import ObjectiveC
import SayingTypePhone
import UIKit
import os

/// Which app the keyboard was in, and the two ways back to it, for a trip (`Trip`).
///
/// **This is the one file in the app that uses what Apple has not published**, and it
/// uses it for two things and no other: learning which app the keyboard is in, and
/// opening that app again. The user agreed to that on 2026-12-28, knowing that it may
/// stop working with a release of iOS and that the store may refuse it.
///
/// - The system keeps a record of the app whose keyboard was last up, on
///   `_UIRemoteKeyboards`: a name and a process number. It is read here, in the app,
///   while a trip is under way and at no other time. Nothing is observed and nothing is
///   replaced: the keyboard, where a mistake ends the person's typing, reads one number
///   and no more.
/// - `LSApplicationWorkspace` opens an app by its identifier, as it was left.
///
/// **Every name is looked up and every call checked before it is made**: that the class
/// is there, that it answers the selector, that the method takes as many things and
/// gives the kind of thing this expects. Anything missing or changed in those makes
/// `canLearn` or `canOpenByIdentifier` false, or a look that finds nobody, and the trip
/// ends with the app in front, still recording, saying how to go back by hand.
///
/// **The checks hold a method's shape and not what it does.** One that is there, looks
/// the same and raises is not caught: Swift cannot catch it, and the program stops.
/// So nothing unpublished is touched until a trip first needs it. An ordinary launch,
/// and standing by with a tap, look up no class and call nothing here: the worst a
/// release of iOS can then do is end a trip, and never an app that will not open.
///
/// **The name is believed only when the record's process number is the one the
/// keyboard gave** (`HostPairing`). Other projects found the record naming an app the
/// person had left; a wrong name would open the wrong app and could put the sentence
/// there, where a missing one costs a swipe.
///
/// **The name is kept nowhere.** It is in one field here from the look that believed
/// it until the trip is over, in memory, and then dropped. It is in no log, no file, no
/// address and nothing the screen shows; what is logged is whether there was one.
@MainActor
final class HostApp {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "trip")

    /// Whether the system's record can be read at all on this system. Asked by a trip
    /// and by nothing else: the first asking looks the record up.
    var canLearn: Bool { record != nil }
    /// Whether the call that opens an app by its identifier is there. As `canLearn`.
    var canOpenByIdentifier: Bool {
        #if DEBUG && targetEnvironment(simulator)
            // So that the second way can be tried where the first one works.
            if Demo.way == "address" { return false }
        #endif
        return opener != nil
    }

    /// The app to go back to, while a trip that believed it is under way.
    private var name: String?
    /// Looked up when a trip first asks, and not when the app starts.
    private lazy var record: Record? = {
        Self.log.notice("a trip looks up the record of whose keyboard was last up")
        return Record()
    }()
    private lazy var opener: Opener? = Opener()

    /// Looks nothing up and calls nothing.
    init() {}

    /// Whether the app that is known has an address that only brings it forward.
    var hasAddress: Bool { name.flatMap { ReturnAddress.address(for: $0) } != nil }

    /// Reads the record, and says whether it names the app the keyboard was in.
    ///
    /// Believed once, the name stands for the rest of the trip: the record moves on to
    /// whatever has a keyboard next, and that may be nothing.
    ///
    /// - Parameter said: the process number the keyboard gave, or nil.
    func look(said: Int32?) -> HostPairing.Verdict {
        if name != nil { return .believed }
        #if DEBUG && targetEnvironment(simulator)
            // A simulator's record names nobody, and then this app. Told which app,
            // so that the ways back can be tried there at all; `Demo` has why.
            if let pretended = Demo.host, said != nil {
                name = pretended
                return .believed
            }
        #endif
        guard let seen = record?.read() else { return .nobody }
        let own = Bundle.main.bundleIdentifier
        var verdict = HostPairing.Verdict.nobody
        for (identifier, number) in seen {
            let one = HostPairing.verdict(
                named: !identifier.isEmpty, isOwn: identifier == own,
                seen: number.map { [$0] } ?? [], said: said)
            if one == .believed {
                name = identifier
                return .believed
            }
            // Of what is not believed, the nearest miss is what is said.
            if one == .another || (one == .unpaired && verdict == .nobody) { verdict = one }
        }
        return verdict
    }

    /// The trip is over, or another begins: the name goes.
    func forget() {
        name = nil
    }

    /// Asks to go back, and says so if the call itself says no. Said a moment later
    /// and never from inside this, so that whoever asked has finished asking.
    func open(_ way: Trip.Way, refused: @escaping @MainActor @Sendable () -> Void) {
        guard let name else {
            Task { @MainActor in refused() }
            return
        }
        switch way {
        case .identifier:
            guard let opener else {
                Task { @MainActor in refused() }
                return
            }
            // Not on the main thread: the call waits for the system's answer.
            DispatchQueue.global(qos: .userInitiated).async {
                let opened = opener.open(name)
                Task { @MainActor in
                    Self.log.notice(
                        "asked to go back by identifier; the call said \(opened ? "yes" : "no", privacy: .public)"
                    )
                    if !opened { refused() }
                }
            }
        case .address:
            guard let address = ReturnAddress.address(for: name) else {
                Task { @MainActor in refused() }
                return
            }
            UIApplication.shared.open(address, options: [:]) { opened in
                Task { @MainActor in
                    Self.log.notice(
                        "asked to go back by address; the call said \(opened ? "yes" : "no", privacy: .public)"
                    )
                    if !opened { refused() }
                }
            }
        }
    }
}

// MARK: - The system's record

/// The record of whose keyboard was last up, found by name once and read on request.
private struct Record {

    private let holder: AnyObject
    private let state: Selector
    /// The names the record gives, each with the selector of its process number.
    private static let pairs = [
        ("sourceBundleIdentifier", "processIdentifier"),
        ("hostBundleIdentifier", "hostProcessIdentifier"),
    ]

    /// Nil when the class, its shared object or its state is not there as expected.
    init?() {
        guard let kind = NSClassFromString("_UIRemoteKeyboards") else { return nil }
        let shared = NSSelectorFromString("sharedRemoteKeyboards")
        let state = NSSelectorFromString("currentState")
        guard let sharedMethod = class_getClassMethod(kind, shared),
            Runtime.gives(sharedMethod, "@", arguments: 0),
            let holder = (kind as AnyObject).perform(shared)?.takeUnretainedValue(),
            let stateMethod = class_getInstanceMethod(type(of: holder), state),
            Runtime.gives(stateMethod, "@", arguments: 0)
        else { return nil }
        self.holder = holder
        self.state = state
    }

    /// What the record names now: each identifier with its process number, when the
    /// record gives one. Empty when it names nobody.
    func read() -> [(String, Int32?)] {
        guard let record = holder.perform(state)?.takeUnretainedValue() else { return [] }
        let kind: AnyClass = type(of: record)
        return Self.pairs.compactMap { name, number in
            let nameSelector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(kind, nameSelector),
                Runtime.gives(method, "@", arguments: 0),
                let identifier = record.perform(nameSelector)?.takeUnretainedValue() as? String,
                !identifier.isEmpty, identifier != "<null>"
            else { return nil }
            return (identifier, Runtime.number(of: record, NSSelectorFromString(number)))
        }
    }
}

// MARK: - Opening an app by its identifier

/// The system's call that opens an app by its identifier, found by name once.
private struct Opener: @unchecked Sendable {

    private typealias Open = @convention(c) (AnyObject, Selector, NSString) -> Bool

    private let workspace: AnyObject
    private let selector: Selector
    private let call: Open

    /// Nil when the class, its shared object or the call is not there as expected.
    init?() {
        guard let kind = NSClassFromString("LSApplicationWorkspace") else { return nil }
        let shared = NSSelectorFromString("defaultWorkspace")
        let open = NSSelectorFromString("openApplicationWithBundleID:")
        guard let sharedMethod = class_getClassMethod(kind, shared),
            Runtime.gives(sharedMethod, "@", arguments: 0),
            let workspace = (kind as AnyObject).perform(shared)?.takeUnretainedValue(),
            let method = class_getInstanceMethod(type(of: workspace), open),
            // A yes or no, for one object handed in.
            Runtime.gives(method, "B", arguments: 1) || Runtime.gives(method, "c", arguments: 1)
        else { return nil }
        self.workspace = workspace
        selector = open
        call = unsafeBitCast(method_getImplementation(method), to: Open.self)
    }

    func open(_ identifier: String) -> Bool {
        call(workspace, selector, identifier as NSString)
    }
}
